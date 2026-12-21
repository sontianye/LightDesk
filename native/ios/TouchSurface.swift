import UIKit

// The full view acts as a trackpad, including the margins around the video.
// Keep the pointer in view at high zoom without sending viewport changes.
final class TouchSurface: UIView {
    let display = Display()
    private let cursor = CALayer()
    private weak var link: Connection?
    private var position = CGPoint(x: 0.5, y: 0.5)
    private var size = CGSize.zero
    private var zoom: CGFloat = 1
    private var sequence = 0
    private var dragStart = CGPoint.zero
    private var dragging = false
    private var still: Still?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        layer.addSublayer(display.layer)
        cursor.bounds = CGRect(x: 0, y: 0, width: 13, height: 13)
        cursor.cornerRadius = 6.5
        cursor.backgroundColor = UIColor.systemBlue.cgColor
        cursor.borderColor = UIColor.white.cgColor
        cursor.borderWidth = 2
        cursor.isHidden = true
        layer.addSublayer(cursor)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(movePointer))
        pan.maximumNumberOfTouches = 1
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(scroll))
        wheel.minimumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(magnify))
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(press))
        hold.minimumPressDuration = 0.35
        hold.numberOfTouchesRequired = 1
        let tap = UITapGestureRecognizer(target: self, action: #selector(click))
        for gesture in [tap, pan, hold, pinch, wheel] { addGestureRecognizer(gesture) }
    }
    required init?(coder: NSCoder) { nil }

    func frame(_ image: CVPixelBuffer, from connection: Connection) {
        if size == .zero {
            if connection.detail {
                let overlay = Still(connection)
                still = overlay
                layer.insertSublayer(overlay.layer, below: cursor)
            }
            if connection.mode != "View" {
                link = connection
                cursor.isHidden = false
            }
        }
        let next = CGSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
        if size != next {
            size = next
            setNeedsLayout()
        }
        still?.changed(size)
    }
    func receive(_ bytes: Data) { still?.receive(bytes) }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard size.width > 0 else { return }
        let scale = min(bounds.width / size.width, bounds.height / size.height) * zoom
        let w = scale * size.width
        let h = scale * size.height
        func origin(_ start: CGFloat, _ len: CGFloat, _ extent: CGFloat) -> CGFloat {
            if len <= extent { return (extent - len) / 2 }
            return min(0, max(extent - len, extent / 2 - start * len))
        }
        let rect = CGRect(
            x: origin(position.x, w, bounds.width), y: origin(position.y, h, bounds.height), width: w, height: h
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        display.layer.frame = rect
        still?.layer.frame = rect
        cursor.position = CGPoint(x: rect.minX + w * position.x, y: rect.minY + h * position.y)
        CATransaction.commit()
    }

    private func send(_ type: String, _ fields: [String: Any] = [:]) {
        sequence += 1
        var body = fields
        body["t"] = type
        body["seq"] = sequence
        body["x"] = position.x
        body["y"] = position.y
        if type != "move" { still?.changed() }
        link?.send(body)
    }
    func release() {
        dragging = false
        send("reset")
    }
    func key(_ name: String) {
        for down in [true, false] { send("key", ["code": name, "down": down]) }
    }
    func text(_ string: String) {
        send("text", ["text": String(string.prefix(link?.os == "linux" ? 128 : 1024))])
    }
    private func button(_ number: Int, _ down: Bool) { send("button", ["button": number, "down": down]) }
    private func shift(_ delta: CGPoint) {
        let rect = display.layer.bounds
        guard rect.width > 0, rect.height > 0 else { return }
        position.x = min(1, max(0, position.x + delta.x / rect.width))
        position.y = min(1, max(0, position.y + delta.y / rect.height))
        setNeedsLayout()
        send("move")
    }
    @objc private func click() {
        button(0, true)
        button(0, false)
    }
    @objc private func movePointer(_ pan: UIPanGestureRecognizer) {
        shift(pan.translation(in: self))
        pan.setTranslation(.zero, in: self)
    }
    @objc private func press(_ hold: UILongPressGestureRecognizer) {
        let p = hold.location(in: self)
        switch hold.state {
        case .began: dragStart = p
        case .changed:
            let delta = CGPoint(x: p.x - dragStart.x, y: p.y - dragStart.y)
            if !dragging {
                guard hypot(delta.x, delta.y) > 4 else { return }
                dragging = true
                button(0, true)
            }
            shift(delta)
            dragStart = p
        case .ended:
            if dragging {
                button(0, false)
            } else {
                button(2, true)
                button(2, false)
            }
            dragging = false
        default: release()
        }
    }
    @objc private func scroll(_ pan: UIPanGestureRecognizer) {
        let delta = pan.translation(in: self)
        pan.setTranslation(.zero, in: self)
        if link == nil {
            shift(CGPoint(x: -delta.x, y: -delta.y))
        } else {
            send("wheel", ["dx": -delta.x * 2, "dy": -delta.y * 2])
        }
    }
    @objc private func magnify(_ recognizer: UIPinchGestureRecognizer) {
        zoom = min(6, max(1, zoom * recognizer.scale))
        recognizer.scale = 1
        setNeedsLayout()
    }
}
