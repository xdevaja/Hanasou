import AVFoundation
import AppKit
import WhisperKit

extension Controller {
  @MainActor func checkStreaming() async throws {
    defer { p.defaults.removePersistentDomain(forName: workflowSuite) }
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let board = NSPasteboard.general.changeCount
    try await checkStreamRecovery()
    let start = VoiceTiming.now
    try await tr.load(defaultSpeechModel)
    VoiceTiming.report("startup", ["load": VoiceTiming.now - start])
    let buffer = try indonesianFixture()
    // Argmax's convertBufferToArray clears the source. The release path
    // needs the original buffer too, so copy without modifying it.
    let native = Array(
      UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    let audio = samples16(buffer)
    let options = Options()
    func makeStream(_ rate: Double = 16000) throws -> LiveSpeech {
      guard let stream = LiveSpeech(kit: tr.kit, options: options, rate: rate) else {
        throw Failure.mic
      }
      return stream
    }
    let silence = try makeStream()
    silence.feed(Array(repeating: 0, count: 32000)) { _ in preconditionFailure("Silence preview") }
    await silence.settle()
    precondition(silence.latest == nil && !silence.failed)
    // A pause must not end the hold. Resume after a VAD skip.
    var resumed = false
    silence.feed(audio) { resumed = !$0.empty }
    await silence.settle()
    guard resumed, !silence.failed else { throw Failure.message("Speech after pause was missed") }
    silence.cancel()
    let short = try makeStream()
    let half = Array(audio.prefix(8000))
    short.feed(half) { _ in preconditionFailure("Premature decode") }
    let word = try await short.finish(half) { try await self.tr.transcribe($0, options) }
    guard word.lowercased().contains("halo") else { throw Failure.silence }
    print("Short", word)

    // Pace native input in 100 ms blocks. Finish once at the end and once
    // after a quiet hold. The same release path runs for timeouts.
    let rate = buffer.format.sampleRate
    let block = Int(rate / 10)
    for run in 1...2 {
      let live = try makeStream(rate)
      let attempt = RecordingSession(options)
      let padding = run == 1 ? 0 : 18
      let signal = native + Array(repeating: Float.zero, count: padding * block)
      var shown = 0
      session.stage = .listening
      session.hide()
      liveText = LiveText()
      showSession()
      let began = VoiceTiming.now
      for offset in stride(from: 0, to: signal.count, by: block) {
        try await Task.sleep(nanoseconds: 100_000_000)
        live.feed(Array(signal[offset..<min(offset + block, signal.count)])) { text in
          guard !text.empty else { return }
          self.liveText = text
          self.showSession()
          shown += 1
          print("Preview", Int((VoiceTiming.now - began) * 1000), text.confirmed, text.provisional)
        }
      }
      guard shown > 0, !live.failed, p.history.count == run - 1, attempt.transcript == nil,
        panel.reader.canvas?.lines.first?.kind == .source,
        abs(live.pcm.samples.count - (audio.count + padding * 1600)) < 256
      else { throw Failure.message("Missing live preview or invalid conversion") }
      session.stage = .transcribing
      liveText = LiveText()
      showSession()
      precondition(attempt.beginProcessing())
      let timing = VoiceTiming("stream-\(run)")
      try await processVoice(
        audio + Array(repeating: 0, count: padding * 1600), attempt, timing, live: live)
      for _ in 0..<200 where !timing.complete { try await Task.sleep(nanoseconds: 10_000_000) }
      guard let q = session.current, q.id == attempt.id, attempt.claimResult() == nil,
        p.history.count == run, timing.complete, timing.localCalls == 1, panel.ignoresMouseEvents,
        !panel.isKeyWindow
      else { throw Failure.message("Delivery failed") }
      print("Final", live.route, q.source, q.output)
      let words = q.source.lowercased().split { !$0.isLetter }.map(String.init)
      guard words == ["halo", "apakah", "suara", "saya", "terdengar", "jelas"] else {
        throw Failure.message("Dropped or repeated fixture words")
      }
    }
    guard front == NSWorkspace.shared.frontmostApplication?.processIdentifier,
      board == NSPasteboard.general.changeCount
    else { throw Failure.message("Focus or clipboard changed") }
    print("Passed streaming, VAD, short speech, single delivery, focus and clipboard")
  }

  @MainActor private func checkStreamRecovery() async throws {
    for rate in [16000, 44100, 48000] {
      let pcm = LivePCM(rate: Double(rate))!
      for _ in 0..<20 { try pcm.append(Array(repeating: 0.1, count: rate / 10)) }
      precondition(abs(pcm.samples.count - 32000) < 32)
    }
    let signal = [Float](repeating: 0.1, count: 40000)
    func simulated() -> LiveSpeech {
      LiveSpeech(pcm: LivePCM(rate: 16000)!) { samples, _ in
        SpeechSnapshot(
          count: samples.count, confirmed: [], provisional: [.init(text: "Terima kasih")])
      }
    }
    for pause in [true, false] {
      let stream = simulated()
      let block = Array(signal.prefix(17600))
      stream.feed(block) { _ in }
      await stream.settle()
      stream.feed(block) { _ in preconditionFailure("Premature follow-up") }
      await stream.settle()
      precondition(stream.latest?.count == block.count)
      let end = pause ? [Float](repeating: 0, count: 1600) : Array(signal.prefix(9600))
      stream.feed(end) { _ in }
      await stream.settle()
      let audio = block + block + end
      precondition(stream.latest?.count == audio.count)
      let text = try await stream.finish(audio) { _ in
        precondition(!pause)
        return "Halo"
      }
      precondition(text == (pause ? "Terima kasih" : "Halo"))
      precondition(stream.route == (pause ? "covered" : "batch"))
    }
    for verified in ["Halo", "Halo. Terima kasih."] {
      let stream = simulated()
      let audio = [Float](repeating: 0.1, count: 232000) + [Float](repeating: 0, count: 8000)
      stream.feed(audio) { _ in }
      await stream.settle()
      var calls = 0
      let text = try await stream.finish(audio) { samples in
        calls += 1
        precondition(samples == audio)
        return verified
      }
      precondition(stream.route == "verify" && calls == 1 && text == verified)
    }
    let snapshot = SpeechSnapshot(
      count: 20000,
      confirmed: [.init(start: 0, end: 0.5, text: "Saya"), .init(start: 0.5, end: 1, text: "mau")],
      provisional: [.init(text: "mak")])
    let live = LiveSpeech(pcm: LivePCM(rate: 16000)!) { _, _ in snapshot }
    live.feed(Array(signal.prefix(20000))) {
      precondition($0.confirmed == "Saya mau" && $0.provisional == "mak")
    }
    await live.settle()
    let result = try await live.finish(signal) { samples in
      precondition(samples.count == 32000)
      return "mau makan"
    }
    precondition(result == "Saya mau makan" && live.route == "tail")
    precondition(snapshot.reconcile("mau mau makan") == "Saya mau mau makan")
    precondition(snapshot.reconcile("maunya makan") == nil)
    do {
      _ = try await live.finish(signal) { _ in preconditionFailure() }
      preconditionFailure("Duplicate finish")
    } catch is CancellationError {}
    let broken = LiveSpeech(pcm: LivePCM(rate: 16000)!) { _, _ in throw Failure.mic }
    broken.feed(signal) { _ in preconditionFailure() }
    await broken.settle()
    let recovered = try await broken.finish(signal) { _ in "Halo" }
    precondition(broken.failed && recovered == "Halo")
    var busy = false
    let interrupted = LiveSpeech(pcm: LivePCM(rate: 16000)!) { _, _ in
      precondition(!busy)
      busy = true
      defer { busy = false }
      try await Task.sleep(nanoseconds: 2_000_000_000)
      return snapshot
    }
    interrupted.feed(Array(signal.prefix(20000))) { _ in preconditionFailure() }
    for _ in 0..<100 where !busy { try await Task.sleep(nanoseconds: 1_000_000) }
    guard busy else { throw Failure.message("Decoder did not start") }
    interrupted.feed(Array(signal.suffix(20000))) { _ in preconditionFailure() }
    _ = try await interrupted.finish(signal) { _ in
      precondition(!busy)
      return "Halo"
    }
    let cancelled = LiveSpeech(pcm: LivePCM(rate: 16000)!) { _, _ in snapshot }
    cancelled.feed(signal) { _ in preconditionFailure("Late preview") }
    cancelled.cancel()
    await cancelled.settle()
    do {
      _ = try await cancelled.finish(signal) { _ in preconditionFailure() }
      preconditionFailure("Cancelled stream finalized")
    } catch is CancellationError {}
    print("Passed resampling, overlap, repetition, interruption and recovery")
  }
}
