// Erzeugt das App-Icon (gleiches Design wie das Start-Symbol).
// Nutzung: swiftc tools/make_icon.swift -o /tmp/mi && /tmp/mi /tmp/AppIcon.iconset && iconutil -c icns /tmp/AppIcon.iconset -o Resources/AppIcon.icns
import AppKit

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

for (s, name) in [(16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"), (128, "128x128"),
                  (256, "128x128@2x"), (256, "256x256"), (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x")] {
    let S = CGFloat(s)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: s, pixelsHigh: s, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // macOS-Raster: Icon-Fläche ca. 80 % der Leinwand
    let inset = S * 0.1
    let r = NSRect(x: inset, y: inset, width: S - 2 * inset, height: S - 2 * inset)
    let radius = r.width * 0.225
    let shape = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)

    // Schatten
    NSGraphicsContext.current?.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = S * 0.025
    shadow.shadowOffset = NSSize(width: 0, height: -S * 0.012)
    shadow.set()
    NSColor(red: 0.16, green: 0.38, blue: 0.96, alpha: 1).setFill()
    shape.fill()
    NSGraphicsContext.current?.restoreGraphicsState()

    // Verlauf + Glanz
    NSGradient(colors: [NSColor(red: 0.38, green: 0.70, blue: 1, alpha: 1),
                        NSColor(red: 0.16, green: 0.38, blue: 0.96, alpha: 1)])!.draw(in: shape, angle: -90)
    NSGraphicsContext.current?.saveGraphicsState()
    shape.addClip()
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.28), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2), angle: -90)
    NSGraphicsContext.current?.restoreGraphicsState()
    NSColor.white.withAlphaComponent(0.22).setStroke()
    shape.lineWidth = max(1, r.width * 0.012)
    shape.stroke()

    // 3 × 3 weiße Kacheln
    let tile = r.width * 0.15, gap = r.width * 0.075
    let grid = tile * 3 + gap * 2
    let ox = r.midX - grid / 2, oy = r.midY - grid / 2
    NSColor.white.setFill()
    for i in 0..<3 { for j in 0..<3 {
        let tr = NSRect(x: ox + CGFloat(i) * (tile + gap), y: oy + CGFloat(j) * (tile + gap), width: tile, height: tile)
        NSBezierPath(roundedRect: tr, xRadius: tile * 0.32, yRadius: tile * 0.32).fill()
    }}

    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
