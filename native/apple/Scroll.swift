import Compression
import CoreVideo
import Foundation

// A vertical move of the NV12 image. [top, bottom) is the scrolling band.
// Positive displacement moves the image up. Rows outside the band stay put.
struct Scroll {
    let top, bottom, delta: Int
    var distance: Int { abs(delta) }
    var exposed: Int { delta > 0 ? bottom - distance : top }

    init?(_ a: Int, _ b: Int, _ shift: Int, height: Int) {
        guard a >= 0, b <= height, a % 2 == 0, b % 2 == 0, shift % 2 == 0, (2...128).contains(abs(shift)),
            b - a > abs(shift)
        else { return nil }
        top = a
        bottom = b
        delta = shift
    }

    struct Plane {
        let base: UnsafeMutableRawPointer
        let stride, width: Int
        init(_ image: CVPixelBuffer, _ i: Int) {
            base = CVPixelBufferGetBaseAddressOfPlane(image, i)!
            stride = CVPixelBufferGetBytesPerRowOfPlane(image, i)
            width = CVPixelBufferGetWidth(image)
        }
        func row(_ y: Int) -> UnsafeMutableRawPointer { base + y * stride }
        func equal(_ start: Int, _ other: Plane, _ from: Int, _ rows: Int) -> Bool {
            if stride == width && other.stride == width {
                return memcmp(row(start), other.row(from), rows * width) == 0
            }
            for i in 0..<rows where memcmp(row(start + i), other.row(from + i), width) != 0 { return false }
            return true
        }
        func copy(_ start: Int, from other: Plane, _ from: Int, _ rows: Int) {
            if stride == width && other.stride == width {
                memcpy(row(start), other.row(from), width * rows)
                return
            }
            for i in 0..<rows { memcpy(row(start + i), other.row(from + i), width) }
        }
    }
}

// Lock only for the copy. Never modify the frame being displayed.
final class ScrollDecoder {
    private var pool: CVPixelBufferPool?
    private var size = CGSize.zero
    var reference: CVPixelBuffer?

    func apply(_ bytes: UnsafePointer<UInt8>, _ count: Int) -> CVPixelBuffer? {
        guard let old = reference, count > 6, CVPixelBufferGetPlaneCount(old) == 2 else { return nil }
        let w = CVPixelBufferGetWidth(old)
        let h = CVPixelBufferGetHeight(old)
        func field(_ i: Int) -> Int { Int(UnsafeRawPointer(bytes + i).loadUnaligned(as: Int16.self).bigEndian) }
        guard let patch = Scroll(field(0), field(2), field(4), height: h) else { return nil }
        let length = w * patch.distance * 3 / 2
        var strip = [UInt8](repeating: 0, count: length + 1)
        guard
            compression_decode_buffer(&strip, length + 1, bytes + 6, count - 6, nil, COMPRESSION_LZ4_RAW)
                == length
        else { return nil }
        if size != CGSize(width: w, height: h) {
            let options: [CFString: Any] = [
                kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h,
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
            ]
            guard CVPixelBufferPoolCreate(nil, nil, options as CFDictionary, &pool) == 0 else { return nil }
            size = CGSize(width: w, height: h)
        }
        var image: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &image) == 0, let image,
            CVPixelBufferLockBaseAddress(old, .readOnly) == 0
        else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(old, .readOnly) }
        guard CVPixelBufferLockBaseAddress(image, []) == 0 else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(image, []) }
        CVBufferPropagateAttachments(old, image)
        strip.withUnsafeBytes { raw in
            var src = raw.baseAddress!
            for i in 0...1 {
                let prev = Scroll.Plane(old, i)
                let dst = Scroll.Plane(image, i)
                let a = patch.top >> i
                let b = patch.bottom >> i
                let d = patch.delta >> i
                dst.copy(0, from: prev, 0, a)
                dst.copy(a + max(0, -d), from: prev, a + max(0, d), b - a - abs(d))
                dst.copy(b, from: prev, b, (h >> i) - b)
                for y in 0..<abs(d) {
                    memcpy(dst.row((patch.exposed >> i) + y), src, w)
                    src += w
                }
            }
        }
        reference = image
        return image
    }
}
