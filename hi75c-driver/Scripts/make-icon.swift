// Draws the app icon: one keycap with light coming out from under it.
// Usage: make-icon <folder.iconset>
import AppKit

let size = 1024.0 // everything below is in these units, origin at the bottom left

func rgb(_ hex: Int, _ alpha: Double = 1) -> CGColor {
    CGColor(
        srgbRed: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255,
        alpha: alpha)
}

func rounded(_ rect: CGRect, _ radius: Double) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: nil)!
}

func draw(in context: CGContext, isSmall: Bool) {
    // The plate has the standard macOS icon shape; anything else gets a grey frame from the system.
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    context.saveGState()
    context.addPath(rounded(plate, 185))
    context.clip()
    context.drawLinearGradient(
        gradient([rgb(0x2B2F3A), rgb(0x101218)]), start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])

    // Small sizes get a bigger key and a stronger glow, or neither would survive.
    let width = isSmall ? 580.0 : 500.0
    let skirt = CGRect(x: 512 - width / 2, y: isSmall ? 262 : 292, width: width, height: width * 0.94)

    // Light: soft blobs of colour behind the lower half of the key.
    let lights = [0xFF3B5C, 0xFFB020, 0x2EE59D, 0x27A9FF, 0xA15CFF]
    for (index, color) in lights.enumerated() {
        let x = skirt.minX + width * (Double(index) + 0.5) / Double(lights.count)
        let center = CGPoint(x: x, y: skirt.minY + 30)
        context.drawRadialGradient(
            gradient([rgb(color, isSmall ? 1 : 0.95), rgb(color, 0)]), startCenter: center, startRadius: 0,
            endCenter: center, endRadius: isSmall ? 230 : 250, options: [])
    }

    // The key: a skirt, and a lighter top face set towards the back.
    context.addPath(rounded(skirt, width * 0.17))
    context.clip()
    context.drawLinearGradient(
        gradient([rgb(0xD9DDE6), rgb(0x9AA1B2)]), start: CGPoint(x: 0, y: skirt.maxY), end: CGPoint(x: 0, y: skirt.minY),
        options: [])
    let top = CGRect(
        x: skirt.minX + width * 0.11, y: skirt.minY + width * 0.2, width: width * 0.78, height: width * 0.68)
    context.addPath(rounded(top, width * 0.12))
    context.clip()
    context.drawLinearGradient(
        gradient([rgb(0xF2F4F8), rgb(0xFFFFFF)]), start: CGPoint(x: 0, y: top.maxY), end: CGPoint(x: 0, y: top.minY),
        options: [])
    context.restoreGState()
}

func png(pixels: Int) throws -> Data {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let context = NSGraphicsContext(bitmapImageRep: bitmap)?.cgContext
    else { throw CocoaError(.fileWriteUnknown) }
    context.scaleBy(x: Double(pixels) / size, y: Double(pixels) / size)
    draw(in: context, isSmall: pixels <= 64)
    guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    return data
}

guard CommandLine.arguments.count == 2 else { fatalError("usage: make-icon <folder.iconset>") }
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try png(pixels: points).write(to: folder.appendingPathComponent("icon_\(points)x\(points).png"))
    try png(pixels: points * 2).write(to: folder.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
