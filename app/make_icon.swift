// Draws the app icon: a leaning "!" on Claude orange, with the Claude logo for its dot.
// Usage: make_icon <folder.iconset> <logo.svg>
// The Claude name and logo belong to Anthropic. This is for personal use.
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let logo = NSImage(contentsOfFile: CommandLine.arguments[2])!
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
    NSColor(srgbRed: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 1).setFill()
    shape.fill()

    // The logo stays upright, at the foot of the leaning stroke.
    let dot = size * 0.26
    logo.draw(in: NSRect(x: size * 0.466 - dot / 2, y: size * 0.292 - dot / 2,
                         width: dot, height: dot))

    // The stroke uses a 1 x 1 canvas, leaning a little to the right.
    let lean = NSAffineTransform()
    lean.scale(by: size)
    lean.translateX(by: 0.5, yBy: 0.5)
    lean.rotate(byDegrees: -9)
    lean.translateX(by: -0.5, yBy: -0.5)
    lean.concat()
    NSColor.white.set()

    let stem = NSBezierPath()
    stem.move(to: NSPoint(x: 0.415, y: 0.785))
    stem.line(to: NSPoint(x: 0.585, y: 0.785))
    stem.line(to: NSPoint(x: 0.537, y: 0.500))
    stem.line(to: NSPoint(x: 0.463, y: 0.500))
    stem.close()
    stem.lineJoinStyle = .round
    stem.lineWidth = 0.06
    stem.fill()
    stem.stroke()
    NSGraphicsContext.current?.flushGraphics()
    let png = bitmap.representation(using: .png, properties: [:])!
    for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2),
                            (256, 1), (256, 2), (512, 1), (512, 2)] where points * scale == pixels {
        let suffix = scale == 2 ? "@2x" : ""
        try png.write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
    }
}

for pixels in [16, 32, 64, 128, 256, 512, 1024] { try draw(pixels) }
