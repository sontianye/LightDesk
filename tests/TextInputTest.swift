import AppKit

// Compile with Surface.swift and TextSheet.swift. The sink never opens a network connection.
final class Connection {
    let os = "linux"
    var messages = [[String: Any]]()
    func send(_ message: [String: Any]) { messages.append(message) }
}
enum Input {
    static let codes: [String: UInt16] = ["KeyA": 0, "ShiftLeft": 56]
}
struct Display { let layer = CALayer() }
struct Still {
    let layer = CALayer()
    func changed() {}
}

@main
struct Check {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let win = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 600, height: 480),
            styleMask: [.titled], backing: .buffered, defer: false)
        win.alphaValue = 0
        let text = "你好😃\n第二行"
        let view = Surface(frame: win.contentView!.bounds)
        win.contentView = view
        let sink = Connection()
        view.link = sink
        view.ssh = true
        view.macInput = true
        win.makeFirstResponder(view)
        sink.messages.removeAll()
        let range = NSRange(location: NSNotFound, length: 0)
        view.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0), replacementRange: range)
        precondition(view.hasMarkedText() && sink.messages.isEmpty)
        view.insertText(NSAttributedString(string: "你好"), replacementRange: range)
        precondition(!view.hasMarkedText() && sink.messages.count == 1)
        precondition(sink.messages[0]["text"] as? String == "你好")
        view.macInput = false
        view.insertText("禁止重复发送", replacementRange: range)
        precondition(sink.messages.count == 2 && sink.messages.last?["t"] as? String == "reset")
        print("PASS: preedit, commit once, reset and physical mode")
        sink.messages.removeAll()
        let inheritedRepeat = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: win.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a",
            isARepeat: true, keyCode: 0)!
        view.keyDown(with: inheritedRepeat)
        let inheritedShift = NSEvent.keyEvent(
            with: .flagsChanged, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: win.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: 56)!
        view.flagsChanged(with: inheritedShift)
        precondition(sink.messages.isEmpty)
        view.videoSize = CGSize(width: 600, height: 480)
        view.layoutSubtreeIfNeeded()
        precondition(!win.isKeyWindow && win.firstResponder === view && view.display.layer.frame.width > 0)
        let mouse = NSEvent.mouseEvent(
            with: .mouseMoved, location: NSPoint(x: 200, y: 200), modifierFlags: [], timestamp: 0,
            windowNumber: win.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0)!
        view.mouseMoved(with: mouse)
        precondition(sink.messages.isEmpty)
        print("PASS: inactive window pointer, inherited repeat and modifier release")
        var result = ""
        TextSheet.show(in: win, byteLimit: true, limit: 4096) { result = $0 ?? "" }
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        guard let sheet = win.attachedSheet, let editor = sheet.firstResponder as? NSTextView else {
            fatalError("focus")
        }
        func find(_ view: NSView) -> NSButton? {
            if let b = view as? NSButton, b.title == "发送" { return b }
            return view.subviews.compactMap(find).first
        }
        let button = find(sheet.contentView!)!
        precondition(!button.isEnabled)
        editor.string = String(repeating: "测", count: 1400)
        editor.didChangeText()
        precondition(!button.isEnabled)
        editor.string = text
        editor.didChangeText()
        precondition(button.isEnabled)
        button.performClick(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.45))
        precondition(result == text)
        print("PASS: editor focus, UTF-8 limits, submit, multiline")
    }
}
