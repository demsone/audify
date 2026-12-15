import AppKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    fputs("Usage: IconMaker <output-iconset>\n", stderr)
    exit(2)
}

let output = URL(fileURLWithPath: arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let icons: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)
]

func makeIcon(size: Int, destination: URL) throws {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { throw CocoaError(.fileWriteUnknown) }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current?.imageInterpolation = .high
    let rect = NSRect(x: 0, y: 0, width: size, height: size)
    NSColor.clear.setFill()
    rect.fill()

    let inset = CGFloat(size) * 0.055
    let tile = NSBezierPath(roundedRect: rect.insetBy(dx: inset, dy: inset), xRadius: CGFloat(size) * 0.215, yRadius: CGFloat(size) * 0.215)
    let gradient = NSGradient(colors: [
        NSColor(red: 0.10, green: 0.13, blue: 0.28, alpha: 1),
        NSColor(red: 0.28, green: 0.25, blue: 0.72, alpha: 1),
        NSColor(red: 0.62, green: 0.24, blue: 0.74, alpha: 1)
    ])!
    gradient.draw(in: tile, angle: -42)

    NSGraphicsContext.current?.shouldAntialias = true
    let center = CGFloat(size) * 0.5
    let usable = CGFloat(size) * 0.58
    let bars = 17
    let stroke = max(1.5, CGFloat(size) * 0.035)
    let spacing = usable / CGFloat(bars - 1)
    for index in 0..<bars {
        let normalized = Double(index) / Double(bars - 1)
        let envelope = sin(normalized * .pi)
        let modulation = 0.56 + 0.44 * abs(sin(Double(index) * 1.83))
        let height = CGFloat(envelope * modulation) * CGFloat(size) * 0.41 + CGFloat(size) * 0.055
        let x = center - usable / 2 + CGFloat(index) * spacing
        let line = NSBezierPath()
        line.move(to: NSPoint(x: x, y: center - height / 2))
        line.line(to: NSPoint(x: x, y: center + height / 2))
        line.lineWidth = stroke
        line.lineCapStyle = .round
        NSColor.white.withAlphaComponent(index == bars / 2 ? 1 : 0.86).setStroke()
        line.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
    guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try data.write(to: destination)
}

for (name, size) in icons { try makeIcon(size: size, destination: output.appendingPathComponent(name)) }
