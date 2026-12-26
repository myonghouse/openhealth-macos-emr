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
    for (x, y, r) in [(405.0, 585.0, 118.0), (655, 550, 90)] {
      NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2)).fill()
    }
    for rect in [
      NSRect(x: 212, y: 259, width: 386, height: 180),
      NSRect(x: 620, y: 259, width: 172, height: 161),
    ] {
      NSBezierPath(roundedRect: rect, xRadius: 75, yRadius: 75).fill()
    }
    NSColor(srgbRed: 0.0, green: 0.44, blue: 0.51, alpha: 1).setFill()
    for rect in [
      NSRect(x: 388, y: 288, width: 34, height: 122),
      NSRect(x: 344, y: 332, width: 122, height: 34),
    ] {
      NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    let filename = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
    try image.representation(using: .png, properties: [:])!.write(
      to: folder.appendingPathComponent(filename))
  }
}
