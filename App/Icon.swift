import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1])
for base in [16, 32, 128, 256, 512] {
    for scale in [1,2] {
        let side = base * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let t = AffineTransform(scale: CGFloat(side) / 1024)
        (t as NSAffineTransform).concat()
        let body = NSBezierPath(roundedRect: NSRect(x: 68, y: 68, width: 888, height: 888),
                                xRadius: 202, yRadius: 202)
        NSGradient(starting: NSColor(srgbRed: 0.026, green: 0.21, blue: 0.205, alpha: 1),
                   ending: NSColor(srgbRed: 0.025, green: 0.42, blue: 0.34, alpha: 1))!.draw(in: body, angle: 70)
        let ring = NSBezierPath()
        ring.appendArc(withCenter: NSPoint(x: 510,y: 523), radius: 253, startAngle: 40, endAngle: 320)
        ring.lineWidth = 105
        ring.lineCapStyle = .round
        NSColor(srgbRed: 0.94, green: 1, blue: 0.91, alpha: 1).setStroke()
        ring.stroke()
        let check = NSBezierPath()
        check.move(to: NSPoint(x: 453, y: 510))
        check.line(to: NSPoint(x: 543, y: 419))
        check.line(to: NSPoint(x: 817, y: 692))
        check.lineWidth = 81
        check.lineCapStyle = .round
        check.lineJoinStyle = .round
        NSColor(srgbRed: 0.75, green: 0.99, blue: 0.47, alpha: 1).setStroke()
        check.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(base)x\(base)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(name))
    }
}
