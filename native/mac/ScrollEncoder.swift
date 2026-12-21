import Compression
import CoreVideo
import Foundation

// Sample to find candidates, then compare every retained byte on both planes.
// An odd shift, an edit, a moving overlay or an expensive strip falls back to video.
final class ScrollEncoder {
    private var lastDelta = 0
    private var scratch = [UInt8]()
    private var compressed = [UInt8](repeating: 0, count: 16384 - 10)

    func encode(_ old: CVPixelBuffer, _ image: CVPixelBuffer, limit: Int) -> Data? {
        let w = CVPixelBufferGetWidth(image)
        let h = CVPixelBufferGetHeight(image)
        guard h >= 320, h % 2 == 0, CVPixelBufferGetWidth(old) == w, CVPixelBufferGetHeight(old) == h,
            CVPixelBufferGetPlaneCount(image) == 2, CVPixelBufferGetPlaneCount(old) == 2,
            CVPixelBufferLockBaseAddress(old, .readOnly) == 0
        else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(old, .readOnly) }
        guard CVPixelBufferLockBaseAddress(image, .readOnly) == 0 else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        let prev = Scroll.Plane(old, 0)
        let now = Scroll.Plane(image, 0)
        let uv = Scroll.Plane(old, 1)
        let next = Scroll.Plane(image, 1)
        var top = 0
        var bottom = h
        func matches(_ y: Int, _ from: Int, _ rows: Int) -> Bool {
            now.equal(y, prev, from, rows) && next.equal(y / 2, uv, from / 2, rows / 2)
        }
        // Bound the full-frame scans even on a nearly blank document.
        var scans = 0
        func verify(_ d: Int) -> Scroll? {
            guard scans < 4, d != 0, now.equal(h / 2, prev, h / 2 + d, 12) else { return nil }
            scans += 1
            if !matches(max(0, -d), max(0, d), h - abs(d)) {
                while top < h / 3 && matches(top, top, 2) { top += 2 }
                while bottom > 2 * h / 3 && matches(bottom - 2, bottom - 2, 2) { bottom -= 2 }
                guard bottom - top > abs(d), matches(top + max(0, -d), top + max(0, d), bottom - top - abs(d))
                else { return nil }
            } else {
                top = 0
                bottom = h
            }
            return Scroll(top, bottom, d, height: h)
        }
        var patch = verify(lastDelta)
        if patch == nil {
            for n in stride(from: 2, through: 128, by: 2) {
                patch = verify(n) ?? verify(-n)
                if patch != nil { break }
            }
        }
        guard let patch else {
            lastDelta = 0
            return nil
        }
        lastDelta = patch.delta
        let raw = w * patch.distance * 3 / 2
        if scratch.count < raw { scratch = [UInt8](repeating: 0, count: raw) }
        scratch.withUnsafeMutableBytes { data in
            var dst = data.baseAddress!
            for i in 0...1 {
                let plane = i == 0 ? now : next
                for y in 0..<(patch.distance >> i) {
                    memcpy(dst, plane.row((patch.exposed >> i) + y), w)
                    dst += w
                }
            }
        }
        let cap = min(limit, compressed.count)
        let n = compression_encode_buffer(&compressed, cap, scratch, raw, nil, COMPRESSION_LZ4_RAW)
        guard n > 0 else { return nil }
        var data = Data()
        for field in [UInt32(n + 10), 0x4c44_7363] {
            withUnsafeBytes(of: field.bigEndian) { data.append(contentsOf: $0) }
        }
        for field in [patch.top, patch.bottom, patch.delta] {
            withUnsafeBytes(of: Int16(field).bigEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: compressed.prefix(n))
        return data
    }
}
