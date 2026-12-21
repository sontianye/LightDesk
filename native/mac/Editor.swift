import CoreText
import CoreVideo
import Foundation

// Draw a long, synthetic editor page once. Copy a moving viewport into
// IOSurfaces before submission, outside the codec latency measurement.
struct Editor {
    let width, height: Int
    let page: CGContext
    let pool: CVPixelBufferPool

    init(_ w: Int, _ h: Int) {
        width = w
        height = h
        page = CGContext(
            data: nil, width: w, height: h * 2, bitsPerComponent: 8,
            bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        page.setFillColor(gray: 0.17, alpha: 1)
        page.fill(CGRect(x: 0, y: 0, width: w, height: h * 2))
        page.setFillColor(gray: 0.86, alpha: 1)
        let font = CTFontCreateWithName("Menlo" as CFString, 24, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        let rows = [
            "func refresh(_ index: Int) async throws {", "    let record = await cache.get(index)",
            "    guard let data = record else { return }", "    entries[index] = data.map { $0 + 1 }",
            "    try await store.save(entries)", "}", "// Navigation and layout", "",
        ]
        for column in 0..<(w / 1100) {
            for i in 0..<(2 * h / 36) {
                let n = i + column * 173
                let label = String(format: "%5d    ", n) + rows[n % rows.count]
                let line = CTLineCreateWithAttributedString(
                    NSAttributedString(string: label, attributes: attributes))
                page.textPosition = CGPoint(x: column * 1100 + 20, y: h * 2 - 36 * (i + 1))
                CTLineDraw(line, page)
            }
        }
        var p: CVPixelBufferPool?
        let config: [CFString: Any] = [
            kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h,
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
        ]
        check(CVPixelBufferPoolCreate(nil, nil, config as CFDictionary, &p), "pixel buffer pool")
        pool = p!
    }

    func frame(_ index: Int) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        check(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer), "pixel buffer")
        let b = buffer!
        check(CVPixelBufferLockBaseAddress(b, []), "lock")
        defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let offset = height - abs(index * 16 % (2 * height) - height)
        let src = page.data!.advanced(by: offset * width)
        let dst = CVPixelBufferGetBaseAddressOfPlane(b, 0)!
        let pitch = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        if pitch == width {
            memcpy(dst, src, width * height)
        } else {
            for y in 0..<height { memcpy(dst + y * pitch, src + y * width, width) }
        }
        memset(
            CVPixelBufferGetBaseAddressOfPlane(b, 1)!, 128,
            CVPixelBufferGetBytesPerRowOfPlane(b, 1) * height / 2)
        return b
    }
}
