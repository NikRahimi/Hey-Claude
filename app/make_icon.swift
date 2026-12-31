// Draws the app icon: a waveform on a warm gradient. Usage: make_icon <folder.iconset>
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func draw(_ pixels: Int) throws {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let size = CGFloat(pixels)
    let tile = NSRect(x: 0, y: 0, width: size, height: size)
        .insetBy(dx: size * 0.1, dy: size * 0.1)
    let shape = NSBezierPath(roundedRect: tile, xRadius: size * 0.18, yRadius: size * 0.18)
    NSGradient(
        starting: NSColor(red: 0.98, green: 0.62, blue: 0.42, alpha: 1),
        ending: NSColor(red: 0.55, green: 0.32, blue: 0.78, alpha: 1))!.draw(in: shape, angle: -60)
    NSColor.white.withAlphaComponent(0.95).setFill()
    let bar = size * 0.065
    for (index, height) in [0.16, 0.34, 0.48, 0.28, 0.14].enumerated() {
        let x = size / 2 + (CGFloat(index) - 2) * bar * 1.7 - bar / 2
        let rect = NSRect(x: x, y: size / 2 - size * height / 2, width: bar, height: size * height)
        NSBezierPath(roundedRect: rect, xRadius: bar / 2, yRadius: bar / 2).fill()
    }
    NSGraphicsContext.current?.flushGraphics()
    let png = bitmap.representation(using: .png, properties: [:])!
    for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2),
                            (256, 1), (256, 2), (512, 1), (512, 2)] where points * scale == pixels {
        let suffix = scale == 2 ? "@2x" : ""
        try png.write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
    }
}

for pixels in [16, 32, 64, 128, 256, 512, 1024] { try draw(pixels) }
