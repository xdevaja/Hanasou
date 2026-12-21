import AppKit

func checkOverlaySettings(_ p: Preferences) {
  checkPlacement(p)
  checkResultTranscript()
  for (text, expected) in [
    ("もう一回言ってくれる？", "mou ikkai itte kureru?"),
    ("もう一度言ってもらえますか？", "mou ichido itte moraemasu ka?"),
    ("今何時？", "ima nanji?"), ("月曜日", "getsuyoubi"),
    ("夜７時半", "yoru shichiji han"), ("4時、9時", "yoji, kuji"),
    ("10分遅れる", "juppun okureru"), ("6回", "rokkai"),
  ] {
    precondition(reading(text) == expected, "Unexpected reading for " + text + " " + reading(text))
  }
  var o = Options()
  o.size = 30
  o.romaji = false
  precondition(o.overlayDesign.layout == .minimal && !o.overlayDesign.minimalRoman)
  o.romaji = true
  precondition(o.overlayDesign.translation.size == 30 && o.overlayDesign.roman.size == 32)
  o.overlayDesign.roman.size = 38
  o.overlayDesign.roman.ink = Ink(0.1, 0.8, 0.3)
  precondition(o.overlayDesign.translation.size == 30)
  precondition(RomanFormat.macrons.format("kyou wa dou?") == "Kyō wa dō?")
  precondition(RomanFormat.sentence.format("mou? hai.") == "Mou? Hai.")
  precondition(RomanFormat.upper.format("hai!") == "HAI!")
  precondition(RomanFormat.standard.format("hai") == "hai")
  let long = "まだ日本語を勉強しているので、間違っていたら教えてください。"
  let chunks = ReadingChunks.split(long)
  precondition(chunks.joined() == long && chunks.count == 3)
  let phrase = Phrase(source: "source", output: long, language: "Japanese")
  let units = ReadingChunks.units(phrase, design: o.overlayDesign)
  precondition(units.map(\.text).joined() == long && units[0].roman.hasPrefix("Mada"))
  precondition(units[1].roman.contains("itara") && units[2].roman.hasPrefix("oshiete"))
  for format in [ReadingLayout.japanese, .roman, .minimal] {
    var settings = Options()
    settings.japaneseFormat = format
    var restored = try! JSONDecoder().decode(Options.self, from: JSONEncoder().encode(settings))
    restored.normalize()
    precondition(restored.japaneseFormat == format && restored.romaji == (format != .minimal))
    for language in languages {
      let sample = OverlaySample.example(in: language)
      precondition(sample.language == language && !sample.output.isEmpty)
      let seconds = restored.displayTime(for: sample)
      precondition((4...60).contains(seconds))
      for compact in [true, false] {
        let style = restored.popupStyle(compact: compact)
        let canvas = OverlayCanvas(
          .phrase(sample), options: style, limit: CGSize(width: 1100, height: 760), autoFit: true)
        let rows = canvas.lines.filter { $0.kind == .translation }
        precondition(rows.map { $0.content.string }.joined() == sample.output)
        let japanese = language == "Japanese"
        precondition((rows.count > 1) == japanese)
        precondition(canvas.lines.contains { $0.kind == .roman } == (japanese && restored.romaji))
        precondition((canvas.lines.first?.kind == .roman) == (japanese && format == .roman))
      }
    }
  }
  print("Passed multilingual previews, timing and Japanese format restoration in both positions")
  var adaptive = Options()
  let short = Phrase(source: "Thanks", output: "ありがとう！", language: "Japanese")
  let times = ReadingSpeed.allCases.map { speed in
    adaptive.readingSpeed = speed
    let seconds = adaptive.displayTime(for: short)
    precondition(adaptive.displayTime(for: phrase) > seconds)
    adaptive.romaji.toggle()
    precondition(adaptive.displayTime(for: short) == seconds)
    return seconds
  }
  precondition(times == [5, 4, 3])
  let huge = Phrase(source: "", output: String(repeating: "Hello ", count: 300), language: "English")
  precondition(adaptive.displayTime(for: huge) == 60)
  for compact in [true, false] {
    let style = Options().popupStyle(compact: compact)
    let screen = CGSize(width: 1200, height: 900)
    func width(_ message: OverlayMessage, fit: Bool = true) -> CGFloat {
      OverlayCanvas(message, options: style, limit: screen, autoFit: fit).size.width
    }
    let maximum = style.placement.width
    precondition(width(.phrase(short)) >= 220 && width(.phrase(short)) < maximum)
    precondition(width(.phrase(short), fit: false) == maximum)
    precondition(width(.live(short, OverlayInfo(stage: .translating))) == maximum)
    precondition(width(.phrase(huge)) == maximum)
  }
  print("Passed adaptive timing, speed limits, stable progress and adaptive popup widths")
  let original = p.o
  p.o = o
  precondition(Preferences(defaults: p.defaults).o.overlayDesign.chunks == o.overlayDesign.chunks)
  p.o = original
  print(
    "Passed overlay persistence, independent sizes, layouts, romaji formatting and chunk boundaries"
  )
}

extension Controller {
  func checkOverlayPanel() {
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let count = NSPasteboard.general.changeCount
    var o = Options()
    o.menuBarVoice = false
    let limit = CGSize(width: 640, height: 480)
    var total = 0
    for layout in ReadingLayout.allCases {
      for roman in [true, false] {
        o.overlayDesign.layout = layout
        o.overlayDesign.minimalRoman = roman
        o.overlayDesign.source = true
        for sample in OverlaySample.allCases {
          let message = sample.message(o)
          let canvas = OverlayCanvas(message, options: o, limit: limit)
          let size = canvas.fitted(limit)
          precondition(
            size.height <= limit.height && size.width <= limit.width && !canvas.lines.isEmpty)
          for row in canvas.lines {
            precondition(row.rect.maxY <= canvas.size.height && row.rect.maxX <= canvas.size.width)
          }
          if case .phrase(let q) = message {
            precondition(canvas.lines.last?.content.string == q.source)
            let first = canvas.lines[0]
            let isRoman = layout == .roman || (layout == .minimal && roman)
            precondition(first.kind == (isRoman ? .roman : .translation))
            if layout == .minimal {
              precondition(canvas.lines.count >= 2)
            } else {
              precondition(canvas.lines.count >= 3)
            }
          }
          total += 1
        }
      }
    }
    o.overlayDesign.layout = .minimal
    o.overlayDesign.minimalRoman = true
    let other = Phrase(source: "Halo", output: "Hello", language: "English")
    precondition(
      OverlayCanvas(.phrase(other), options: o, limit: limit).lines.first?.content.string == "Hello"
    )
    o.overlayDesign.layout = .roman
    o.overlayDesign.roman.size = 48
    o.overlayDesign.translation.size = 48
    let huge = Phrase(
      source: String(repeating: "Halo. ", count: 15),
      output: String(repeating: "こんにちは、元気ですか？", count: 15), language: "Japanese")
    panel.present(.phrase(huge), o)
    precondition(o.placement.area.insetBy(dx: -1, dy: -1).contains(panel.frame))
    for theme in OverlayTheme.allCases {
      o.theme = theme
      for anchor in OverlayAnchor.allCases {
        o.placement.select(anchor)
        o.placement.height = 165
        o.placement.width = 510
        panel.present(OverlaySample.long.message(o), o)
        let bounds = o.placement.bounds(o.placement.area)
        precondition(bounds.insetBy(dx: -1, dy: -1).contains(panel.frame))
        precondition(panel.frame.height <= 166 && panel.frame.width <= 511)
        precondition(
          panel.blur.isHidden == !o.popupStyle(compact: false).surface.blur
            && panel.hasShadow == o.surface.shadow)
      }
    }
    var dragged: OverlayPlacement?
    panel.beginMoving(o) { dragged = $0 }
    precondition(!panel.ignoresMouseEvents)
    let center = NSPoint(x: panel.frame.width / 2, y: panel.frame.height / 2)
    precondition(panel.contentView?.hitTest(center) === panel.reader)
    let target = NSPoint(x: o.placement.area.midX - 150, y: o.placement.area.midY)
    panel.reader.onDrag?(target, false)
    panel.reader.onDrag?(target, true)
    precondition(panel.ignoresMouseEvents && panel.reader.onDrag == nil)
    guard let dragged else { preconditionFailure("Missing drag result") }
    let frame = panel.frame
    o.placement = dragged
    panel.present(OverlaySample.long.message(o), o)
    precondition(
      abs(panel.frame.origin.x - frame.origin.x) < 1
        && abs(panel.frame.origin.y - frame.origin.y) < 1)
    panel.beginMoving(o) { _ in preconditionFailure("Canceled drag was saved") }
    panel.orderOut(nil)
    precondition(panel.ignoresMouseEvents && panel.reader.onDrag == nil)
    print(
      "Passed 54 theme and placement combinations, height and width limits, drag, replay and cancellation"
    )
    panel.present(OverlaySample.long.message(p.o), p.o)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [self] in
      let focused = front == NSWorkspace.shared.frontmostApplication?.processIdentifier
      let unchanged = count == NSPasteboard.general.changeCount
      let passed =
        panel.isVisible && !panel.isKeyWindow && !panel.canBecomeKey && panel.ignoresMouseEvents
        && focused && unchanged
      print(
        "Checked", total, "overlay layouts and samples. Visible", panel.isVisible, "key",
        panel.isKeyWindow, "click through", panel.ignoresMouseEvents, "same focus", focused,
        "clipboard unchanged", unchanged)
      exit(passed ? 0 : 1)
    }
  }
}

private func checkPlacement(_ p: Preferences) {
  let main = NSRect(x: 0, y: 30, width: 1366, height: 737)
  let left = NSRect(x: -1920, y: -300, width: 1920, height: 1080)
  let displays = [
    OverlayDisplay(id: "a", name: "A", frame: main, visible: main),
    OverlayDisplay(id: "b", name: "B", frame: left, visible: left),
  ]
  // A hidden menu bar or a stale status button after a screen change must
  // keep both the compact editor and the expanded result on the chosen display.
  for visible in [main, left, NSRect(x: 0, y: 900, width: 1024, height: 640)] {
    for height: CGFloat in [150, 462] {
      let size = NSSize(width: 426, height: height)
      let fallback = Panel.menuFrame(size, visible: visible, button: nil)
      precondition(fallback.maxX == visible.maxX - 10)
      for x in [visible.minX, visible.midX, visible.maxX, visible.minX - 300] {
        let button = NSRect(x: x - 10, y: visible.maxY, width: 20, height: 24)
        let rect = Panel.menuFrame(size, visible: visible, button: button)
        precondition(visible.contains(rect) && rect.maxY == visible.maxY - 8)
        if x < visible.minX { precondition(rect == fallback) }
        if x == visible.midX { precondition(rect.midX == x) }
      }
    }
  }
  let pointer = NSPoint(x: -120, y: 230)
  var o = Options()
  o.position = "Top"
  o.opacity = 0.7
  precondition(o.placement.anchor == .top && o.surface.opacity == 0.7)
  var place = OverlayPlacement()
  precondition(place.screen(displays, pointer: pointer)?.id == "b")
  place.display = OverlayPlacement.primary
  precondition(place.screen(displays, pointer: pointer)?.id == "a")
  place.display = "b"
  precondition(place.screen([displays[0]], pointer: pointer)?.id == "a")
  precondition(place.screen(displays, pointer: NSPoint(x: 20, y: 50))?.id == "b")
  for area in [main, left, NSRect(x: 380, y: 1000, width: 360, height: 280)] {
    let size = NSSize(width: 125, height: 80)
    var points = Set<String>()
    for anchor in OverlayAnchor.allCases {
      place.select(anchor)
      let base = place.origin(size: size, in: area)
      points.insert(NSStringFromPoint(base))
      for delta in [-9000.0, 0, 9000] {
        place.x = delta
        place.y = delta
        let origin = place.origin(size: size, in: area)
        let rect = NSRect(origin: origin, size: size)
        precondition(place.bounds(area).contains(rect))
        place.move(to: rect, in: area)
        precondition(place.origin(size: size, in: area) == origin)
      }
    }
    precondition(points.count == 9)
  }
  o.placement = place
  o.theme = .glass
  precondition(o.surface.blur)
  o.surface.fill = Ink(0.5, 0.2, 0.1)
  precondition(o.theme == .custom && o.surface.blur)
  let custom = o.surface
  o.theme = .oled
  precondition(o.surface.opacity == 1)
  o.theme = .custom
  precondition(o.surface == custom)
  let original = p.o
  p.o = o
  precondition(Preferences(defaults: p.defaults).o.placement.anchor == o.placement.anchor)
  p.o = original
  print("Passed theme persistence, custom colors, display selection and nine-anchor geometry")
}

private func checkResultTranscript() {
  var settings = Options()
  precondition(!settings.showResultTranscript)
  settings.livePreview = false
  settings.showResultTranscript = true
  let restored = try! JSONDecoder().decode(Options.self, from: JSONEncoder().encode(settings))
  precondition(restored.showResultTranscript && !restored.livePreview)
  for compact in [true, false] {
    for format in [ReadingLayout.japanese, .roman, .minimal] {
      var o = restored
      o.japaneseFormat = format
      var style = o.popupStyle(compact: compact)
      func draw(_ message: OverlayMessage) -> OverlayCanvas {
        OverlayCanvas(message, options: style, limit: CGSize(width: 1100, height: 760), autoFit: true)
      }
      for engine in SpeechEngine.allCases {
        var phrase = OverlaySample.example(in: "Japanese")
        phrase.speechEngine = engine
        phrase.originalSource = "Original"
        let result = draw(.live(phrase, OverlayInfo()))
        let caption = result.lines.last!
        precondition(caption.kind == .source && caption.content.string == phrase.source)
        let font = caption.content.attribute(.font, at: 0, effectiveRange: nil) as! NSFont
        precondition(font.pointSize == 12 && caption.truncate)
        phrase.translationInput = "Earlier input"
        precondition(draw(.phrase(phrase)).lines.last?.content.string == "Earlier input")
        precondition(draw(.live(phrase, OverlayInfo(stage: .translating))).lines.last?.kind != .source)
        phrase.typed = true
        precondition(draw(.phrase(phrase)).lines.last?.kind != .source)
      }
      var long = Phrase(source: String(repeating: "Halo ", count: 200), output: "Hi", language: "English")
      let clipped = draw(.phrase(long))
      precondition(clipped.lines.last?.kind == .source && clipped.lines.last!.rect.height <= 50)
      long.source = ""
      let plain = draw(.phrase(long))
      precondition(plain.lines.count == 1 && clipped.size.width == plain.size.width)
      precondition(clipped.lines.first?.rect == plain.lines.first?.rect)
      style.placement.height = plain.size.height
      long.source = "Halo"
      precondition(draw(.phrase(long)).size == plain.size)
    }
  }
  print("Passed optional voice captions, reviewed input, typed exclusion and constrained layouts")
}
