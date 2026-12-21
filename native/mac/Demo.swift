import AppKit

// The demo never instantiates Input or touches ScreenCaptureKit.
final class Demo {
    private let timer = DispatchSource.makeTimerSource(flags: .strict, queue: captureQueue)
    private var pool: CVPixelBufferPool?
    private var point = CGPoint(x: 640, y: 455)
    private var message = "点击、滚动或输入文字，试试响应速度"
    private var pulse = 0.0
    private var typed = ""
    private var nextPage: (() -> Void)?

    init(_ width: Int, _ height: Int, _ fps: Int, _ encoder: Encoder) {
        timer.schedule(deadline: .now(), repeating: 1.0 / Double(fps), leeway: .microseconds(100))
        // Reuse the codec benchmark's moving NV12 source so a browser test can
        // exercise the full streaming pipeline without recording a desktop.
        let scene = ProcessInfo.processInfo.environment["LIGHTDESK_DEMO"]
        if scene == "scroll" || scene == "read" {
            let editor = Editor(width, height)
            var index = 0
            let render = {
                encoder.update(editor.frame(index), still: true)
                index += 1
            }
            if scene == "read" {
                nextPage = render
                timer.cancel()
                captureQueue.async { render() }
            } else {
                timer.setEventHandler(handler: render)
            }
            timer.resume()
            return
        }
        let attrs: [CFString: Any] = [
            kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
        ]
        check(CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool), "Demo pool")
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            autoreleasepool {
                var frame: CVPixelBuffer?
                check(CVPixelBufferPoolCreatePixelBuffer(nil, self.pool!, &frame), "Demo image")
                self.draw(frame!, width, height)
                encoder.update(frame!)
            }
        }
        timer.resume()
    }

    func receive(_ e: Control) {
        if e.t == "wheel" || e.down == true { nextPage?() }
        if let x = e.x, let y = e.y { point = CGPoint(x: x * 1280, y: (1 - y) * 720) }
        if e.t == "button", e.down == true {
            pulse = CACurrentMediaTime()
            message = "已收到点击"
        }
        if e.t == "wheel" { message = "已收到滚动" }
        if let text = e.text {
            typed = String((typed + text).suffix(28))
            message = typed
        }
        if let code = e.code, e.down == true { message = "按键  ·  " + String(code.prefix(32)) }
    }

    private func draw(_ image: CVPixelBuffer, _ width: Int, _ height: Int) {
        CVPixelBufferLockBaseAddress(image, [])
        defer { CVPixelBufferUnlockBaseAddress(image, []) }
        let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(image), width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(image),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
        ctx.scaleBy(x: Double(width) / 1280, y: Double(height) / 720)
        let ink = NSColor(srgbRed: 0.075, green: 0.095, blue: 0.14, alpha: 1)
        let blue = NSColor(srgbRed: 0.38, green: 0.63, blue: 1, alpha: 1)
        ctx.setFillColor(ink.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
        func label(_ text: String, y: CGFloat, size: CGFloat, color: NSColor) {
            let attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: color, .font: NSFont.systemFont(ofSize: size, weight: .medium),
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
            ctx.textPosition = CGPoint(x: 640 - CTLineGetTypographicBounds(line, nil, nil, nil) / 2, y: y)
            CTLineDraw(line, ctx)
        }
        let time = CACurrentMediaTime()
        label("LIGHTDESK     /     本机演示", y: 475, size: 19, color: blue)
        label("画面已连接", y: 370, size: 58, color: .white)
        label(message, y: 310, size: 24, color: .lightGray)
        ctx.setFillColor(NSColor.darkGray.cgColor)
        ctx.fill(CGRect(x: 390, y: 225, width: 500, height: 2))
        ctx.setFillColor(blue.cgColor)
        ctx.fillEllipse(in: CGRect(x: 632 + 250 * sin(time * 2), y: 218, width: 16, height: 16))
        let radius = 6 + max(0, 0.32 - (time - pulse)) * 70
        ctx.fillEllipse(
            in: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
    }
}
