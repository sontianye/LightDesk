import AppKit

final class Surface: NSView {
    let display = Display()
    var link: Connection?
    var ssh = false
    var macInput = false {
        willSet { if newValue != macInput { reset() } }
    }
    let preedit = NSTextField(labelWithString: "")
    var selection = NSRange(location: 0, length: 0)
    private var anchor: NSPoint?
    private var forwardCommand = false
    private var pressed = Set<UInt16>()
    var still: Still? {
        didSet {
            if let still { layer?.addSublayer(still.layer) }
        }
    }
    var videoSize = CGSize.zero { didSet { if oldValue != videoSize { needsLayout = true } } }
    private var serial = 0
    private var held = Set<Int>()
    private var modifiers = Set<UInt16>()
    private var zoom: CGFloat = 1
    private var offset = CGPoint.zero
    private var tracking: NSTrackingArea?
    private static let keys = Dictionary(uniqueKeysWithValues: Input.codes.map { ($0.value, $0.key) })

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
        layer?.addSublayer(display.layer)
        preedit.isHidden = true
        preedit.font = .systemFont(ofSize: 15)
        preedit.drawsBackground = true
        preedit.backgroundColor = .textBackgroundColor
        preedit.textColor = .textColor
        preedit.lineBreakMode = .byTruncatingHead
        addSubview(preedit)
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .mouseMoved, .activeInKeyWindow], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func layout() {
        super.layout()
        guard videoSize.width > 0, videoSize.height > 0 else { return }
        let scale = min(bounds.width / videoSize.width, bounds.height / videoSize.height) * zoom
        let w = videoSize.width * scale
        let h = videoSize.height * scale
        let dx = max(0, (w - bounds.width) / 2)
        let dy = max(0, (h - bounds.height) / 2)
        offset.x = max(-dx, min(dx, offset.x))
        offset.y = max(-dy, min(dy, offset.y))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        display.layer.frame = CGRect(
            x: bounds.midX - w / 2 + offset.x, y: bounds.midY - h / 2 + offset.y, width: w, height: h)
        still?.layer.frame = display.layer.frame
        CATransaction.commit()
    }
    override func magnify(with event: NSEvent) {
        let cursor = convert(event.locationInWindow, from: nil)
        let old = zoom
        zoom = max(1, min(5, zoom * (1 + event.magnification)))
        offset.x += (cursor.x - bounds.midX - offset.x) * (1 - zoom / old)
        offset.y += (cursor.y - bounds.midY - offset.y) * (1 - zoom / old)
        needsLayout = true
    }
    func fit() {
        zoom = 1
        offset = .zero
        needsLayout = true
    }

    private func pointer(_ e: NSEvent, _ kind: String, down: Bool? = nil) {
        // A background window retains its first responder and can still receive momentum scrolls.
        guard let link, let window, window.isKeyWindow, window.firstResponder === self else { return }
        let p = convert(e.locationInWindow, from: nil)
        let r = display.layer.frame
        guard r.width > 0, r.height > 0, r.contains(p) || !held.isEmpty else { return }
        serial += 1
        var msg: [String: Any] = [
            "t": kind, "x": min(1, max(0, (p.x - r.minX) / r.width)),
            "y": min(1, max(0, (r.maxY - p.y) / r.height)), "seq": serial,
        ]
        if let down {
            if down && macInput {
                cancelComposition()
                anchor = p
                syncModifiers(e)
            }
            let b = e.buttonNumber == 1 ? 2 : 0
            if down { held.insert(b) } else if held.remove(b) == nil { return }
            msg["button"] = b
            msg["count"] = max(1, e.clickCount)
            msg["down"] = down
        } else if kind == "wheel" {
            let scale: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 32
            msg["dx"] = -e.scrollingDeltaX * scale
            msg["dy"] = -e.scrollingDeltaY * scale
        }
        if kind != "move" { still?.changed() }
        link.send(msg)
    }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        pointer(e, "button", down: true)
    }
    override func mouseUp(with e: NSEvent) { pointer(e, "button", down: false) }
    override func rightMouseDown(with e: NSEvent) { mouseDown(with: e) }
    override func rightMouseUp(with e: NSEvent) { mouseUp(with: e) }
    override func mouseMoved(with e: NSEvent) { pointer(e, "move") }
    override func mouseDragged(with e: NSEvent) { pointer(e, "move") }
    override func rightMouseDragged(with e: NSEvent) { pointer(e, "move") }
    override func scrollWheel(with e: NSEvent) {
        if zoom > 1 && e.modifierFlags.contains(.option) {
            offset.x += e.scrollingDeltaX
            offset.y -= e.scrollingDeltaY
            needsLayout = true
        } else {
            pointer(e, "wheel")
        }
    }
    private func key(_ id: UInt16, _ down: Bool) {
        guard var code = Self.keys[id] else { return }
        if link?.os == "linux" && code.hasPrefix("Meta") {
            code = code.replacingOccurrences(of: "Meta", with: "Control")
        }
        still?.changed()
        link?.send(["t": "key", "code": code, "down": down])
    }
    override func keyDown(with e: NSEvent) {
        guard link != nil else { return }
        if !macInput && e.isARepeat && !pressed.contains(e.keyCode) { return }
        if macInput {
            let composing = hasMarkedText()
            let shortcut = !e.modifierFlags.intersection([.command, .control, .option]).isEmpty
            let printable = e.keyCode <= 50 && ![36, 48].contains(e.keyCode)
            if !shortcut && (composing || printable) {
                forwardCommand = false
                interpretKeyEvents([e])
                if composing || !forwardCommand { return }
            }
            syncModifiers(e)
        }
        pressed.insert(e.keyCode)
        key(e.keyCode, true)
    }
    override func keyUp(with e: NSEvent) {
        if pressed.remove(e.keyCode) != nil { key(e.keyCode, false) }
    }
    override func doCommand(by selector: Selector) { forwardCommand = true }

    private static let modifierFlags: [UInt16: NSEvent.ModifierFlags] = [
        54: .command, 55: .command, 56: .shift, 60: .shift, 58: .option, 61: .option, 59: .control,
        62: .control,
    ]
    // When composing locally, don't leak a Shift tap into the remote IME.
    // Only put modifiers on the wire for shortcuts, selection or pointer chords.
    private func syncModifiers(_ e: NSEvent) {
        for id: UInt16 in [55, 56, 58, 59] {
            let down = e.modifierFlags.contains(Self.modifierFlags[id]!)
            if down != modifiers.contains(id) { modifier(id, down) }
        }
    }
    private func modifier(_ id: UInt16, _ down: Bool) {
        if down {
            guard modifiers.insert(id).inserted else { return }
        } else {
            guard modifiers.remove(id) != nil else { return }
        }
        key(id, down)
    }
    override func flagsChanged(with e: NSEvent) {
        if macInput {
            for id in modifiers where !e.modifierFlags.contains(Self.modifierFlags[id]!) {
                modifier(id, false)
            }
        } else if let flag = Self.modifierFlags[e.keyCode] {
            modifier(e.keyCode, e.modifierFlags.contains(flag) && !modifiers.contains(e.keyCode))
        }
    }
    func reset() {
        cancelComposition()
        held.removeAll()
        modifiers.removeAll()
        pressed.removeAll()
        serial += 1
        link?.send(["t": "reset", "seq": serial])
    }
    override func resignFirstResponder() -> Bool {
        reset()
        return true
    }
}

// AppKit owns the candidate list. Only the unfinished phrase is stored here;
// the remote document and its selection are never read back.
extension Surface: NSTextInputClient {
    private func string(_ value: Any) -> String {
        (value as? NSAttributedString)?.string ?? value as? String ?? ""
    }
    private func cancelComposition() {
        guard hasMarkedText() else { return }
        unmarkText()
        inputContext?.discardMarkedText()
    }
    func insertText(_ value: Any, replacementRange: NSRange) {
        unmarkText()
        guard macInput, ssh else { return }
        let text = string(value)
        guard !text.isEmpty else { return }
        guard text.utf8.count <= 4096 else {
            NSSound.beep()
            return
        }
        link?.send(["t": "text", "text": text])
    }
    func setMarkedText(_ value: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let text = string(value)
        guard macInput, !text.isEmpty else { return unmarkText() }
        selection = selectedRange
        preedit.stringValue = text
        preedit.sizeToFit()
        preedit.frame = compositionRect
        preedit.isHidden = false
    }
    private var compositionRect: NSRect {
        let p = anchor ?? NSPoint(x: bounds.midX, y: bounds.midY)
        let width = min(max(28, preedit.fittingSize.width + 8), bounds.width)
        return NSRect(
            x: max(0, min(p.x, bounds.width - width)),
            y: max(0, min(p.y - 25, bounds.height - 25)), width: width, height: 23)
    }
    func unmarkText() {
        preedit.isHidden = true
        preedit.stringValue = ""
        selection = NSRange(location: 0, length: 0)
    }
    func selectedRange() -> NSRange { selection }
    func hasMarkedText() -> Bool { !preedit.isHidden }
    func markedRange() -> NSRange {
        NSRange(location: hasMarkedText() ? 0 : NSNotFound, length: preedit.stringValue.utf16.count)
    }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?)
        -> NSAttributedString?
    {
        guard hasMarkedText(), range.location != NSNotFound else { return nil }
        let overlap = NSIntersectionRange(markedRange(), range)
        guard overlap.length > 0 else { return nil }
        actualRange?.pointee = overlap
        return NSAttributedString(string: preedit.stringValue).attributedSubstring(from: overlap)
    }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        actualRange?.pointee = range
        return window?.convertToScreen(convert(compositionRect, to: nil)) ?? .zero
    }
    func characterIndex(for point: NSPoint) -> Int { NSNotFound }
}
