import AppKit

// The menu-bar app has no Edit menu, so implement standard editor shortcuts here.
private final class PlainEditor: NSTextView {
    var update: (() -> Void)?

    override func didChangeText() {
        super.didChangeText()
        update?()
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command] {
            switch event.keyCode {
            case 9: pasteAsPlainText(nil)
            case 0: selectAll(nil)
            case 8: copy(nil)
            case 7: cut(nil)
            case 6: undoManager?.undo()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

enum TextSheet {
    static func show(in window: NSWindow, byteLimit: Bool, limit: Int, completion: @escaping (String?) -> Void)
    {
        let dialog = NSAlert()
        dialog.messageText = "发送文字"
        dialog.informativeText =
            byteLimit
            ? "按 ⌘↩ 发送。文字会临时经过远端剪贴板，请勿发送密码。"
            : "在 Mac 上输入或粘贴文字，按 ⌘↩ 发送。"
        let send = dialog.addButton(withTitle: "发送")
        dialog.addButton(withTitle: "取消")
        send.keyEquivalent = "\r"
        send.keyEquivalentModifierMask = .command
        let panel = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 150))
        let count = NSTextField(labelWithString: "")
        count.frame = NSRect(x: 0, y: 0, width: 380, height: 20)
        count.font = .systemFont(ofSize: 12)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 26, width: 380, height: 124))
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let editor = PlainEditor(frame: NSRect(origin: .zero, size: scroll.contentSize))
        editor.font = .systemFont(ofSize: 15)
        editor.textContainerInset = NSSize(width: 6, height: 6)
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        scroll.documentView = editor
        panel.addSubview(scroll)
        panel.addSubview(count)
        dialog.accessoryView = panel
        dialog.window.initialFirstResponder = editor
        editor.update = { [weak editor, weak send, weak count] in
            guard let editor, let send, let count else { return }
            let used = byteLimit ? editor.string.utf8.count : editor.string.count
            let unit = byteLimit ? "UTF-8 字节" : "字符"
            count.stringValue = "\(used) / \(limit) \(unit)" + (used > limit ? "，请分次发送" : "")
            count.textColor = used > limit ? .systemRed : .secondaryLabelColor
            send.isEnabled = used > 0 && used <= limit
        }
        editor.update?()
        dialog.beginSheetModal(for: window) { result in
            editor.update?()
            completion(result == .alertFirstButtonReturn && send.isEnabled ? editor.string : nil)
        }
        dialog.window.makeFirstResponder(editor)
    }
}
