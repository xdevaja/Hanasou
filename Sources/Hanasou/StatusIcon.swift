import AppKit

extension Controller {
  // Draw at the menu bar's backing scale. Template tint follows the bar and its selection.
  static let idleIcon: NSImage = {
    let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
      let center = NSPoint(x: rect.midX, y: rect.midY + 0.5)
      // Map the artwork's top-down coordinates to points around the bubble center.
      func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        NSPoint(x: center.x + (x - 625) / 51, y: center.y - (y - 600) / 51)
      }
      NSColor.black.setStroke()
      let bubble = NSBezierPath()
      bubble.appendArc(withCenter: center, radius: 8.25, startAngle: 242, endAngle: 581)
      bubble.line(to: point(270, 1020))
      bubble.close()
      bubble.lineWidth = 1.4
      bubble.lineJoinStyle = .round
      bubble.stroke()

      let letter = NSBezierPath()
      letter.lineCapStyle = .round
      letter.lineWidth = 1.43
      letter.move(to: point(470, 453))
      letter.curve(to: point(782, 429), controlPoint1: point(558, 458), controlPoint2: point(705, 444))
      letter.move(to: point(617, 381))
      letter.curve(to: point(603, 757), controlPoint1: point(568, 516), controlPoint2: point(549, 671))
      letter.move(to: point(737, 524))
      letter.curve(to: point(462, 773), controlPoint1: point(696, 643), controlPoint2: point(549, 790))
      letter.curve(to: point(542, 588), controlPoint1: point(385, 764), controlPoint2: point(424, 657))
      letter.curve(to: point(834, 650), controlPoint1: point(650, 527), controlPoint2: point(800, 549))
      letter.curve(to: point(679, 802), controlPoint1: point(861, 732), controlPoint2: point(780, 794))
      letter.stroke()
      return true
    }
    image.isTemplate = true
    return image
  }()
}
