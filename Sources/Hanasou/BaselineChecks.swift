import AVFoundation
import AppKit

func checkRecordingSession() {
  var options = Options()
  let attempt = RecordingSession(options)
  options.source = "English"
  precondition(attempt.options.source == "Indonesian")
  precondition(attempt.beginProcessing() && !attempt.beginProcessing())
  precondition(attempt.claimResult() == nil)
  attempt.transcribed("Halo")
  attempt.transcribed("duplicate")
  let phrase = Phrase(source: "Halo", output: "こんにちは", language: "Japanese")
  attempt.translated(phrase, raw: "JA: こんにちは")
  precondition(attempt.transcript?.original == "Halo" && attempt.translationInput == "Halo")
  precondition(attempt.translation?.original == "JA: こんにちは")
  precondition(attempt.translation?.current == phrase.output)
  precondition(attempt.claimResult()?.0.id == attempt.id && attempt.claimResult() == nil)
  let edited = RecordingSession(options)
  precondition(edited.beginProcessing())
  edited.transcribed("Helo")
  edited.correctTranscript("Halo")
  edited.translated(phrase, raw: phrase.output)
  edited.correctTranslation("もしもし")
  precondition(edited.transcript?.original == "Helo" && edited.translationInput == "Halo")
  precondition(
    edited.translation?.original == phrase.output && edited.claimResult()?.0.output == "もしもし")
  let cancelled = RecordingSession(options)
  precondition(cancelled.id != attempt.id && cancelled.beginProcessing())
  cancelled.transcribed("Halo")
  cancelled.translated(phrase, raw: phrase.output)
  cancelled.cancel()
  precondition(cancelled.claimResult() == nil && !cancelled.beginProcessing())

  let timing = VoiceTiming("test")
  timing.presented(alpha: 1)
  timing.presented(alpha: 0.4, didDraw: true)
  precondition(timing.seconds["readable"] == nil)
  timing.presented(alpha: 0.85)
  precondition(!timing.complete && timing.seconds["readable"] != nil)
  timing.presented(alpha: 1)
  precondition(timing.complete)
}

extension Controller {
  @MainActor func checkBaseline() async throws {
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let clipboard = NSPasteboard.general.changeCount
    defer { p.defaults.removePersistentDomain(forName: workflowSuite) }
    let start = VoiceTiming.now
    try await tr.load(defaultSpeechModel)
    VoiceTiming.report(
      "startup", ["load": VoiceTiming.now - start, "sinceMain": VoiceTiming.now - appStart])
    let buffer = try indonesianFixture()
    let options = Options()
    // This is an isolated --check suite. No microphone, system clipboard writes or cloud profile.
    for run in 1...4 {
      let attempt = RecordingSession(options)
      precondition(attempt.beginProcessing())
      let timing = VoiceTiming("fixture-\(run)")
      let audio = samples16(buffer)
      timing.seconds["conversion"] = VoiceTiming.now - timing.start
      session.stage = .transcribing
      showSession()
      try await processVoice(audio, attempt, timing)
      let deadline = VoiceTiming.now + 3
      while !timing.complete && VoiceTiming.now < deadline {
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      guard timing.complete, panel.isVisible, !panel.isKeyWindow, p.history.count == run,
        let q = session.current, q.id == attempt.id, !q.roman.isEmpty, attempt.claimResult() == nil
      else { throw Failure.message("Overlay or single delivery failed.") }
      print("Bundled sample", q.source, q.output)
    }

    let samples = samples16(buffer)
    for count in [8000, 16000, 16001, 16800] {
      let short = Array(samples.prefix(count))
      let text = try await tr.transcribe(short, options)
      print("Speech", count, text)
      guard text.lowercased().contains("halo") else {
        throw Failure.message("Missing Halo at \(count)")
      }
      var seed: UInt32 = 42
      var click = [Float](repeating: 0, count: count)
      click[count / 2] = 0.5
      let noise: [Float] = (0..<count).map { _ in
        seed = seed &* 1_664_525 &+ 1_013_904_223
        return (Float(seed) / Float(UInt32.max) - 0.5) * 0.04
      }
      for invalid in [[Float](repeating: 0, count: count), click, noise] {
        do {
          _ = try await tr.transcribe(invalid, options)
          throw Failure.message("Accepted non-speech at \(count)")
        } catch Failure.silence {}
      }
    }
    guard front == NSWorkspace.shared.frontmostApplication?.processIdentifier,
      clipboard == NSPasteboard.general.changeCount
    else { throw Failure.message("Focus or pasteboard changed.") }
    print("Passed boundary, silence, impulse, noise, single delivery, focus and clipboard checks")
  }
}
