import AppKit

// Draw directly at each required icon resolution.
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = NSSize(width: px, height: px)
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let g = context.cgContext
        g.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
        let tile = NSBezierPath(roundedRect: NSRect(x: 98, y: 98, width: 828, height: 828), xRadius: 196, yRadius: 196)
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -16); shadow.shadowBlurRadius = 30
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        g.saveGState()
        shadow.set()
        NSColor.black.setFill(); tile.fill()
        g.restoreGState()
        NSGradient(starting: NSColor(srgbRed: 0.33, green: 0.29, blue: 0.65, alpha: 1),
                   ending: NSColor(srgbRed: 0.09, green: 0.08, blue: 0.20, alpha: 1))!.draw(in: tile, angle: -65)
        NSColor.white.withAlphaComponent(0.32).setStroke()
        tile.lineWidth = 5; tile.stroke()
        let ring = NSBezierPath(ovalIn: NSRect(x: 229, y: 229, width: 566, height: 566))
        ring.lineWidth = 77
        NSColor.white.setStroke(); ring.stroke()
        let dot = NSBezierPath(ovalIn: NSRect(x: 333, y: 333, width: 358, height: 358))
        NSGradient(starting: NSColor(srgbRed: 1, green: 0.55, blue: 0.43, alpha: 1),
                   ending: NSColor(srgbRed: 1, green: 0.19, blue: 0.34, alpha: 1))!.draw(in: dot, angle: -65)
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
