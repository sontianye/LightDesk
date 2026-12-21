import AppKit

final class Input {
    private var keys = Set<CGKeyCode>()
    private var buttons = Set<Int>()
    private var point = CGPoint.zero
    private let source = CGEventSource(stateID: .privateState)
    private static let modifiers: [CGKeyCode: CGEventFlags] = [
        55: .maskCommand, 54: .maskCommand, 56: .maskShift, 60: .maskShift,
        58: .maskAlternate, 61: .maskAlternate, 59: .maskControl, 62: .maskControl,
    ]
    // DOM KeyboardEvent.code maps physical keys independent of the input language.
    static let codes: [String: CGKeyCode] = [
        "KeyA": 0, "KeyS": 1, "KeyD": 2, "KeyF": 3, "KeyH": 4, "KeyG": 5, "KeyZ": 6, "KeyX": 7,
        "KeyC": 8, "KeyV": 9, "KeyB": 11, "KeyQ": 12, "KeyW": 13, "KeyE": 14, "KeyR": 15,
        "KeyY": 16, "KeyT": 17, "Digit1": 18, "Digit2": 19, "Digit3": 20, "Digit4": 21,
        "Digit6": 22, "Digit5": 23, "Equal": 24, "Digit9": 25, "Digit7": 26, "Minus": 27,
        "Digit8": 28, "Digit0": 29, "BracketRight": 30, "KeyO": 31, "KeyU": 32, "BracketLeft": 33,
        "KeyI": 34, "KeyP": 35, "Enter": 36, "KeyL": 37, "KeyJ": 38, "Quote": 39, "KeyK": 40,
        "Semicolon": 41, "Backslash": 42, "Comma": 43, "Slash": 44, "KeyN": 45, "KeyM": 46,
        "Period": 47, "Tab": 48, "Space": 49, "Backquote": 50, "Backspace": 51, "Escape": 53,
        "MetaRight": 54, "MetaLeft": 55, "ShiftLeft": 56, "AltLeft": 58, "ControlLeft": 59,
        "ShiftRight": 60, "AltRight": 61, "ControlRight": 62, "Home": 115, "PageUp": 116,
        "Delete": 117, "End": 119, "PageDown": 121, "ArrowLeft": 123, "ArrowRight": 124,
        "ArrowDown": 125, "ArrowUp": 126, "F1": 122, "F2": 120, "F3": 99, "F4": 118, "F5": 96,
        "F6": 97, "F7": 98, "F8": 100, "F9": 101, "F10": 109, "F11": 103, "F12": 111,
    ]

    func handle(_ e: Control) {
        if let x = e.x, let y = e.y {
            let bounds = CGDisplayBounds(CGMainDisplayID())
            point = CGPoint(
                x: bounds.minX + min(1, max(0, x)) * (bounds.width - 1),
                y: bounds.minY + min(1, max(0, y)) * (bounds.height - 1))
        }
        switch e.t {
        case "move":
            let type: CGEventType =
                buttons.contains(0) ? .leftMouseDragged : buttons.contains(2) ? .rightMouseDragged : .mouseMoved
            post(
                CGEvent(
                    mouseEventSource: source, mouseType: type, mouseCursorPosition: point,
                    mouseButton: buttons.contains(2) ? .right : .left))
        case "button":
            if let button = e.button, let down = e.down { click(button, down, e.count ?? 1) }
        case "wheel":
            func delta(_ v: Double?) -> Int32 { Int32(-min(2000, max(-2000, v ?? 0))) }
            let scroll = CGEvent(
                scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                wheel1: delta(e.dy), wheel2: delta(e.dx), wheel3: 0)
            scroll?.location = point
            post(scroll)
        case "key":
            if let name = e.code, let code = Self.codes[name], let down = e.down { key(code, down) }
        case "text":
            for char in (e.text ?? "").prefix(1024) {
                let units = Array(String(char).utf16)
                guard units.count <= 20 else { continue }
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    post(event)
                }
            }
        case "reset": reset()
        default: break
        }
    }

    private func post(_ event: CGEvent?) {
        event?.flags = keys.reduce(CGEventFlags()) { $0.union(Self.modifiers[$1] ?? []) }
        event?.post(tap: .cghidEventTap)
    }

    private func key(_ code: CGKeyCode, _ down: Bool) {
        if down { keys.insert(code) } else if keys.remove(code) == nil { return }
        post(CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down))
    }

    private func click(_ button: Int, _ down: Bool, _ count: Int) {
        guard button == 0 || button == 2 else { return }
        if down { buttons.insert(button) } else if buttons.remove(button) == nil { return }
        let kind: CGEventType =
            button == 0
            ? (down ? .leftMouseDown : .leftMouseUp)
            : (down ? .rightMouseDown : .rightMouseUp)
        let event = CGEvent(
            mouseEventSource: source, mouseType: kind, mouseCursorPosition: point,
            mouseButton: button == 0 ? .left : .right)
        event?.setIntegerValueField(.mouseEventClickState, value: Int64(min(3, max(1, count))))
        post(event)
    }

    func reset() {
        for b in buttons { click(b, false, 1) }
        for k in keys { key(k, false) }
    }
}
