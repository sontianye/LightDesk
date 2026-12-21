import AppKit
import CoreImage.CIFilterBuiltins

// Only suggest a tunnel address. Carrier-grade NAT can use the same IP range.
private func tunnelIP() -> String? {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0, let list else { return nil }
    defer { freeifaddrs(list) }
    for node in sequence(first: list, next: { $0.pointee.ifa_next }) {
        let interface = node.pointee
        guard String(cString: interface.ifa_name).hasPrefix("utun"),
            let addr = interface.ifa_addr, addr.pointee.sa_family == AF_INET
        else { continue }
        let ip = UnsafeRawPointer(addr).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
        if UInt32(bigEndian: ip.s_addr) >> 22 == 401 { return String(cString: inet_ntoa(ip)) }
    }
    return nil
}

private final class Menu: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let clients = Viewer.Windows()
    private var host: Process?
    private var pipe: Pipe?
    private var url: URL?
    private var code: String?
    private var label = ""
    private var address: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        icon()
        if !SSHSession.hosts.isEmpty { viewer() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        clients.forReopen().focus()
        return false
    }

    private func icon() {
        item.button?.image = NSImage(
            systemSymbolName: host == nil ? "display" : "rectangle.connected.to.line.below",
            accessibilityDescription: "LightDesk")
        item.button?.title = host == nil ? "" : "  " + label
        item.button?.toolTip = host == nil ? "LightDesk" : "LightDesk · " + label
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector? = nil, key: String = "") {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
            entry.target = self
            menu.addItem(entry)
        }
        add("LightDesk   ·   " + (host == nil ? "未共享" : label))
        menu.addItem(.separator())
        add("连接远程桌面…", #selector(viewer), key: "n")
        add("在本机试用原生演示", #selector(nativeDemo))
        add("打开网页兼容版", #selector(webViewer))
        if !clients.all.isEmpty {
            menu.addItem(.separator())
            for (index, client) in clients.all.enumerated() {
                let entry = menu.addItem(
                    withTitle: "\(index + 1)  ·  \(client.title)", action: #selector(Viewer.focus),
                    keyEquivalent: "")
                entry.target = client
            }
        }
        menu.addItem(.separator())
        if host != nil {
            if code != nil {
                add("显示连接码…", #selector(qr))
                add("复制连接码", #selector(copyLink))
            } else if let url {
                if url.host == "127.0.0.1" {
                    add("打开演示页面", #selector(openLink))
                } else {
                    add("显示连接二维码…", #selector(qr))
                }
                add("复制私密链接", #selector(copyLink))
            } else {
                add("正在连接信令服务…")
            }
            add("停止并撤销授权", #selector(stop), key: ".")
        } else {
            add("公网直连 · 无需 VPN")
            add("共享主屏幕 · 仅查看", #selector(view))
            add("共享主屏幕 · 允许控制", #selector(control))
            add("测试公网连接 · 合成画面", #selector(testDirect))
            menu.addItem(.separator())
            add("在本机试用网页演示", #selector(demo))
            address = tunnelIP()
            if let address {
                add("私网   ·   " + address)
                add("私网共享 · 仅查看", #selector(privateView))
                add("私网共享 · 允许控制", #selector(privateControl))
            }
        }
        menu.addItem(.separator())
        add("退出 LightDesk", #selector(quit), key: "q")
    }

    @objc private func demo() { start(["--demo"], "演示") }
    @objc private func testDirect() { start(["--direct", "--demo"], "直连演示") }
    @objc private func view() { share(false) }
    @objc private func control() { share(true) }
    @objc private func privateView() { share(false, privateOnly: true) }
    @objc private func privateControl() { share(true, privateOnly: true) }
    @objc private func viewer() { clients.create().focus() }
    @objc private func nativeDemo() { clients.create().showDemo() }
    @objc private func webViewer() {
        if let page = Bundle.main.url(forResource: "LightDesk", withExtension: "html") {
            NSWorkspace.shared.open(page)
        }
    }
    @objc private func copyLink() {
        guard let value = code ?? url?.absoluteString else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
    @objc private func openLink() { if let url { NSWorkspace.shared.open(url) } }

    private func share(_ control: Bool, privateOnly: Bool = false) {
        var args = ["--direct"]
        if privateOnly {
            guard let address, address == tunnelIP() else { return }
            args = ["--bind", address]
        }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            message("需要屏幕录制权限", "在系统设置的「隐私与安全性」中允许 LightDesk 录制屏幕，重新打开应用后再试。")
            return
        }
        if control && !AXIsProcessTrusted() {
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
            return
        }
        args += ["--share"] + (control ? ["--control"] : [])
        start(args, control ? "允许控制" : "仅查看")
    }

    private func start(_ args: [String], _ name: String) {
        guard host == nil else { return }
        let process = Process()
        let output = Pipe()
        let input = Pipe()
        process.executableURL = Bundle.main.executableURL
        process.arguments = args + ["--port", "0", "--managed"]
        process.standardOutput = output
        process.standardInput = input
        process.terminationHandler = { [weak self] task in
            DispatchQueue.main.async {
                guard let self, self.host === task else { return }
                self.stop()
                self.message("共享已停止", "请检查网络和信令服务是否可用。")
            }
        }
        do {
            try process.run()
            pipe = input
            host = process
            label = name
            icon()
            // A network handshake must never block the menu or the stop action.
            DispatchQueue.global().async {
                let data = output.fileHandleForReading.availableData
                let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.host === process, !line.isEmpty else { return }
                    if line.hasPrefix("LD2-") {
                        self.code = line
                        self.qr()
                    } else if let link = URL(string: line), link.scheme == "http", link.fragment != nil {
                        self.url = link
                        if link.host == "127.0.0.1" { self.openLink() } else { self.qr() }
                    } else {
                        self.stop()
                    }
                }
            }
        } catch { message("启动失败", error.localizedDescription) }
    }

    @objc private func qr() {
        guard let value = code ?? url?.absoluteString else { return }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(value.utf8)
        filter.correctionLevel = "M"
        let alert = NSAlert()
        alert.messageText = "LightDesk · " + label
        alert.informativeText =
            code == nil
            ? "同一私网内的设备可扫码连接。停止共享即可撤销。"
            : "在另一台 Mac 选择「连接远程桌面」，或打开网页兼容版，粘贴连接码。持码者可随时连接，直到你停止共享。请勿公开此码。"
        if let image = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)) {
            let rep = NSCIImageRep(ciImage: image)
            let qr = NSImage(size: rep.size)
            qr.addRepresentation(rep)
            let frame = NSView(
                frame: NSRect(x: 0, y: 0, width: rep.size.width + 48, height: rep.size.height + 48))
            frame.wantsLayer = true
            frame.layer?.backgroundColor = NSColor.white.cgColor
            let view = NSImageView(image: qr)
            view.frame = frame.bounds.insetBy(dx: 24, dy: 24)
            frame.addSubview(view)
            alert.accessoryView = frame
        }
        alert.addButton(withTitle: "完成")
        alert.addButton(withTitle: code == nil ? "复制链接" : "复制连接码")
        alert.addButton(withTitle: "停止共享")
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertSecondButtonReturn: copyLink()
        case .alertThirdButtonReturn: stop()
        default: break
        }
    }

    private func message(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func stop() {
        pipe?.fileHandleForWriting.closeFile()
        pipe = nil
        host = nil
        url = nil
        code = nil
        icon()
    }
    @objc private func quit() {
        stop()
        NSApp.terminate(nil)
    }
    func applicationWillTerminate(_ notification: Notification) {
        clients.closeAll()
        stop()
    }
}

func runMenu() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = Menu()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
