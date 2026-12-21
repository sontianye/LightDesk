import Foundation
import ImageIO
import QuartzCore

// Main thread except for PNG decoding. Each change retires both the
// in-flight chunks and any decode that has not reached the screen yet.
final class Still {
    let layer = CALayer()
    private let timer = DispatchSource.makeTimerSource(queue: .main)
    private var generation: UInt32 = 0
    private var request: UInt32?
    private var buffer = Data()
    private var earliest = DispatchTime.now()
    private var size = CGSize.zero

    init(_ link: Connection) {
        layer.actions = ["contents": NSNull()]
        timer.setEventHandler { [weak self, weak link] in
            guard let self, let link else { return }
            self.request = self.generation
            self.earliest = .now() + .milliseconds(800)
            link.send(["t": "detail", "id": self.generation])
        }
        timer.resume()
    }
    deinit { timer.cancel() }

    func changed(_ dimensions: CGSize? = nil) {
        if let dimensions { size = dimensions }
        generation &+= 1
        if request != nil {
            request = nil
            buffer = Data()
        }
        if layer.contents != nil { layer.contents = nil }
        timer.schedule(deadline: max(earliest, .now() + .milliseconds(550)))
    }

    func receive(_ chunk: Data) {
        guard let id = request, chunk.count > 8 else { return }
        let (serial, total) = chunk.withUnsafeBytes { raw in
            (
                raw.loadUnaligned(as: UInt32.self).bigEndian,
                Int(raw.loadUnaligned(fromByteOffset: 4, as: UInt32.self).bigEndian)
            )
        }
        guard id == serial, total <= 1536 * 1024, buffer.count + chunk.count - 8 <= total else { return }
        buffer.append(chunk.dropFirst(8))
        guard buffer.count == total else { return }
        request = nil
        let data = buffer
        buffer = Data()
        guard data.count >= 24, data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { return }
        let dimensions = data.withUnsafeBytes { raw in
            CGSize(
                width: Int(raw.loadUnaligned(fromByteOffset: 16, as: UInt32.self).bigEndian),
                height: Int(raw.loadUnaligned(fromByteOffset: 20, as: UInt32.self).bigEndian))
        }
        guard dimensions == size else { return }
        DispatchQueue.global(qos: .utility).async {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let image = CGImageSourceCreateImageAtIndex(
                    source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            else { return }
            DispatchQueue.main.async { [weak self] in
                guard self?.generation == id else { return }
                self?.layer.contents = image
            }
        }
    }
}
