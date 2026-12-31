// Draws the app icon: a leaning "!" on orange, with a starburst for its dot. Usage: make_icon <folder.iconset>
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
        .insetBy(dx: size * 100 / 1024, dy: size * 100 / 1024)
    let shape = NSBezierPath(roundedRect: tile, xRadius: size * 0.18, yRadius: size * 0.18)
    NSGradient(
        starting: NSColor(red: 1.00, green: 0.58, blue: 0.24, alpha: 1),
        ending: NSColor(red: 0.96, green: 0.42, blue: 0.10, alpha: 1))!.draw(in: shape, angle: -90)

    // Everything below uses a 1 x 1 canvas, leaning a little to the right.
    let lean = NSAffineTransform()
    lean.scale(by: size)
    lean.translateX(by: 0.5, yBy: 0.5)
    lean.rotate(byDegrees: -9)
    lean.translateX(by: -0.5, yBy: -0.5)
    lean.concat()
    NSColor.white.set()

    let stem = NSBezierPath()
    stem.move(to: NSPoint(x: 0.415, y: 0.765))
    stem.line(to: NSPoint(x: 0.585, y: 0.765))
    stem.line(to: NSPoint(x: 0.537, y: 0.475))
    stem.line(to: NSPoint(x: 0.463, y: 0.475))
    stem.close()
    stem.lineJoinStyle = .round
    stem.lineWidth = 0.06
    stem.fill()
    stem.stroke()

    let burst = NSBezierPath()
    for petal in 0..<10 {
        let angle = CGFloat(petal) * .pi / 5 + .pi / 10
        burst.move(to: NSPoint(x: 0.5, y: 0.295))
        burst.line(to: NSPoint(x: 0.5 + cos(angle) * 0.094, y: 0.295 + sin(angle) * 0.094))
    }
    burst.lineCapStyle = .round
    burst.lineWidth = 0.034
    burst.stroke()
    NSGraphicsContext.current?.flushGraphics()
    let png = bitmap.representation(using: .png, properties: [:])!
    for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2),
                            (256, 1), (256, 2), (512, 1), (512, 2)] where points * scale == pixels {
        let suffix = scale == 2 ? "@2x" : ""
        try png.write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
    }
}

for pixels in [16, 32, 64, 128, 256, 512, 1024] { try draw(pixels) }
