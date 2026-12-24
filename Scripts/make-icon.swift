// Dessine l'icône d'Amana. Usage : swift Scripts/make-icon.swift <dossier.iconset>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func draw(_ size: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    // Grille Apple : un carré de 824 points au centre d'une image de 1024.
    let base = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: color(0x33383F), ending: color(0x14171B))!.draw(in: base, angle: -90)
    base.addClip()

    // Trois cartes empilées : les accès. La carte de devant porte une serrure.
    func card(_ rect: NSRect, _ fill: NSColor) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = color(0, 0.35); shadow.shadowBlurRadius = 24 * CGFloat(size) / 1024; shadow.shadowOffset = NSSize(width: 0, height: 6 * CGFloat(size) / 1024)
        shadow.set()
        fill.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 72, yRadius: 72).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
    card(NSRect(x: 322, y: 430, width: 380, height: 360), color(0x12513D))
    card(NSRect(x: 282, y: 350, width: 460, height: 370), color(0x1D8564))
    card(NSRect(x: 236, y: 226, width: 552, height: 420), color(0x2FBF8F))

    color(0x00251A).setFill()
    NSBezierPath(ovalIn: NSRect(x: 442, y: 420, width: 140, height: 140)).fill()
    let stem = NSBezierPath()
    stem.move(to: NSPoint(x: 484, y: 460)); stem.line(to: NSPoint(x: 540, y: 460))
    stem.line(to: NSPoint(x: 572, y: 312)); stem.line(to: NSPoint(x: 452, y: 312)); stem.close()
    stem.lineJoinStyle = .round; stem.lineWidth = 16; color(0x00251A).setStroke()
    stem.fill(); stem.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: output.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: output.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
