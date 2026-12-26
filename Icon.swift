import AppKit

// Draw at each native resolution so even small Finder icons have crisp rays.
func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
        let ctx = NSGraphicsContext.current!.cgContext
        let unit = CGFloat(n) / 1024
        ctx.scaleBy(x: unit, y: unit)
        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                                xRadius: 185, yRadius: 185)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14 * unit), blur: 24 * unit,
                      color: NSColor.black.withAlphaComponent(0.35).cgColor)
        color(0x171437).setFill()
        tile.fill()
        ctx.restoreGState()
        NSGradient(colors: [color(0x5755BE), color(0x302567), color(0x12132F)])!.draw(in: tile, angle: -70)
        NSColor.white.withAlphaComponent(0.22).setStroke()
        tile.lineWidth = 5
        tile.stroke()
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 55 * unit, color: color(0xFF8421).withAlphaComponent(0.75).cgColor)
        let sun = NSBezierPath(ovalIn: NSRect(x: 338, y: 338, width: 348, height: 348))
        color(0xFF8217).setFill()
        sun.fill()
        ctx.restoreGState()
        NSGradient(colors: [color(0xFF8217), color(0xFFCD39), color(0xFFF9B2)])!.draw(in: sun, angle: 75)
        ctx.translateBy(x: 512, y: 512)
        for i in 0..<8 {
            let ray = NSBezierPath(roundedRect: NSRect(x: -32, y: 232, width: 64, height: 98),
                                   xRadius: 32, yRadius: 32)
            color([0xFFF5BB,0xFFE593,0xFFCA55,0xFFAC38,0xFF9226,0xFFAC38,0xFFCA55,0xFFE593][i]).setFill()
            ray.fill()
            ctx.rotate(by: .pi / 4)
        }
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let file = folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: file)
    }
}
