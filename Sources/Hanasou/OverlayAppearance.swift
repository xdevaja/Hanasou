import AppKit

enum OverlayTheme: String, CaseIterable, Codable {
  case midnight = "Midnight"
  case oled = "OLED"
  case glass = "Glass"
  case contrast = "High Contrast"
  case subtitles = "Subtitles"
  case custom = "Custom"
}

struct OverlaySurface: Codable, Equatable {
  var fill = Ink(0.073, 0.104, 0.16)
  var opacity = 0.85
  var translation = Ink(1, 1, 1)
  var reading = Ink(0.52, 0.91, 0.81)
  var original = Ink(0.81, 0.84, 0.90)
  var outline = Ink(0.55, 0.92, 0.89)
  var border = 0.0
  var radius = 18.0
  var padding = 22.0
  var blur = false
  var shadow = true
  var textShadow = false
  static func preset(_ theme: OverlayTheme) -> Self {
    var s = Self()
    switch theme {
    case .midnight, .custom: break
    case .oled:
      s.fill = Ink(0, 0, 0)
      s.reading = Ink(1, 1, 1)
      s.opacity = 1
      s.shadow = false
    case .glass:
      s.opacity = 0.36
      s.blur = true
      s.border = 1
      s.outline = Ink(0.62, 0.71, 0.79)
      s.radius = 22
      s.textShadow = true
    case .contrast:
      s.fill = Ink(0, 0, 0)
      s.opacity = 1
      s.reading = Ink(1, 0.91, 0.14)
      s.original = Ink(1, 1, 1)
      s.outline = s.reading
      s.border = 2
      s.radius = 8
    case .subtitles:
      s.fill = Ink(0, 0, 0)
      s.opacity = 0.08
      s.radius = 8
      s.padding = 12
      s.reading = Ink(1, 1, 1)
      s.translation = Ink(0.83, 0.96, 1)
      s.shadow = false
      s.textShadow = true
    }
    return s
  }
}
extension Options {
  var legacySurface: OverlaySurface {
    var s = OverlaySurface()
    s.opacity = opacity
    s.translation = overlayDesign.translation.ink
    s.reading = overlayDesign.roman.ink
    s.original = overlayDesign.original.ink
    return s
  }
  var theme: OverlayTheme {
    get { selectedTheme ?? .midnight }
    set {
      if newValue == .custom && customSurface == nil { customSurface = surface }
      selectedTheme = newValue
    }
  }
  var surface: OverlaySurface {
    get {
      switch theme {
      case .custom: return customSurface ?? legacySurface
      case .midnight: return legacySurface
      default: return .preset(theme)
      }
    }
    set {
      customSurface = newValue
      selectedTheme = .custom
    }
  }
  var placement: OverlayPlacement {
    get {
      if let savedPlacement { return savedPlacement }
      var place = OverlayPlacement()
      place.anchor = position == "Top" ? .top : position == "Center" ? .center : .bottom
      return place
    }
    set {
      savedPlacement = newValue
      position = newValue.anchor.row == 0 ? "Top" : newValue.anchor.row == 1 ? "Center" : "Bottom"
    }
  }
}

enum OverlayAnchor: String, CaseIterable, Codable {
  case topLeft = "Top left"
  case top = "Top center"
  case topRight = "Top right"
  case left = "Center left"
  case center = "Center"
  case right = "Center right"
  case bottomLeft = "Bottom left"
  case bottom = "Bottom center"
  case bottomRight = "Bottom right"
  var index: Int { Self.allCases.firstIndex(of: self)! }
  var row: Int { index / 3 }
  var column: Int { index % 3 }
  var icon: String {
    [
      "arrow.up.left", "arrow.up", "arrow.up.right", "arrow.left", "circle.fill", "arrow.right",
      "arrow.down.left", "arrow.down", "arrow.down.right",
    ][index]
  }
}

struct OverlayDisplay: Identifiable, Equatable {
  let id: String
  let name: String
  let frame: NSRect
  let visible: NSRect
  static var connected: [Self] {
    NSScreen.screens.enumerated().map { i, s in
      let number =
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        ?? 0
      var id = "display-\(number)"
      if let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() {
        id = CFUUIDCreateString(nil, uuid) as String
      }
      return Self(
        id: id, name: "\(i+1) · \(s.localizedName)", frame: s.frame, visible: s.visibleFrame)
    }
  }
}

struct OverlayPlacement: Codable, Equatable {
  static let follow = "pointer", primary = "primary"
  var display = Self.follow
  var anchor = OverlayAnchor.bottom
  var width = 660.0
  var height = 1200.0
  var margin = 55.0
  var x = 0.0, y = 0.0
  func screen(_ screens: [OverlayDisplay], pointer: NSPoint) -> OverlayDisplay? {
    if display == Self.follow {
      return screens.first { $0.frame.contains(pointer) } ?? screens.first
    }
    return screens.first { $0.id == display } ?? screens.first
  }
  var area: NSRect {
    screen(OverlayDisplay.connected, pointer: NSEvent.mouseLocation)?.visible
      ?? NSRect(x: 0, y: 0, width: 1280, height: 720)
  }
  func bounds(_ area: NSRect) -> NSRect {
    let edge = max(0, min(margin, (area.width - 180) / 2, (area.height - 100) / 2))
    return area.insetBy(dx: edge, dy: edge)
  }
  func limit(_ area: NSRect) -> CGSize {
    let b = bounds(area)
    return CGSize(width: min(width, b.width), height: min(height, b.height))
  }
  func clamped(_ origin: NSPoint, size: NSSize, in area: NSRect) -> NSPoint {
    let b = bounds(area)
    return NSPoint(
      x: max(b.minX, min(origin.x, b.maxX - size.width)),
      y: max(b.minY, min(origin.y, b.maxY - size.height)))
  }
  func origin(size: NSSize, in area: NSRect) -> NSPoint {
    let b = bounds(area)
    let left = b.minX + (b.width - size.width) * CGFloat(anchor.column) / 2
    let top = b.maxY - size.height - (b.height - size.height) * CGFloat(anchor.row) / 2
    return clamped(NSPoint(x: left + x, y: top - y), size: size, in: area)
  }
  mutating func select(_ target: OverlayAnchor) {
    anchor = target
    x = 0
    y = 0
  }
  mutating func move(to frame: NSRect, in area: NSRect) {
    x = 0
    y = 0
    let base = origin(size: frame.size, in: area)
    let point = clamped(frame.origin, size: frame.size, in: area)
    x = point.x - base.x
    y = base.y - point.y
  }
}
