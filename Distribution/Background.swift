// Render the installer artwork at 1x and 2x. Finder draws the movable items.
import AppKit

let _ = NSApplication.shared
let width: CGFloat = 600
let height: CGFloat = 420
func color(_ hex: Int) -> NSColor {
  NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
    blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func drawBackground() {
  NSGradient(starting: color(0xe6e5ff), ending: color(0xfafaff))!.draw(
    in: NSRect(x: 0, y: 0, width: width, height: height), angle: 90)

  let bands = [(0xc9caff, 0xb0baff), (0xa2a2ff, 0x9092fc), (0x7976f6, 0x6760ea), (0x514bdc, 0x372bc7)]
  for (index, band) in bands.enumerated() {
    let i = CGFloat(index)
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 0, y: 96 - i * 21))
    path.curve(to: NSPoint(x: width, y: 92 - i * 22),
      controlPoint1: NSPoint(x: 154 + i * 22, y: 8 - i * 17),
      controlPoint2: NSPoint(x: 402 + i * 27, y: 119 - i * 30))
    path.line(to: NSPoint(x: width, y: 0))
    path.line(to: .zero)
    path.close()
    NSGradient(starting: color(band.0), ending: color(band.1))!.draw(in: path, angle: 5)
  }
  for i in 0..<28 {
    let d = CGFloat(i) * 1.9
    let line = NSBezierPath()
    line.move(to: NSPoint(x: 0, y: 92 - d))
    line.curve(to: NSPoint(x: width, y: 81 - d),
      controlPoint1: NSPoint(x: 180, y: 48 - d * 1.4),
      controlPoint2: NSPoint(x: 420, y: 73 + d * 0.3))
    NSColor.white.withAlphaComponent(0.33).setStroke()
    line.lineWidth = 0.6
    line.stroke()
  }

  let font = NSFont.systemFont(ofSize: 32, weight: .bold)
  let rounded = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 32) }
  let title = NSAttributedString(string: "Hanasou!", attributes: [
    .font: rounded ?? font, .foregroundColor: color(0x332788),
  ])
  title.draw(at: NSPoint(x: round((width - title.size().width) / 2), y: height - 63))

  let arrow = NSBezierPath()
  let y = height - 136
  arrow.move(to: NSPoint(x: 264, y: y))
  arrow.line(to: NSPoint(x: 336, y: y))
  arrow.move(to: NSPoint(x: 325, y: y + 10))
  arrow.line(to: NSPoint(x: 336, y: y))
  arrow.line(to: NSPoint(x: 325, y: y - 10))
  arrow.lineJoinStyle = .round
  arrow.lineCapStyle = .round
  arrow.lineWidth = 3
  color(0x6158e6).setStroke()
  arrow.stroke()
}

let output = URL(fileURLWithPath: CommandLine.arguments[1])
for scale in [1, 2] {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width) * scale,
    pixelsHigh: Int(height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  rep.size = NSSize(width: width, height: height)
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  drawBackground()
  NSGraphicsContext.restoreGraphicsState()
  try rep.tiffRepresentation!.write(to: output.appendingPathComponent("background-\(scale).tiff"))
}
