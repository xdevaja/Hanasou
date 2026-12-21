import AVFoundation
import AppKit

// Only fixed, public test sentences. No recording, saved preferences or remote routing.
private struct SpokenCase {
  let name, reference: String
  let samples: [Float]
}

private let fixtureSentence = "Halo, apakah suara saya terdengar jelas?"

// Synthesize test audio only when running diagnostics. Never redistribute system voice output.
func indonesianFixture(_ text: String = fixtureSentence, rate: Int? = nil) throws -> AVAudioPCMBuffer {
  let fm = FileManager.default
  let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try fm.createDirectory(at: dir, withIntermediateDirectories: false)
  defer { try? fm.removeItem(at: dir) }
  let url = dir.appendingPathComponent("fixture.aiff")
  let task = Process()
  task.executableURL = URL(fileURLWithPath: "/usr/bin/say")
  var arguments = ["-v", "Damayanti", "-o", url.path]
  if let rate { arguments += ["-r", String(rate)] }
  task.arguments = arguments + [text]
  try task.run()
  task.waitUntilExit()
  guard task.terminationStatus == 0 else {
    throw Failure.message("Install the Indonesian Damayanti voice to run this check.")
  }
  let file = try AVAudioFile(forReading: url)
  guard let buffer = AVAudioPCMBuffer(
    pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
  else { throw Failure.mic }
  try file.read(into: buffer)
  return buffer
}

private func fixtureAudio(_ text: String, rate: Int? = nil) throws -> [Float] {
  let buffer = try indonesianFixture(text, rate: rate)
  let audio = samples16(buffer)
  guard !audio.isEmpty else { throw Failure.silence }
  return audio
}

private func spokenCases() throws -> (cases: [SpokenCase], thanks: [Float]) {
  let reference = fixtureSentence
  let sample = try fixtureAudio(reference)
  // Retain the historical case name for comparisons with earlier reports.
  var cases = [SpokenCase(name: "bundled", reference: reference, samples: sample)]
  for (name, text) in [
    ("thanks", "Terima kasih."),
    ("short", "Sebentar."),
    ("slang", "Gue nggak bisa ikut main malam ini."),
    ("mixed", "Tolong mute mikrofon di Discord dulu."),
    ("japanese", "Besok kita makan ramen di Shibuya."),
    ("names", "Rina dan Budi berangkat hari Jumat."),
    ("numbers", "Tanggal dua belas Mei jam sembilan pagi."),
    ("fast", "Kalau kamu sudah selesai kabari aku sebelum pulang."),
    ("repeat", "Aku aku belum siap, tunggu dulu."),
    (
      "long",
      "Sebelum mulai permainan berikutnya, aku mau ambil air dulu karena dari tadi belum sempat minum."
    ),
  ] {
    let samples = try fixtureAudio(text, rate: name == "fast" ? 255 : 175)
    cases.append(SpokenCase(name: name, reference: text, samples: samples))
  }
  let thanks = cases.remove(at: 1).samples
  var seed: UInt32 = 42
  let noise = sample.map { x -> Float in
    seed = seed &* 1_664_525 &+ 1_013_904_223
    return x + (Float(seed) / Float(UInt32.max) - 0.5) * 0.04
  }
  cases.append(SpokenCase(name: "noise", reference: reference, samples: noise))
  cases.append(
    SpokenCase(
      name: "pause", reference: cases[1].reference + " " + cases[2].reference,
      samples: cases[1].samples + [Float](repeating: 0, count: 19200) + cases[2].samples))
  var extended = [Float]()
  var words = [String]()
  for item in cases.prefix(10) where extended.count + item.samples.count + 4000 <= 480000 {
    extended += item.samples + [Float](repeating: 0, count: 4000)
    words.append(item.reference)
  }
  extended += [Float](repeating: 0, count: 480000 - extended.count)
  cases.append(
    SpokenCase(name: "limit", reference: words.joined(separator: " "), samples: extended))
  cases.append(SpokenCase(name: "rapid", reference: "Halo", samples: Array(sample.prefix(8000))))
  return (cases, thanks)
}

private func emitCheck(_ values: [String]) {
  print(
    values.map {
      $0.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ")
    }.joined(separator: "\t"))
  fflush(stdout)
}

extension Controller {
  @MainActor func checkIntegrated() async throws {
    defer { p.defaults.removePersistentDomain(forName: workflowSuite) }
    let options = Options()
    precondition(
      !options.autoCopy && !p.collection.enabled && p.history.isEmpty)
    let start = VoiceTiming.now
    try await tr.load(defaultSpeechModel)
    func ms(_ seconds: Double) -> String { String(format: "%.2f", seconds * 1000) }
    emitCheck(["ready", ms(VoiceTiming.now - start), ms(VoiceTiming.now - appStart)])
    let (cases, thanks) = try spokenCases()
    let sequence =
      Array(cases.prefix(12)) + Array(cases.prefix(12)) + [cases[12]]
      + Array(repeating: cases[13], count: 25)
    let clipboard = NSPasteboard.general.changeCount
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    var ids = Set<UUID>()
    for (index, item) in sequence.enumerated() {
      guard let live = LiveSpeech(kit: tr.kit, options: options, rate: 16000) else {
        throw Failure.mic
      }
      let attempt = RecordingSession(options)
      session.stage = .listening
      session.hide()
      liveText = LiveText()
      showSession()
      let began = VoiceTiming.now
      var first: Double?
      emitCheck(["hold", String(index + 1), item.name])
      for offset in stride(from: 0, to: item.samples.count, by: 1600) {
        let end = min(offset + 1600, item.samples.count)
        let delay = began + Double(end) / 16000 - VoiceTiming.now
        if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1e9)) }
        live.feed(Array(item.samples[offset..<end])) { text in
          guard !text.empty else { return }
          self.liveText = text
          self.showSession()
          if first == nil { first = VoiceTiming.now - began }
        }
      }
      let timing = VoiceTiming("integrated")
      emitCheck(["release", String(index + 1)])
      guard p.history.count == index, attempt.transcript == nil, attempt.beginProcessing() else {
        throw Failure.message("Premature result")
      }
      session.stage = .transcribing
      liveText = LiveText()
      showSession()
      try await processVoice(item.samples, attempt, timing, live: live)
      for _ in 0..<300 where !timing.complete { try await Task.sleep(nanoseconds: 10_000_000) }
      guard timing.complete, timing.localCalls == 1, let q = session.current, q.id == attempt.id,
        ids.insert(q.id).inserted, p.history.count == index + 1, p.history.first?.id == q.id,
        attempt.claimResult() == nil, !panel.isKeyWindow
      else { throw Failure.message("Invalid delivery") }
      let keys = [
        "finalize_" + live.route, "validation", "load_duration", "prompt_eval_duration",
        "eval_duration", "translation", "reading", "layout", "draw", "readable", "stable",
      ]
      let fields = keys.map { timing.seconds[$0].map(ms) ?? "-" }
      emitCheck(
        [
          "turn", String(index + 1), item.name, ms(Double(item.samples.count) / 16000),
          first.map(ms) ?? "-", live.route,
        ] + fields + [q.source, q.output, String(ProcessInfo.processInfo.thermalState.rawValue)])
    }
    emitCheck([
      "stress", String(ids.count),
      String(front == NSWorkspace.shared.frontmostApplication?.processIdentifier),
      String(clipboard == NSPasteboard.general.changeCount),
    ])
    dismiss()
    for item in cases {
      let begin = VoiceTiming.now
      let text = try await tr.transcribe(item.samples, options)
      emitCheck(["batch", item.name, ms(VoiceTiming.now - begin), item.reference, text])
    }
    let probes = [
      ("repair", "Aku belum makam dari tadi.", "Aku belum makan dari tadi."),
      ("negation", "Aku tidak bilang dia curang.", "Aku tidak bilang dia curang."),
      ("time", "Jangan mulai sebelum jam tujuh malam.", "Jangan mulai sebelum jam tujuh malam."),
      ("slang", "Gue lagi nge lag, bentar ya.", "Gue lagi nge-lag, bentar ya."),
      ("repeat", "Tolong, tolong jangan tutup pintunya!", "Tolong, tolong jangan tutup pintunya!"),
      ("name", "Dua tiket untuk Dimas, bukan Dina.", "Dua tiket untuk Dimas, bukan Dina."),
      ("uncertain", "Mungkin besok aku nggak jadi datang.", "Mungkin besok aku nggak jadi datang."),
      ("falseStart", "Aku aku mau pindah ke tim biru.", "Aku mau pindah ke tim biru."),
      (
        "request", "Bisa ulangi bagian terakhir pelan-pelan?",
        "Bisa ulangi bagian terakhir pelan-pelan?"
      ),
      ("literal", "Kita berkunjung ke makam nenek.", "Kita berkunjung ke makam nenek."),
    ]
    for (label, automatic, reviewed) in probes {
      for (mode, text, origin) in [
        ("auto", automatic, TranscriptOrigin.automatic), ("reviewed", reviewed, .reviewed),
        ("polite", automatic, .automatic),
      ] {
        var o = options
        if mode == "polite" { o.presets.select(PromptPreset.polite.id) }
        let q = try await Translation.translate(text, o, origin: origin)
        emitCheck(["probe", label, mode, text, q.output])
      }
    }
    // Replay the long fixture with controlled endings outside the 50 paced holds.
    func throughSpeech(_ audio: [Float]) throws -> [Float] {
      guard let last = audio.lastIndex(where: { abs($0) > 0.001 }) else { throw Failure.silence }
      return Array(audio[...last])
    }
    let core = try throughSpeech(cases[12].samples)
    for spoken in [false, true] {
      var clip = core
      if spoken { clip += [Float](repeating: 0, count: 4000) + (try throughSpeech(thanks)) }
      for silence in [9600, 40000] {
        let audio = clip + [Float](repeating: 0, count: silence)
        guard audio.count <= 480000,
          let live = LiveSpeech(kit: tr.kit, options: options, rate: 16000)
        else { throw Failure.message("Invalid ending fixture") }
        live.feed(audio) { _ in }
        await live.settle()
        let preview = live.latest?.preview ?? LiveText()
        let result = try await live.finish(audio) { try await self.tr.transcribe($0, options) }
        emitCheck([
          "ending", String(spoken), String(silence), live.route,
          preview.confirmed + " " + preview.provisional, result,
        ])
      }
    }
    emitCheck(["complete", String(ids.count)])
  }
}
