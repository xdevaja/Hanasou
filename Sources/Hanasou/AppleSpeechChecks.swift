import AVFoundation
import Speech

extension Controller {
  @available(macOS 26, *)
  @MainActor func checkAppleSpeech(install: Bool) async throws {
    defer { p.defaults.removePersistentDomain(forName: workflowSuite) }
    precondition(p.defaults !== UserDefaults.standard && p.o.engine == .whisper)
    precondition(languages.allSatisfy { AppleSpeech.locale($0) != nil })
    p.o.source = "Auto-detect"
    changeEngine(.apple)
    await applePreparation?.value
    precondition(!ready && !p.lab.available && p.appleState == .unsupported)
    p.o.source = "Indonesian"
    await applePreparation?.value
    if !ready && install {
      prepareApple(install: true)
      await applePreparation?.value
    }
    guard ready else { throw Failure.message(p.speech) }
    precondition(p.lab.available && tr.kit == nil && Options.load(from: p.defaults).engine == .apple)
    let fixture = try indonesianFixture()
    let native = Array(UnsafeBufferPointer(start: fixture.floatChannelData![0], count: Int(fixture.frameLength)))
    let audio = samples16(fixture)
    let text = try await tr.transcribe(audio, p.o)
    guard text.lowercased().contains("suara") else { throw Failure.silence }
    var previews = 0
    let live = AppleStream(source: p.o.source, rate: fixture.format.sampleRate) { _ in previews += 1 }
    for i in stride(from: 0, to: native.count - 3200, by: 3200) {
      live.feed(Array(native[i..<(i + 3200)]))
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    precondition(!live.paused && live.consumed > 0)
    let final = try await live.finish(audio)
    precondition(previews > 0 && final.lowercased().contains("suara"))
    let cancelled = AppleStream(source: p.o.source)
    cancelled.cancel()
    do {
      _ = try await cancelled.finish(audio)
      preconditionFailure("A cancelled stream returned a result")
    } catch {}
    let phrase = Phrase(source: "Halo", output: "Hello", language: "English", originalSource: "Helo")
    let example = Example.make(phrase, options: p.o, localDigest: "test", raw: "Hello",
      system: "test", match: .verbatim, verified: true)
    precondition(example.speechEngine == .apple && example.whisper == nil && example.whisperRevision == nil)
    precondition(example.imperfectCandidate == nil && example.speech == .verified)
    p.working = true
    changeEngine(.whisper)
    precondition(p.o.engine == .apple)
    p.working = false
    p.o.source = "Auto-detect"
    changeEngine(.whisper)
    precondition(p.o.engine == .whisper && !p.switching && !ready)
    print("Passed Apple Speech routing, assets, batch, streaming, cancellation, provenance and switching")
  }
}
