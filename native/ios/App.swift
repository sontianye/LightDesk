import UIKit

@main
final class App: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private let viewer = RemoteDesk()
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = viewer
        self.window = window
        window.makeKeyAndVisible()
        return true
    }
    func applicationWillResignActive(_ application: UIApplication) { viewer.releaseInput() }
    func applicationDidEnterBackground(_ application: UIApplication) { viewer.close() }
}

private final class RemoteDesk: UIViewController {
    private let invite = UITextField()
    private let sizes = UISegmentedControl(items: ["720p", "1080p", "1440p", "4K", "5K"])
    private let rates = UISegmentedControl(items: ["30 FPS", "60 FPS", "120 FPS"])
    private let form = UIStackView()
    private let hint = UILabel()
    private let action = UIButton(configuration: .filled())
    private let controls = UIStackView()
    private var link: Connection?
    private var canvas: TouchSurface?
    private let widths = [1280, 1920, 2560, 3840, 5120]
    private let fps = [30, 60, 120]

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let name = UILabel()
        name.text = "LightDesk"
        name.font = .systemFont(ofSize: 32, weight: .bold)
        name.textAlignment = .center
        invite.placeholder = "粘贴主机的 LD2- 连接码"
        invite.borderStyle = .roundedRect
        invite.isSecureTextEntry = true
        invite.autocorrectionType = .no
        invite.autocapitalizationType = .none
        invite.returnKeyType = .go
        invite.addTarget(self, action: #selector(toggle), for: .editingDidEndOnExit)
        sizes.selectedSegmentIndex = 2
        rates.selectedSegmentIndex = UIScreen.main.maximumFramesPerSecond >= 120 ? 2 : 1
        sizes.addTarget(self, action: #selector(selectSize), for: .valueChanged)
        hint.textAlignment = .center
        hint.textColor = .secondaryLabel
        hint.numberOfLines = 2
        hint.font = .systemFont(ofSize: 13)
        action.addTarget(self, action: #selector(toggle), for: .touchUpInside)
        action.heightAnchor.constraint(equalToConstant: 44).isActive = true
        form.axis = .vertical
        form.spacing = 14
        for row in [name, invite, sizes, rates, action, hint] as [UIView] { form.addArrangedSubview(row) }
        view.addSubview(form)
        form.translatesAutoresizingMaskIntoConstraints = false
        let safe = view.safeAreaLayoutGuide
        let width = form.widthAnchor.constraint(equalToConstant: 390)
        width.priority = .defaultHigh
        let center = form.centerYAnchor.constraint(equalTo: safe.centerYAnchor)
        center.priority = .defaultHigh
        let keyboard = invite.bottomAnchor.constraint(
            lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor, constant: -8)
        keyboard.priority = UILayoutPriority(950)
        NSLayoutConstraint.activate([
            width, center, keyboard, form.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            form.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -36),
        ])
        controls.distribution = .fillEqually
        controls.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(controls)
        let commands = [
            ("文字", ""), ("退格", "Backspace"), ("换行", "Enter"), ("Tab", "Tab"), ("Esc", "Escape"),
            ("断开", "close"),
        ]
        for (label, key) in commands {
            let button = UIButton(type: .system)
            button.setTitle(label, for: .normal)
            button.addAction(
                UIAction { [weak self] _ in
                    if key == "close" {
                        self?.close()
                    } else if key.isEmpty {
                        self?.sendText()
                    } else {
                        self?.canvas?.key(key)
                    }
                }, for: .touchUpInside)
            controls.addArrangedSubview(button)
        }
        NSLayoutConstraint.activate([
            controls.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            controls.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            controls.heightAnchor.constraint(equalToConstant: 44),
        ])
        close()
    }

    @objc private func selectSize() {
        let high = sizes.selectedSegmentIndex > 2
        if high && rates.selectedSegmentIndex == 2 { rates.selectedSegmentIndex = 1 }
        rates.setEnabled(!high, forSegmentAt: 2)
    }
    @objc private func toggle() {
        if link != nil {
            close()
            return
        }
        let code = (invite.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.hasPrefix("LD2-"), code.utf8.count == 47, !code.utf8.contains(0) else {
            hint.text = "请粘贴完整的连接码"
            return
        }
        let w = widths[sizes.selectedSegmentIndex]
        let f = fps[rates.selectedSegmentIndex]
        invite.resignFirstResponder()
        invite.text = nil
        for field in [invite, sizes, rates] as [UIControl] { field.isEnabled = false }
        hint.text = "正在连接主机…"
        action.setTitle("取消连接", for: .normal)
        let next = Connection()
        let screen = TouchSurface(frame: .zero)
        link = next
        canvas = screen
        next.chunk = { [weak screen] data in
            DispatchQueue.main.async { [weak screen] in screen?.receive(data) }
        }
        let display = screen.display
        next.output = { [weak self, weak next, weak screen] image in
            display.present(image) { [weak self, weak next, weak screen] image in
                guard let self, let next, let screen, self.link === next else { return }
                if screen.superview == nil { self.show(screen, next) }
                screen.frame(image, from: next)
            }
        }
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            next.run(code: code, width: w, fps: f, hevc: true)
            DispatchQueue.main.async {
                guard let self, self.link === next else { return }
                self.close()
                self.hint.text = next.error
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self, weak next] in
            guard let self, let next, self.link === next, !self.form.isHidden else { return }
            self.close()
            self.hint.text = "未收到画面，请检查网络或降低分辨率。"
        }
    }
    private func show(_ screen: TouchSurface, _ current: Connection) {
        form.isHidden = true
        controls.isHidden = false
        for v in controls.arrangedSubviews.dropLast() { v.isHidden = current.mode == "View" }
        screen.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(screen)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            screen.topAnchor.constraint(equalTo: safe.topAnchor),
            screen.bottomAnchor.constraint(equalTo: controls.topAnchor),
            screen.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            screen.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
        ])
        UIApplication.shared.isIdleTimerDisabled = true
    }
    private func sendText() {
        releaseInput()
        let prompt = UIAlertController(title: "发送文字", message: nil, preferredStyle: .alert)
        prompt.addTextField()
        prompt.addAction(UIAlertAction(title: "取消", style: .cancel))
        prompt.addAction(
            UIAlertAction(title: "发送", style: .default) { [weak self, weak prompt] _ in
                if let text = prompt?.textFields?.first?.text, !text.isEmpty { self?.canvas?.text(text) }
            })
        present(prompt, animated: true)
    }
    func releaseInput() { canvas?.release() }
    func close() {
        releaseInput()
        link?.stop()
        link = nil
        canvas?.removeFromSuperview()
        canvas = nil
        UIApplication.shared.isIdleTimerDisabled = false
        presentedViewController?.dismiss(animated: false)
        for field in [invite, sizes, rates] as [UIControl] { field.isEnabled = true }
        action.setTitle("连接桌面", for: .normal)
        hint.text = "单指移动 · 点按点击 · 长按右键或拖动\n双指滚动 · 捏合缩放"
        controls.isHidden = true
        form.isHidden = false
    }
}
