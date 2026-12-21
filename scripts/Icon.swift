// Render the same geometric mark as the browser's SVG at Finder icon sizes.
import AppKit

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let mobile = CommandLine.arguments.contains("--ios")
for side in mobile ? [1024] : [16, 32, 128, 256, 512] {
    for scale in mobile ? [1] : [1, 2] {
        let pixels = side * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: mobile ? 3 : 4, hasAlpha: !mobile, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
        let ctx = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x: CGFloat(pixels) / 40, y: CGFloat(pixels) / 40)
        let tile = NSBezierPath(
            roundedRect: NSRect(x: 4, y: 4, width: 32, height: 32), xRadius: 7.5, yRadius: 7.5)
        NSColor(srgbRed: 0.26, green: 0.36, blue: 0.95, alpha: 1).setFill()
        if mobile { NSRect(x: 0, y: 0, width: 40, height: 40).fill() } else { tile.fill() }
        NSColor.white.setFill()
        NSRect(x: 12, y: 12, width: 5, height: 16).fill()
        NSRect(x: 12, y: 12, width: 16, height: 5).fill()
        NSColor(srgbRed: 0.63, green: 0.84, blue: 1, alpha: 1).setFill()
        NSRect(x: 21, y: 21, width: 7, height: 7).fill()
        ctx.flushGraphics()
        NSGraphicsContext.current = nil
        let name = mobile ? "Icon\(side).png" : "icon_\(side)x\(side)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name))
    }
}
