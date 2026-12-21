import CoreVideo
import Foundation

@main
struct ScrollTest {
    static func frame(_ w: Int, _ h: Int, _ offset: Int, _ margin: Int) -> CVPixelBuffer {
        var image: CVPixelBuffer?
        precondition(
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &image) == 0)
        let b = image!
        CVPixelBufferLockBaseAddress(b, [])
        defer { CVPixelBufferUnlockBaseAddress(b, []) }
        for i in 0...1 {
            let plane = Scroll.Plane(b, i)
            for y in 0..<(h >> i) {
                let fixed = y < margin >> i || y >= (h - margin) >> i
                memset(plane.row(y), Int32((y + (fixed ? 0 : offset >> i) + 17 * i) & 255), w)
            }
        }
        return b
    }
    static func main() {
        let encoder = ScrollEncoder()
        let decoder = ScrollDecoder()
        for (w, h) in [(642, 480), (2560, 1440), (5120, 2880)] {
            for margin in [0, 48] {
                var prev = frame(w, h, 0, margin)
                decoder.reference = prev
                for pos in [16, 32, 16, 0, -2, 36, 0] {
                    let next = frame(w, h, pos, margin)
                    guard let wire = encoder.encode(prev, next, limit: 16374) else { fatalError("no patch") }
                    precondition(wire[4..<8] == Data("LDsc".utf8))
                    wire.withUnsafeBytes { raw in
                        let ptr = raw.bindMemory(to: UInt8.self).baseAddress! + 8
                        precondition(decoder.apply(ptr, 6) == nil)
                        guard let result = decoder.apply(ptr, wire.count - 8) else {
                            fatalError("invalid patch")
                        }
                        CVPixelBufferLockBaseAddress(result, .readOnly)
                        CVPixelBufferLockBaseAddress(next, .readOnly)
                        for i in 0...1 {
                            precondition(Scroll.Plane(result, i).equal(0, Scroll.Plane(next, i), 0, h >> i))
                        }
                        CVPixelBufferUnlockBaseAddress(result, .readOnly)
                        CVPixelBufferUnlockBaseAddress(next, .readOnly)
                    }
                    prev = next
                }
                let edited = frame(w, h, 16, margin)
                CVPixelBufferLockBaseAddress(edited, [])
                Scroll.Plane(edited, 1).row(h / 4).storeBytes(of: UInt8(255), as: UInt8.self)
                CVPixelBufferUnlockBaseAddress(edited, [])
                precondition(encoder.encode(prev, edited, limit: 16374) == nil)
                precondition(encoder.encode(prev, frame(w, h, 17, margin), limit: 16374) == nil)
            }
            print("NV12 round trip + edit fallback", w, h)
        }
    }
}
