import AppKit
import SwiftUI

enum OverlayMessage {
  case phrase(Phrase)
  case live(Phrase?, OverlayInfo)
  case status(String, String, String, String)
}
struct OverlayCanvas {
  enum Kind { case translation, roman, source, label }
  struct Line {
    let kind: Kind
    let content: NSAttributedString
    var rect: NSRect
    var truncate = false
  }
  var size: NSSize
  var lines: [Line]
  var activity: OverlayInfo?
  let behavior: OverlayBehavior
  let background: NSColor
  let surface: OverlaySurface
  init(_ message: OverlayMessage, options: Options, limit: CGSize, autoFit: Bool = false, timing: VoiceTiming? = nil) {
    behavior = options.behavior
    let d = options.overlayDesign
    let skin = options.surface
    surface = skin
    let available = options.placement.limit(NSRect(origin: .zero, size: limit))
    let width = max(1, available.width)
    let maxHeight = available.height
    let inset = min(skin.padding + skin.border, width * 0.24)
    let textWidth = width - 2 * inset
    var entries = [(Kind, String, CaptionType, Double)]()
    let caption = CaptionType(
      family: "System", size: 13, weight: "Medium", ink: Ink(0.8, 0.87, 0.92))
    var main = d.translation
    var roman = d.roman
    var original = d.original
    main.ink = skin.translation
    roman.ink = skin.reading
    original.ink = skin.original
    var stage = VoiceStage.idle
    var result: Phrase?
    switch message {
    case .live(let phrase, let info):
      stage = info.stage
      if info.visible(options.behavior) { activity = info }
      if let reason = info.fallback, phrase != nil {
        entries.append((.label, phrase?.fallbackLabel ?? ("Ollama · " + ui(reason.rawValue)), caption, 0))
      }
      if !info.preview.empty {
        original.size = 19
        let draft = String(info.preview.provisional.suffix(180))
        let confirmed = String(info.preview.confirmed.suffix(180 - draft.count))
        if !confirmed.isEmpty { entries.append((.source, confirmed, original, 0)) }
        original.ink = Ink(0.68, 0.72, 0.78)
        if !draft.isEmpty { entries.append((.source, draft, original, confirmed.isEmpty ? 0 : 4)) }
      } else {
        result = phrase
      }
    case .phrase(let phrase): result = phrase
    case .status(let title, let sub, let tag, let hint):
      let headline = CaptionType(family: "System", size: 26, weight: "Semibold", ink: Ink(1, 1, 1))
      let detail = CaptionType(
        family: "System", size: 18, weight: "Regular", ink: Ink(0.52, 0.91, 0.81))
      entries = [
        (.label, tag, caption, 0), (.translation, title, headline, 8), (.label, sub, detail, 6),
        (.label, hint, caption, 8),
      ]
    }
    if let phrase = result {
      if d.labels {
        entries.append((.label, ui(phrase.language).uppercased() + ui("    /    SPEAK ALOUD"), caption, 0))
      }
      if phrase.language == "Japanese" && d.layout == .roman {
        main.ink = skin.reading
        roman.ink = skin.translation
      } else if phrase.language != "Japanese" && d.layout == .roman {
        main.size = max(main.size, roman.size)
      }
      if d.layout == .balanced && phrase.language == "Japanese" {
        main.size = (main.size + roman.size) / 2
        roman.size = main.size
      }
      let start = VoiceTiming.now
      let units = ReadingChunks.units(phrase, design: d)
      timing?.seconds["reading"] = VoiceTiming.now - start
      for (i, unit) in units.enumerated() {
        let gap = i == 0 ? (!entries.isEmpty ? 12.0 : 0) : d.spacing + 12
        if unit.roman.isEmpty || (d.layout == .minimal && !d.minimalRoman) {
          entries.append((.translation, unit.text, main, gap))
        } else if d.layout == .minimal {
          entries.append((.roman, unit.roman, roman, gap))
        } else if d.layout == .roman {
          entries += [(.roman, unit.roman, roman, gap), (.translation, unit.text, main, d.spacing)]
        } else {
          entries += [(.translation, unit.text, main, gap), (.roman, unit.roman, roman, d.spacing)]
        }
      }
      if d.source && !phrase.source.isEmpty {
        entries.append((.source, phrase.source, original, 14))
      }
      if d.labels {
        entries.append(
          (
            .label, options.voiceHint + ui("   ·   click あ to select text"), caption,
            14
          ))
      }
    }
    var factor = 1.0
    var rows = [Line]()
    var height = 0.0
    let drawing: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
    repeat {
      rows.removeAll(keepingCapacity: true)
      height = activity == nil ? inset * factor : inset + (entries.isEmpty ? 24 : 34)
      for (kind, text, type, space) in entries where !text.isEmpty {
        let style = NSMutableParagraphStyle()
        style.alignment = d.alignment == "Left" ? .left : d.alignment == "Right" ? .right : .center
        style.lineBreakMode = .byWordWrapping
        style.lineSpacing = d.spacing * 0.6 * factor
        let content = NSMutableAttributedString(
          string: text,
          attributes: [
            .font: type.font(factor), .foregroundColor: type.ink.color, .kern: d.tracking * factor,
            .paragraphStyle: style,
          ])
        if skin.textShadow {
          let shadow = NSShadow()
          shadow.shadowColor = NSColor.black.withAlphaComponent(0.95)
          shadow.shadowBlurRadius = 3
          shadow.shadowOffset = NSSize(width: 0, height: -1)
          content.addAttribute(
            .shadow, value: shadow, range: NSRange(location: 0, length: content.length))
        }
        let measured = content.boundingRect(
          with: NSSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude), options: drawing)
        height += space * factor
        let rect = NSRect(
          x: inset, y: ceil(height), width: textWidth, height: ceil(measured.height) + 3)
        rows.append(Line(kind: kind, content: content, rect: rect))
        height = rect.maxY
      }
      height += inset * factor
      if height <= maxHeight || factor <= 0.48 { break }
      factor = max(0.48, factor * 0.91)
    } while true
    var fittedWidth = width
    if autoFit, result != nil, activity == nil {
      // Only narrow when every visible line fits without introducing another wrap.
      let longest = rows.map { $0.content.size().width }.max() ?? 0
      fittedWidth = min(width, max(220, ceil(longest + 2 * inset) + 2))
      for i in rows.indices { rows[i].rect.size.width = fittedWidth - 2 * inset }
    }
    // Fit the reading first. A passive caption must never scale it down or widen the panel.
    if autoFit, options.showResultTranscript, !d.source, let phrase = result, phrase.typed != true,
      case .idle = stage,
      let caption = Self.transcript(
        phrase.translationInput ?? phrase.source, options: options,
        width: fittedWidth - 2 * inset, available: maxHeight - height - 10)
    {
      let y = ceil(height - inset * factor) + 10
      rows.append(Line(kind: .source, content: caption.text,
                       rect: NSRect(x: inset, y: y, width: fittedWidth - 2 * inset, height: caption.height), truncate: true))
      height = y + caption.height + inset * factor
    }
    size = CGSize(width: fittedWidth, height: ceil(height))
    lines = rows
    background = skin.fill.color.withAlphaComponent(skin.opacity)
  }
  private static func transcript(
    _ text: String, options: Options, width: CGFloat, available: CGFloat
  ) -> (text: NSAttributedString, height: CGFloat)? {
    guard !text.isEmpty, width > 0, available > 0 else { return nil }
    let skin = options.surface
    let ink = options.overlayDesign.original.ink
    var attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 12), .foregroundColor: ink.color,
    ]
    if skin.textShadow {
      let shadow = NSShadow()
      shadow.shadowColor = NSColor.black
      shadow.shadowBlurRadius = 3
      shadow.shadowOffset = NSSize(width: 0, height: -1)
      attributes[.shadow] = shadow
    }
    let content = NSAttributedString(string: text, attributes: attributes)
    let lineHeight = ceil(NSAttributedString(string: "Ag", attributes: attributes).size().height)
    let count = min(3, floor((available - 3) / lineHeight))
    guard count >= 1 else { return nil }
    let measured = content.boundingRect(
      with: NSSize(width: width, height: count * lineHeight),
      options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
    return (content, min(count * lineHeight, ceil(measured.height)) + 3)
  }

  func fitted(_ limit: NSSize) -> NSSize {
    let scale = min(1, limit.width / size.width, limit.height / size.height)
    return NSSize(width: floor(size.width * scale), height: floor(size.height * scale))
  }
}

final class ReadingView: NSView {
  var timing: VoiceTiming?
  var levels = [Double]()
  var liveLevel: Double?
  var liveSeconds: Double?
  var onDrag: ((NSPoint, Bool) -> Void)?
  private var grab = NSPoint.zero
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { onDrag != nil }
  override func mouseDown(with event: NSEvent) { grab = event.locationInWindow }
  private func move(_ event: NSEvent, finished: Bool) {
    guard let window, let onDrag else { return }
    let point = window.convertPoint(toScreen: event.locationInWindow)
    onDrag(NSPoint(x: point.x - grab.x, y: point.y - grab.y), finished)
  }
  override func mouseDragged(with event: NSEvent) { move(event, finished: false) }
  override func mouseUp(with event: NSEvent) { move(event, finished: true) }
  override func resetCursorRects() { if onDrag != nil { addCursorRect(bounds, cursor: .openHand) } }
  override var isFlipped: Bool { true }
  var canvas: OverlayCanvas? {
    didSet {
      needsDisplay = true
      liveLevel = nil
      liveSeconds = nil
      let title = canvas?.activity?.stage.label ?? ""
      setAccessibilityLabel(
        ([title] + (canvas?.lines.map { $0.content.string } ?? [])).joined(separator: "\n"))
    }
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let canvas, let ctx = NSGraphicsContext.current?.cgContext else { return }
    ctx.saveGState()
    defer { ctx.restoreGState() }
    let scale = min(bounds.width / canvas.size.width, bounds.height / canvas.size.height)
    ctx.translateBy(
      x: (bounds.width - canvas.size.width * scale) / 2,
      y: (bounds.height - canvas.size.height * scale) / 2)
    ctx.scaleBy(x: scale, y: scale)
    canvas.background.setFill()
    let rect = NSRect(origin: .zero, size: canvas.size)
    let radius = min(canvas.surface.radius, rect.height / 2, rect.width / 2)
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    let border = onDrag == nil ? canvas.surface.border : 3
    if border > 0 {
      (onDrag == nil ? canvas.surface.outline.color : NSColor.systemTeal).setStroke()
      let r = max(0, radius - border / 2)
      let path = NSBezierPath(
        roundedRect: rect.insetBy(dx: border / 2, dy: border / 2), xRadius: r, yRadius: r)
      path.lineWidth = border
      path.stroke()
    }
    if var info = canvas.activity {
      info.elapsed = liveSeconds ?? info.elapsed
      info.level = liveLevel ?? info.level
      info.draw(in: rect, skin: canvas.surface, behavior: canvas.behavior, levels: levels)
    }
    let start = VoiceTiming.now
    for line in canvas.lines {
      var drawing: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
      if line.truncate { drawing.insert(.truncatesLastVisibleLine) }
      line.content.draw(with: line.rect, options: drawing)
    }
    if let timing, let window, window.isVisible, !timing.complete {
      timing.seconds["draw"] = VoiceTiming.now - start
      timing.presented(alpha: window.alphaValue, didDraw: true)
    }
  }
}
struct MiniOverlay: NSViewRepresentable {
  let canvas: OverlayCanvas
  func makeNSView(context: Context) -> ReadingView { ReadingView() }
  func updateNSView(_ view: ReadingView, context: Context) { view.canvas = canvas }
}

final class Panel: NSPanel {
  private let passiveRoot = NSView()
  weak var anchorButton: NSStatusBarButton?
  var onInteractionChange: ((Bool) -> Void)?
  private(set) var interactive = false {
    didSet { onInteractionChange?(interactive) }
  }
  override var canBecomeKey: Bool { interactive }

  func beginEditing(_ view: NSView) {
    guard !interactive else { return }
    orderOut(nil)
    interactive = true
    ignoresMouseEvents = false
    appearance = nil
    alphaValue = 1
    hasShadow = true
    contentView = view
  }

  func endEditing() {
    guard interactive else { return }
    orderOut(nil)
    interactive = false
    ignoresMouseEvents = true
    appearance = NSAppearance(named: .darkAqua)
    contentView = passiveRoot
  }

  func menuFrame(_ size: NSSize) -> NSRect {
    let rect = anchorButton.flatMap { button in
      button.window?.convertToScreen(button.convert(button.bounds, to: nil))
    }
    return Self.menuFrame(size, visible: menuArea, button: rect)
  }

  nonisolated static func menuFrame(_ size: NSSize, visible: NSRect, button: NSRect?) -> NSRect {
    let area = visible.insetBy(dx: 10, dy: 8)
    let x = button.flatMap {
      abs($0.midY - area.maxY) < 56 && $0.midX >= visible.minX && $0.midX <= visible.maxX
        ? $0.midX : nil
    } ?? area.maxX
    return NSRect(
      x: max(area.minX, min(area.maxX - size.width, x - size.width / 2)),
      y: area.maxY - size.height, width: size.width, height: size.height
    ).integral
  }

  private var menuArea: NSRect {
    (anchorButton?.window?.screen ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
  }
  override var canBecomeMain: Bool { false }
  let reader = ReadingView()
  let blur = NSVisualEffectView()
  private var fadeTimer: Timer?
  func fade(to target: Double, enabled: Bool) {
    fadeTimer?.invalidate()
    fadeTimer = nil
    let initial = alphaValue
    guard enabled, isVisible, initial != target,
      !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    else {
      alphaValue = target
      if target == 1 { reader.timing?.presented(alpha: target) }
      if target == 0 { orderOut(nil) }
      return
    }
    let start = ProcessInfo.processInfo.systemUptime
    let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
      guard let self else {
        timer.invalidate()
        return
      }
      let t = min(1, (ProcessInfo.processInfo.systemUptime - start) / 0.16)
      self.alphaValue = initial + (target - initial) * t
      if target == 1 { self.reader.timing?.presented(alpha: t >= 1 ? 1 : self.alphaValue) }
      if t >= 1 {
        timer.invalidate()
        if target == 0 { self.orderOut(nil) }
      }
    }
    fadeTimer = timer
    RunLoop.main.add(timer, forMode: .common)
  }
  private var displayed: (OverlayMessage, Options)?
  var cancelPositioning: (() -> Void)?
  func setup() {
    title = "Hanasou!"
    level = .statusBar
    hidesOnDeactivate = false
    ignoresMouseEvents = true
    isOpaque = false
    backgroundColor = .clear
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    isReleasedWhenClosed = false
    titlebarAppearsTransparent = true
    titleVisibility = .hidden
    appearance = NSAppearance(named: .darkAqua)
    let root = passiveRoot
    root.frame = NSRect(origin: .zero, size: frame.size)
    root.wantsLayer = true
    root.layer?.masksToBounds = true
    contentView = root
    blur.blendingMode = .behindWindow
    blur.material = .hudWindow
    blur.state = .active
    for view in [blur, reader] as [NSView] {
      view.frame = root.bounds
      view.autoresizingMask = [.width, .height]
      root.addSubview(view)
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(screenChanged),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
  }
  @objc private func screenChanged() {
    if reader.onDrag != nil {
      cancelPositioning?()
      return
    }
    if isVisible, let (message, options) = displayed { present(message, options) }
  }
  override func orderOut(_ sender: Any?) {
    fadeTimer?.invalidate()
    stopMoving()
    reader.timing = nil
    displayed = nil
    super.orderOut(sender)
  }
  func present(_ message: OverlayMessage, _ options: Options, timing: VoiceTiming? = nil) {
    guard !interactive else { return }
    displayed = (message, options)
    let menu = options.menuBarVoice == true
    let options = options.popupStyle(compact: menu)
    let place = options.placement
    let area = menu ? menuArea : place.area
    reader.timing = nil
    let start = VoiceTiming.now
    let canvas = OverlayCanvas(
      message, options: options, limit: area.size, autoFit: true,
      timing: timing)
    if let timing {
      timing.seconds["layout"] = VoiceTiming.now - start - (timing.seconds["reading"] ?? 0)
    }
    let size = canvas.fitted(place.limit(area))
    let frame =
      menu ? menuFrame(size) : NSRect(origin: place.origin(size: size, in: area), size: size)
    setFrame(frame, display: false)
    contentView?.layer?.cornerRadius = min(
      canvas.surface.radius * size.width / canvas.size.width, size.height / 2)
    blur.isHidden = !canvas.surface.blur
    hasShadow = canvas.surface.shadow
    reader.timing = timing
    reader.canvas = canvas
    if !isVisible { alphaValue = 0 }
    orderFrontRegardless()
    fade(to: 1, enabled: options.behavior.fade)

    invalidateShadow()
  }
  func beginMoving(_ options: Options, done: @escaping (OverlayPlacement) -> Void) {
    let area = options.placement.area
    ignoresMouseEvents = false
    reader.onDrag = { [weak self] point, finished in
      guard let self else { return }
      var place = options.placement
      setFrameOrigin(place.clamped(point, size: frame.size, in: area))
      if finished {
        place.move(to: frame, in: area)
        stopMoving()
        done(place)
      }
    }
    invalidateCursorRects(for: reader)
    reader.needsDisplay = true
  }
  func stopMoving() {
    ignoresMouseEvents = true
    reader.onDrag = nil
    invalidateCursorRects(for: reader)
    reader.needsDisplay = true
  }
}
