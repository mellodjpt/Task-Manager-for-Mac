import AppKit
// Draws the icon (window with a graph) and writes the .iconset
let out = CommandLine.arguments[1]
for s in [16, 32, 128, 256, 512] { for k in [1, 2] {
    let px = CGFloat(s * k)
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(px), pixelsHigh: Int(px), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let t = NSAffineTransform(); t.scale(by: px / 100); t.concat()
    let body = NSBezierPath(roundedRect: NSRect(x: 9, y: 9, width: 82, height: 82), xRadius: 18, yRadius: 18)
    NSGradient(colors: [NSColor(srgbRed: 0.05, green: 0.36, blue: 0.62, alpha: 1), NSColor(srgbRed: 0.16, green: 0.62, blue: 0.86, alpha: 1)])!.draw(in: body, angle: 90)
    NSColor(white: 1, alpha: 0.18).setStroke()
    for i in 1..<4 { let p = NSBezierPath(); p.move(to: .init(x: 18, y: 18 + 16 * i)); p.line(to: .init(x: 82, y: 18 + 16 * i)); p.lineWidth = 1.5; p.stroke() }
    let pts: [(CGFloat, CGFloat)] = [(18, 36), (30, 40), (38, 30), (48, 70), (58, 44), (66, 52), (82, 48)]
    let l = NSBezierPath(); l.move(to: .init(x: pts[0].0, y: pts[0].1)); pts.dropFirst().forEach { l.line(to: .init(x: $0.0, y: $0.1)) }
    let f = l.copy() as! NSBezierPath; f.line(to: .init(x: 82, y: 20)); f.line(to: .init(x: 18, y: 20)); f.close()
    NSColor(white: 1, alpha: 0.25).setFill(); f.fill()
    NSColor.white.setStroke(); l.lineWidth = 5; l.lineJoinStyle = .round; l.lineCapStyle = .round; l.stroke()
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s)\(k == 2 ? "@2x" : "").png"))
} }
