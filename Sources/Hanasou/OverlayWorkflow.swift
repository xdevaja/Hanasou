import AppKit

enum ReadingSpeed: String, Codable, CaseIterable {
  case slow = "Slow", regular = "Regular", fast = "Fast"

  var multiplier: Double {
    switch self {
    case .slow: return 1.3
    case .regular: return 1
    case .fast: return 0.75
    }
  }
}

extension Options {
  func displayTime(for phrase: Phrase?) -> TimeInterval {
    guard automaticDuration == true, let phrase else { return duration }
    let text = phrase.output
    let pauses = text.filter { "、。！？,.!?…，".contains($0) }.count
    let roman = phrase.roman
    let speaking: Double
    if !roman.isEmpty {
      speaking = Double(roman.filter { $0.isLetter || $0.isNumber }.count) / 6
    } else {
      // Allow for languages that don't separate words with spaces.
      let words = text.split(whereSeparator: { $0.isWhitespace }).count
      let letters = text.filter { $0.isLetter || $0.isNumber }
      let dense = letters.filter { !$0.isASCII && ($0.unicodeScalars.first?.properties.isIdeographic == true || phrase.language == "Japanese") }
      speaking = max(Double(words) / 2, Double(letters.count + 2 * dense.count) / 10)
    }
    let estimate = 2 + speaking + 0.3 * Double(pauses)
    return min(60, (max(4, estimate) * (readingSpeed ?? .regular).multiplier).rounded())
  }
}

struct OverlayBehavior {
  let recording = true, meter = true, seconds = true, progress = true, fade = true
}
extension Options { var behavior: OverlayBehavior { OverlayBehavior() } }

enum VoiceStage: Equatable {
  case idle, listening, transcribing, translating, localFallback, reviewing
}
struct OverlayInfo {
  var stage: VoiceStage = .idle
  var fallback: CloudInterruption?
  var preview = LiveText()
  var handsFreeRecording = false
  var level = 0.0
  var elapsed = 0.0
  func visible(_ b: OverlayBehavior) -> Bool {
    stage == .listening ? b.recording : stage != .idle && b.progress
  }
}
struct OverlaySession {
  var current: Phrase?
  var fallback: CloudInterruption?
  var stage = VoiceStage.idle
  var visible: Bool { current != nil }
  mutating func select(_ phrase: Phrase, fallback: CloudInterruption? = nil) {
    current = phrase
    self.fallback = fallback
  }
  mutating func hide() {
    current = nil
    fallback = nil
  }
}

extension VoiceStage {
  var label: String {
    switch self {
    case .idle: return ""
    case .listening: return ui("Listening")
    case .transcribing: return ui("Transcribing")
    case .reviewing: return ui("Reviewing")
    case .translating: return ui("Translating")
    case .localFallback: return ui("Using Ollama")
    }
  }
}
extension OverlayInfo {
  func draw(in rect: NSRect, skin: OverlaySurface, behavior: OverlayBehavior, levels: [Double]) {
    let listening = stage == .listening
    let time =
      listening && behavior.seconds
      ? String(format: "   %d:%02d", Int(elapsed) / 60, Int(elapsed) % 60) : ""
    let text = NSAttributedString(
      string: (handsFreeRecording && listening ? ui("Click Stop") : stage.label) + time,
      attributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold),
        .foregroundColor: skin.translation.color,
      ])
    let bars =
      listening
      ? (behavior.meter ? min(32, max(0, Int((rect.width - text.size().width - 74) / 6))) : 0) : 3
    let width = text.size().width + 19 + CGFloat(bars * 6) + (bars > 0 ? 14 : 0)
    let y = min(skin.padding + skin.border, rect.width * 0.24) + 12
    let start = (rect.width - width) / 2
    (listening ? NSColor.systemRed : skin.reading.color).setFill()
    NSBezierPath(ovalIn: NSRect(x: start, y: y - 4.5, width: 9, height: 9)).fill()
    text.draw(at: NSPoint(x: start + 18, y: y - text.size().height / 2))
    for i in 0..<bars {
      let index = levels.count - bars + i
      let sample = index < 0 ? 0 : levels[index]
      let lit =
        listening
        ? sample > 0.01
        : NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || i == Int(elapsed * 4) % 3
      skin.reading.color.withAlphaComponent(lit ? 1 : 0.27).setFill()
      let h = listening ? CGFloat(3 + 19 * sample) : 5
      let bar = NSRect(
        x: start + 32 + text.size().width + CGFloat(i * 6), y: y - h / 2, width: 4, height: h)
      NSBezierPath(roundedRect: bar, xRadius: 2, yRadius: 2).fill()
    }
  }
}
extension Controller {
  var recallCandidate: Phrase? {
    guard setupWindow == nil, session.stage == .idle, cap == nil, !p.working, !p.lab.testing, !p.lab.recording,
      !panel.interactive, !p.recordingShortcut, !p.promptEditorOpen, p.sheet == nil
    else { return nil }
    return p.history.first { !$0.output.isEmpty }
  }

  @objc func showLastTranslation() { recallTranslation(toggle: false) }

  func recallTranslation(toggle: Bool) {
    guard let phrase = recallCandidate else { return }
    if toggle && liveVisible && session.current?.id == phrase.id {
      session.hide()
      dismiss()
    } else {
      result(phrase)
    }
  }

  func showSession(timing: VoiceTiming? = nil) {
    let phrase = session.current
    var info = OverlayInfo(
      stage: session.stage, fallback: session.stage == .idle ? session.fallback : nil)
    info.handsFreeRecording = handsFreeRecording
    if p.o.livePreview {
      switch session.stage {
      case .listening, .transcribing: info.preview = liveText
      case .translating, .localFallback: info.preview = LiveText(confirmed: translationSource)
      default: break
      }
    }
    guard phrase != nil || info.visible(p.o.behavior) else {
      dismiss()
      return
    }
    let timeout = session.stage == .idle ? p.o.displayTime(for: phrase) : 0
    present(.live(phrase, info), duration: timeout, timing: timing)
    liveVisible = true
  }
  func tickOverlay() {
    guard liveVisible, session.stage != .idle, panel.reader.canvas?.activity != nil else { return }
    if session.stage == .listening {
      let expected = p.o.livePreview ? liveText : LiveText()
      if panel.reader.canvas?.activity?.preview != expected { showSession() }
    }
    let now = ProcessInfo.processInfo.systemUptime
    guard now - lastMeter >= 0.075 else { return }
    lastMeter = now
    panel.reader.liveLevel = p.o.behavior.meter ? cap?.level() : nil
    if session.stage == .listening {
      panel.reader.levels.append(panel.reader.liveLevel ?? 0)
      if panel.reader.levels.count > 32 { panel.reader.levels.removeFirst() }
    }
    panel.reader.liveSeconds = max(0, Date().timeIntervalSince(started))
    panel.reader.needsDisplay = true
  }
  func expireOverlay() {
    if liveVisible {
      session.hide()
      liveVisible = false
      panel.fade(to: 0, enabled: p.o.behavior.fade)
    } else {
      dismiss()
      if session.visible { showSession() }
    }
  }
  func installOverlayWorkflow() {
    p.forgetOverlay = { [weak self] id in
      guard let self else { return }
      if let result = draftPopup.displayedID, id == nil || id == result { draftPopup.hide() }
      guard id == nil || session.current?.id == id else { return }
      let stage = session.stage
      session = OverlaySession()
      session.stage = stage
      dismiss()
      if stage != .idle { showSession() }
    }
  }
}
