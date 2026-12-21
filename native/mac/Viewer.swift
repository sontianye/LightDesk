import AppKit

private final class DeskWindow: NSWindow {
    weak var viewers: Viewer.Windows?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
            if event.keyCode == 45, let viewers {
                if !event.isARepeat { viewers.create().focus() }
                return true
            }
            if event.keyCode == 13 {
                if !event.isARepeat { performClose(nil) }
                return true
            }
            if let editor = firstResponder as? NSTextView {
                switch event.keyCode {
                case 9: editor.paste(nil)
                case 0: editor.selectAll(nil)
                case 8: editor.copy(nil)
                case 7: editor.cut(nil)
                default: return super.performKeyEquivalent(with: event)
                }
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
    // AppKit can route Command-key releases to the menu instead of the view.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyUp, event.modifierFlags.contains(.command), let view = firstResponder as? Surface {
            view.keyUp(with: event)
        } else {
            super.sendEvent(event)
        }
    }
}

final class Viewer: NSObject, NSWindowDelegate {
    // A window owns its session. The menu retains the viewer only until the window closes.
    final class Windows {
        private(set) var all: [Viewer] = []
        private var nextOrigin: NSPoint?

        func create() -> Viewer {
            let viewer = Viewer()
            let window = viewer.window
            window.viewers = self
            let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
            nextOrigin = window.cascadeTopLeft(from: nextOrigin ?? topLeft)
            all.append(viewer)
            return viewer
        }

        func forReopen() -> Viewer {
            all.last { $0.connection == nil && $0.retry == nil } ?? create()
        }

        fileprivate func remove(_ viewer: Viewer) {
            all.removeAll { $0 === viewer }
            if all.isEmpty { nextOrigin = nil }
        }

        func closeAll() {
            for viewer in all { viewer.window.close() }
        }
    }

    private let window = DeskWindow(
        contentRect: NSRect(x: 0, y: 0, width: 820, height: 510),
        styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    private let code = NSSecureTextField()
    private let size = NSPopUpButton()
    private let fps = NSPopUpButton()
    private let codec = NSPopUpButton()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let action = NSButton()
    private var shortcuts: [NSButton] = []
    private let form = NSStackView()
    private let session = NSStackView()
    private let stats = NSTextField(labelWithString: "")
    private let textButton = NSButton()
    private let keyboard = NSPopUpButton()
    private var surface: Surface?
    private var connection: Connection?
    private var retry: DispatchWorkItem?
    private var attempts = 0
    private var frames = 0
    private var stamp = 0.0
    private var noticeUntil = 0.0
    private var start = 0.0
    private let widths = [1280, 1920, 2560, 3840, 5120]
    private let rates = [30, 60, 120]

    override init() {
        super.init()
        window.title = "LightDesk"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = .fullScreenPrimary
        window.minSize = NSSize(width: 580, height: 410)
        window.center()
        window.acceptsMouseMovedEvents = true
        let root = window.contentView!
        let mark = NSImageView(image: NSApp.applicationIconImage)
        mark.imageScaling = .scaleProportionallyUpOrDown
        mark.widthAnchor.constraint(equalToConstant: 64).isActive = true
        mark.heightAnchor.constraint(equalToConstant: 64).isActive = true
        let heading = NSTextField(labelWithString: "连接远程桌面")
        heading.font = .systemFont(ofSize: 24, weight: .semibold)
        code.placeholderString = "输入主机的 LD2- 连接码"
        code.controlSize = .large
        code.bezelStyle = .roundedBezel
        code.target = self
        code.action = #selector(toggle)
        let paste = NSButton(title: "粘贴", target: self, action: #selector(pasteCode))
        paste.controlSize = .large
        let entry = NSStackView(views: [code, paste])
        code.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for name in SSHSession.hosts.keys.sorted() {
            let button = NSButton(title: name, target: self, action: #selector(connectHost(_:)))
            button.controlSize = .large
            button.image = NSImage(systemSymbolName: "desktopcomputer", accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.toolTip = "通过 SSH 连接 \(name) · H.264 · 最高 4K"
            shortcuts.append(button)
        }
        size.addItems(withTitles: ["720p", "1080p", "1440p", "4K", "5K"])
        size.selectItem(at: shortcuts.isEmpty ? 2 : 1)
        fps.addItems(withTitles: rates.map { "\($0) FPS" })
        let highRefresh = (NSScreen.main?.maximumFramesPerSecond ?? 60) >= 120
        fps.selectItem(at: shortcuts.isEmpty && highRefresh ? 2 : 1)
        codec.addItems(withTitles: ["自动编码", "H.264", "H.265"])
        for field in [size, fps, codec] {
            field.target = self
            field.action = #selector(validate)
        }
        let choices = NSStackView(views: [size, fps, codec])
        choices.distribution = .fillEqually
        action.title = "连接桌面"
        action.bezelStyle = .rounded
        action.controlSize = .large
        action.keyEquivalent = "\r"
        action.target = self
        action.action = #selector(toggle)
        action.setContentHuggingPriority(.defaultLow, for: .horizontal)
        status.alignment = .center
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 12)
        status.maximumNumberOfLines = 2
        form.orientation = .vertical
        form.spacing = 14
        form.addArrangedSubview(mark)
        form.addArrangedSubview(heading)
        for index in stride(from: 0, to: shortcuts.count, by: 2) {
            let buttons = Array(shortcuts[index...].prefix(2))
            let row = NSStackView(views: buttons)
            row.distribution = .fillEqually
            form.addArrangedSubview(row)
            row.widthAnchor.constraint(equalToConstant: 388).isActive = true
        }
        for view in [entry, choices, action, status] {
            form.addArrangedSubview(view)
            view.widthAnchor.constraint(equalToConstant: 388).isActive = true
        }
        root.addSubview(form)
        form.translatesAutoresizingMaskIntoConstraints = false
        form.centerXAnchor.constraint(equalTo: root.centerXAnchor).isActive = true
        form.centerYAnchor.constraint(equalTo: root.centerYAnchor).isActive = true

        stats.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        stats.lineBreakMode = .byTruncatingTail
        stats.setContentHuggingPriority(.defaultLow, for: .horizontal)
        stats.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textButton.title = "发送文字"
        textButton.bezelStyle = .rounded
        textButton.target = self
        textButton.action = #selector(sendText)
        keyboard.addItems(withTitles: ["远端按键", "Mac 输入"])
        keyboard.toolTip = "远端按键使用 Ubuntu 输入法。Mac 输入用本机选词，临时使用远端剪贴板，不适合密码。"
        keyboard.target = self
        keyboard.action = #selector(changeKeyboard)
        let fit = NSButton(title: "适应窗口", target: self, action: #selector(fitView))
        let stop = NSButton(title: "断开", target: self, action: #selector(disconnect))
        let bar = NSStackView(views: [stats, keyboard, textButton, fit, stop])
        bar.edgeInsets = NSEdgeInsets(top: 6, left: 14, bottom: 6, right: 10)
        session.orientation = .vertical
        session.spacing = 0
        session.addArrangedSubview(bar)
        session.isHidden = true
        session.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(session)
        NSLayoutConstraint.activate([
            session.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            session.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            session.topAnchor.constraint(equalTo: root.topAnchor),
            session.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            bar.widthAnchor.constraint(equalTo: session.widthAnchor),
        ])
        idle()
    }
    var title: String { window.title }

    @objc func focus() {
        guard NSApp.activationPolicy() != .prohibited else { return }
        guard NSApp.activationPolicy() != .prohibited else { return }
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    func showDemo() {
        focus()
        connect("")
    }

    @objc private func pasteCode() {
        if let value = NSPasteboard.general.string(forType: .string) {
            code.stringValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
    @objc private func validate() {
        if size.indexOfSelectedItem >= 3 && fps.indexOfSelectedItem == 2 { fps.selectItem(at: 1) }
        if size.indexOfSelectedItem == 4 { codec.selectItem(at: 2) }
        fps.item(at: 2)?.isEnabled = size.indexOfSelectedItem < 3
        codec.item(at: 1)?.isEnabled = size.indexOfSelectedItem != 4
    }
    @objc private func toggle() {
        if connection != nil || retry != nil {
            disconnect()
            return
        }
        let value = code.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasPrefix("LD2-"), value.utf8.count == 47, !value.utf8.contains(0) else {
            status.stringValue = "请粘贴完整的 LD2- 连接码"
            return
        }
        connect(value)
    }

    @objc private func connectHost(_ sender: NSButton) {
        guard connection == nil, retry == nil, shortcuts.contains(sender),
            let alias = SSHSession.hosts[sender.title]
        else { return }
        guard widths[size.indexOfSelectedItem] <= 3840 else {
            status.stringValue = "SSH 连接最高支持 4K，请降低分辨率。"
            return
        }
        window.title = "LightDesk · \(sender.title) · SSH"
        connect("", ssh: SSHSession(alias: alias))
    }

    private func connect(_ invite: String, ssh: SSHSession? = nil, demoOnly: Bool = false) {
        retry = nil
        for button in shortcuts { button.isEnabled = false }
        for view in [code, size, fps, codec] as [NSControl] { view.isEnabled = false }
        code.stringValue = ""
        action.title = "取消连接"
        let link: Connection
        if let ssh {
            status.stringValue = "正在通过 SSH 连接桌面…"
            link = Connection(ssh: ssh)
            keyboard.isEnabled = false
            textButton.isEnabled = false
            textButton.toolTip = "远端需更新并重新连接才能发送文字"
            ssh.textStatus = { [weak self, weak link] ready in
                DispatchQueue.main.async {
                    guard let self, let link, self.connection === link else { return }
                    if ready {
                        self.keyboard.isEnabled = true
                        self.textButton.isEnabled = true
                        self.textButton.toolTip = "临时使用远端剪贴板"
                    } else {
                        NSSound.beep()
                        self.stats.stringValue = "未确认粘贴，请检查输入焦点和远端剪贴板"
                        self.noticeUntil = CACurrentMediaTime() + 3
                    }
                }
            }
        } else {
            window.title = invite.isEmpty ? "LightDesk · 本机演示" : "LightDesk · 直连"
            textButton.isEnabled = true
            textButton.toolTip = nil
            status.stringValue = invite.isEmpty ? "正在启动本机演示…" : "正在与主机建立直连…"
            link = Connection()
        }
        link.demoOnly = demoOnly
        let view = Surface(frame: .zero)
        view.ssh = ssh != nil
        surface = view
        connection = link
        let w = widths[size.indexOfSelectedItem]
        let f = rates[fps.indexOfSelectedItem]
        let hevc = ssh == nil && codec.indexOfSelectedItem != 1
        link.chunk = { [weak view] data in
            DispatchQueue.main.async { [weak view] in view?.still?.receive(data) }
        }
        link.output = { [weak self, weak link, weak view] image in
            view?.display.present(image) { [weak self, weak link, weak view] frame in
                guard let self, let link, let view, self.connection === link else { return }
                self.update(view, link, frame)
            }
        }
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            link.run(code: invite, width: w, fps: f, hevc: hevc)
            DispatchQueue.main.async {
                guard let self, self.connection === link else { return }
                let played = !self.session.isHidden
                self.detach()
                if !invite.isEmpty && (played || self.attempts > 0) && self.attempts < 4 {
                    let delay = [1, 2, 4, 7][self.attempts]
                    self.attempts += 1
                    let job = DispatchWorkItem { [weak self] in self?.connect(invite) }
                    self.retry = job
                    self.status.stringValue = "连接中断，\(delay) 秒后重新连接（\(self.attempts)/4）"
                    DispatchQueue.main.asyncAfter(deadline: .now() + Double(delay), execute: job)
                } else {
                    self.idle(link.error)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self, weak link] in
            guard let self, let link, self.connection === link, self.session.isHidden else { return }
            self.disconnect()
            self.status.stringValue = "未收到画面，请检查网络、主机权限和编码设置。"
        }
    }
    private func update(_ view: Surface, _ link: Connection, _ image: CVPixelBuffer) {
        let now = CACurrentMediaTime()
        let w = CVPixelBufferGetWidth(image)
        let h = CVPixelBufferGetHeight(image)
        view.videoSize = CGSize(width: w, height: h)
        if session.isHidden {
            start = now
            noticeUntil = 0
            stamp = now
            frames = 0
            form.isHidden = true
            session.isHidden = false
            session.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: session.widthAnchor).isActive = true
            if link.detail { view.still = Still(link) }
            view.link = link.mode == "View" ? nil : link
            textButton.isHidden = view.link == nil
            keyboard.isHidden = !view.ssh || view.link == nil
            keyboard.selectItem(at: 0)
            window.makeFirstResponder(view)
        }
        view.still?.changed(view.videoSize)
        if now - start > 10 { attempts = 0 }
        if frames == 0 || now - stamp >= 1 {
            let mode = link.mode == "Demo" ? "演示" : link.mode == "View" ? "仅查看" : "控制"
            let rate = frames > 0 ? "  ·  \(Int((Double(frames)/(now-stamp)).rounded())) FPS" : ""
            if now >= noticeUntil {
                stats.stringValue = "\(mode)  ·  \(w) × \(h)  ·  \(link.codec)\(rate)"
            }
            frames = 0
            stamp = now
        }
        frames += 1
    }
    @objc private func fitView() {
        surface?.fit()
        window.makeFirstResponder(surface)
    }
    @objc private func changeKeyboard() {
        guard let view = surface, view.ssh else { return }
        view.macInput = keyboard.indexOfSelectedItem == 1
        window.makeFirstResponder(view)
    }
    @objc private func sendText() {
        guard let view = surface, let link = view.link else { return }
        view.reset()
        let limit = view.ssh ? 4096 : (link.os == "linux" ? 128 : 1024)
        TextSheet.show(in: window, byteLimit: view.ssh, limit: limit) { [weak self, weak link] text in
            guard let self, let link, self.connection === link else { return }
            if let text {
                self.surface?.still?.changed()
                link.send(["t": "text", "text": text])
            }
            self.window.makeFirstResponder(self.surface)
        }
    }
    private func detach() {
        if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
        surface?.link = nil
        surface?.removeFromSuperview()
        surface = nil
        connection = nil
        session.isHidden = true
        form.isHidden = false
    }
    @objc func disconnect() {
        retry?.cancel()
        retry = nil
        surface?.reset()
        connection?.stop()
        detach()
        idle()
    }
    private func idle(_ reason: String = "") {
        attempts = 0
        window.title = "LightDesk"
        for button in shortcuts { button.isEnabled = true }
        for view in [code, size, fps, codec] as [NSControl] { view.isEnabled = true }
        action.title = "连接桌面"
        let hint = shortcuts.isEmpty ? "原生硬件解码   ·   优先直连   ·   无需 VPN" : "点击主机通过 SSH 连接，或输入 LD2- 连接码"
        status.stringValue = reason.isEmpty ? hint : reason
        window.makeFirstResponder(code)
    }
    func windowDidResignKey(_ notification: Notification) { surface?.reset() }
    func windowWillClose(_ notification: Notification) {
        disconnect()
        code.stringValue = ""
        window.viewers?.remove(self)
    }
}

#if DEBUG
    extension Viewer {
        // Two independent synthetic peers, without ordering any windows on screen.
        static func checkWindows(ssh: (SSHSession, SSHSession)? = nil) {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            app.finishLaunching()
            func wait(until ready: () -> Bool) -> Bool {
                let deadline = Date().addingTimeInterval(8)
                while !ready() && Date() < deadline {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.03))
                }
                return ready()
            }
            let windows = Windows()
            let first = windows.create()
            guard windows.forReopen() === first else { fail("Reopen ignored idle window") }
            guard first.window.makeFirstResponder(first.code), first.window.firstResponder is NSTextView else {
                fail("Connection code editor did not take focus")
            }
            func command(_ key: String, _ code: UInt16, repeatKey: Bool = false) {
                guard
                    let event = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                        windowNumber: first.window.windowNumber, context: nil, characters: key,
                        charactersIgnoringModifiers: key, isARepeat: repeatKey, keyCode: code),
                    first.window.performKeyEquivalent(with: event)
                else { fail("Unhandled Command-\(key)") }
            }
            command("n", 45)
            guard windows.all.count == 2 else { fail("Command-N did not open a new window") }
            command("n", 45, repeatKey: true)
            command("w", 13, repeatKey: true)
            guard windows.all.count == 2, windows.all.first === first else { fail("Repeated window shortcut") }
            windows.all[1].window.close()
            first.size.selectItem(at: 0)
            first.fps.selectItem(at: 1)
            first.connect("", ssh: ssh?.0, demoOnly: true)
            let second = windows.forReopen()
            guard second !== first, windows.all.count == 2 else { fail("Reopen replaced pending connection") }
            second.size.selectItem(at: ssh == nil ? 1 : 0)
            second.fps.selectItem(at: 1)
            second.connect("", ssh: ssh?.1, demoOnly: true)
            guard wait(until: { !first.session.isHidden && !second.session.isHidden }),
                first.surface?.link?.mode == "Demo", second.surface?.link?.mode == "Demo",
                first.surface?.videoSize.width == 1280,
                second.surface?.videoSize.width == (ssh == nil ? 1920 : 1280)
            else { fail("Expected two live demos: \(first.status.stringValue) / \(second.status.stringValue)") }
            guard wait(until: { first.frames >= 10 && second.frames >= 10 }) else {
                fail("Expected concurrent playback")
            }
            weak var closed = first.connection
            let survivor = second.connection
            first.window.close()
            guard windows.all.count == 1, windows.all.first === second, first.connection == nil,
                wait(until: { closed == nil })
            else { fail("Closing a window leaked its session") }
            let frames = second.frames
            second.connection?.send(["t": "wheel", "dy": 100])
            guard wait(until: { second.frames >= frames + 5 || second.frames < frames }),
                second.connection === survivor
            else {
                fail("Second window stopped receiving frames")
            }
            windows.closeAll()
            guard windows.all.isEmpty, second.connection == nil else { fail("Quit left open windows") }
            let mode = ssh == nil ? "720p + 1080p" : "SSH 720p + 720p"
            print("Native windows: \(mode), shortcuts, reopen, close, continued playback and quit passed")
        }

        // Exercise the real window and compositor without displaying it or capturing the desktop.
        static func checkLayout() {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            app.finishLaunching()
            let viewer = Viewer()
            let root = viewer.window.contentView!
            root.layoutSubtreeIfNeeded()
            guard viewer.code.bounds.width > 220, viewer.action.bounds.width > 300 else {
                fail("Connection form collapsed")
            }
            if let path = ProcessInfo.processInfo.environment["LIGHTDESK_PREVIEW"],
                let image = root.bitmapImageRepForCachingDisplay(in: root.bounds)
            {
                root.cacheDisplay(in: root.bounds, to: image)
                try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            let reading = ProcessInfo.processInfo.environment["LIGHTDESK_DEMO"] == "read"
            for width in [820, 600] {
                viewer.window.setContentSize(NSSize(width: width, height: 460))
                viewer.connect("")
                let deadline = Date().addingTimeInterval(7)
                while (viewer.session.isHidden
                    || (reading ? viewer.surface?.still?.layer.contents == nil : viewer.frames < 10))
                    && Date() < deadline
                {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.03))
                }
                root.layoutSubtreeIfNeeded()
                guard let view = viewer.surface, !viewer.session.isHidden, view.link?.mode == "Demo",
                    view.bounds.height > 350, view.display.layer.bounds.width > 500,
                    viewer.window.firstResponder === view, view.display.layer.status != .failed
                else {
                    fail(
                        "Native layout failed: \(viewer.status.stringValue), \(viewer.surface?.frame.debugDescription ?? "-")"
                    )
                }
                print(viewer.stats.stringValue, view.bounds, view.display.layer.bounds)
                if reading {
                    guard view.still?.layer.contents != nil else { fail("Missing native detail") }
                    view.link?.send(["t": "wheel", "dy": 100])
                    let end = Date().addingTimeInterval(2)
                    while view.still?.layer.contents != nil && Date() < end {
                        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
                    }
                    guard view.still?.layer.contents == nil else { fail("Stale detail") }
                    print("Native still retired")
                }
                viewer.disconnect()
                guard viewer.session.isHidden, viewer.code.isEnabled else { fail("Could not disconnect") }
            }
        }
    }
#endif
