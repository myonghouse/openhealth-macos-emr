import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for points in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let n = points * scale
    let image = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: image)!
    NSGraphicsContext.current = ctx
    let factor = CGFloat(n) / 1024
    ctx.cgContext.scaleBy(x: factor, y: factor)
    let tile = NSBezierPath(
      roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840), xRadius: 190, yRadius: 190)
    let gradient = NSGradient(
      starting: NSColor(srgbRed: 0.14, green: 0.82, blue: 0.74, alpha: 1),
      ending: NSColor(srgbRed: 0.05, green: 0.25, blue: 0.48, alpha: 1))!
    gradient.draw(in: tile, angle: -55)
    NSColor.white.setFill()
    NSBezierPath(
      roundedRect: NSRect(x: 252, y: 203, width: 520, height: 602), xRadius: 80, yRadius: 80
    ).fill()
    let accent = NSColor(srgbRed: 0.01, green: 0.46, blue: 0.52, alpha: 1)
    accent.setFill()
    for rect in [
      NSRect(x: 342, y: 650, width: 204, height: 45),
      NSRect(x: 342, y: 313, width: 335, height: 42),
    ] {
      NSBezierPath(roundedRect: rect, xRadius: 21, yRadius: 21).fill()
    }
    accent.setStroke()
    let wave = NSBezierPath()
    wave.move(to: NSPoint(x: 308, y: 492))
    for (x, y) in [(411.0, 492.0), (457, 572), (524, 409), (575, 505), (706, 505)] {
      wave.line(to: NSPoint(x: x, y: y))
    }
    wave.lineCapStyle = .round
    wave.lineJoinStyle = .round
    wave.lineWidth = 43
    wave.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let filename = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
    try image.representation(using: .png, properties: [:])!.write(
      to: folder.appendingPathComponent(filename))
  }
}
