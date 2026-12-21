import Foundation

// Only durations and the trigger reach diagnostics. Never retain the session from a view.
final class VoiceTiming {
  static var now: Double { ProcessInfo.processInfo.systemUptime }
  static let enabled =
    CommandLine.arguments.contains("--check-baseline")
    || CommandLine.arguments.contains("--check-stream")
    || ProcessInfo.processInfo.environment["HANASOU_TIMINGS"] == "1"
  var localCalls = 0
  let trigger: String
  let start: Double
  var seconds: [String: Double] = [:]
  private var drawn = false
  var complete: Bool { seconds["stable"] != nil }

  init(_ trigger: String, start: Double = VoiceTiming.now) {
    self.trigger = trigger
    self.start = start
  }

  static func report(_ label: String, _ values: [String: Double]) {
    guard enabled else { return }
    let fields = values.keys.sorted().map { key in
      key + "=" + String(format: "%.2f", values[key]! * 1000)
    }
    print("timing_ms", label, fields.joined(separator: " "))
    fflush(stdout)
  }

  // AppKit draw completion and window opacity are proxies for presentation.
  func presented(alpha: Double, didDraw: Bool = false) {
    guard !complete else { return }
    drawn = drawn || didDraw
    guard drawn, alpha >= 0.8 else { return }
    let elapsed = Self.now - start
    if seconds["readable"] == nil { seconds["readable"] = elapsed }
    if alpha >= 1 {
      seconds["stable"] = elapsed
      Self.report(trigger, seconds)
    }
  }
}

final class RecordingSession {
  struct Text {
    let original: String
    enum Revision {
      case formatting(String)
      case correction(String)
      var value: String {
        switch self {
        case .formatting(let text), .correction(let text): return text
        }
      }
    }
    private(set) var revisions: [Revision] = []
    var current: String { revisions.last?.value ?? original }
    mutating func revise(_ revision: Revision) {
      if revision.value != current { revisions.append(revision) }
    }
  }

  let id = UUID()
  let options: Options
  let grant: LocalCollection.Permit?
  private let delivery: ResultDelivery
  private(set) var transcript: Text?
  private(set) var translation: Text?
  private(set) var translationInput: String?
  private(set) var origin: TranscriptOrigin = .automatic
  private var submitted = false
  private var initialOutput: String?

  func prepareTranslation() -> (text: String, origin: TranscriptOrigin)? {
    guard state == .processing, !submitted, translation == nil,
      let text = transcript?.current, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    submitted = true
    return (text, origin)
  }

  private enum State { case recording, processing, cancelled, delivered }
  private var state = State.recording

  init(_ options: Options, grant: LocalCollection.Permit? = nil)
  {
    self.options = options
    self.grant = grant
    self.delivery = ResultDelivery(options: options)
  }

  func beginProcessing() -> Bool {
    guard state == .recording else { return false }
    state = .processing
    return true
  }

  func cancel() {
    if state != .delivered { state = .cancelled }
  }

  func transcribed(_ text: String) {
    guard state == .processing, transcript == nil else { return }
    transcript = Text(original: text)
  }

  func translated(_ phrase: Phrase, raw: String) {
    guard state == .processing, translation == nil, transcript?.current == phrase.source else {
      return
    }
    initialOutput = phrase.output
    translationInput = phrase.source
    translation = Text(original: raw)
    translation?.revise(.formatting(phrase.output))
  }

  func correctTranscript(_ text: String) {
    guard state == .processing, !submitted, translation == nil, transcript != nil else { return }
    transcript?.revise(.correction(text))
    origin = .reviewed
  }

  func correctTranslation(_ text: String) {
    guard state == .processing else { return }
    translation?.revise(.correction(text))
  }

  func claimResult() -> (Phrase, ResultDelivery)? {
    guard state == .processing, let source = transcript?.current, source == translationInput,
      let output = translation?.current
    else { return nil }
    state = .delivered
    var phrase = Phrase(source: source, output: output, language: options.target)
    phrase.id = id
    if transcript?.original != source { phrase.originalSource = transcript?.original }
    if initialOutput != output { phrase.originalOutput = initialOutput }
    phrase.presetName = options.presets.current.name
    phrase.inputLanguage = options.source
    return (phrase, delivery)
  }
}
