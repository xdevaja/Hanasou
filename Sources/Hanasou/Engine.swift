import AVFoundation
import AppKit
import WhisperKit

enum Failure: LocalizedError {
  case silence, mic, translation
  case message(String)
  var errorDescription: String? {
    switch self {
    case .silence: return ui("I didn’t catch that. Try speaking again.")
    case .mic: return ui("Select an available microphone in Speech → Input.")
    case .translation: return ui("No translation returned. Check your Ollama model.")
    case .message(let s): return s
    }
  }
}
enum Ollama {
  static func body(_ text: String, _ o: Options, system: String) -> [String: Any] {
    var body: [String: Any] = [
      "model": o.model, "stream": false,
      "messages": [
        ["role": "system", "content": system],
        ["role": "user", "content": o.message(text)],
      ], "options": ["temperature": 0.2, "num_predict": 384],
    ]
    if o.model.hasPrefix("qwen3:") && !o.model.contains("thinking") { body["think"] = false }
    return body
  }

  static func content(_ obj: [String: Any]) throws -> String {
    guard obj["done_reason"] as? String != "length" else {
      throw Failure.message(ui("Ollama reached the output limit. Try a shorter phrase."))
    }
    guard let msg = obj["message"] as? [String: Any], let raw = msg["content"] as? String else {
      throw Failure.translation
    }
    return raw
  }

  static func translate(_ text: String, _ o: Options, system: String) async throws
    -> Phrase
  {
    try await measured(text, o, system: system).phrase
  }
  static func measured(_ text: String, _ o: Options, system: String) async throws
    -> (phrase: Phrase, raw: String, seconds: [String: Double], digest: String, reportedModel: String?)
  {
    let start = VoiceTiming.now
    guard let model = try await LocalAPI.shared.models().first(where: { $0.name == o.model }) else {
      throw Failure.message(ui("Choose an installed local model in Translation → Provider."))
    }
    try await LocalAPI.shared.check(o.model)
    let validated = VoiceTiming.now
    try Task.checkCancellation()
    let body = body(text, o, system: system)
    let sent = VoiceTiming.now
    let obj = try await LocalAPI.shared.request("chat", body)
    var seconds = ["validation": validated - start, "chat": VoiceTiming.now - sent]
    for key in ["load_duration", "prompt_eval_duration", "eval_duration"] {
      if let ns = obj[key] as? NSNumber { seconds[key] = ns.doubleValue / 1e9 }
    }
    let raw = try content(obj)
    let output = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !output.isEmpty else { throw Failure.translation }
    return (
      Phrase(source: text, output: try o.translationOutput(output), language: o.target), raw,
      seconds, model.digest, obj["model"] as? String
    )
  }
}
final class Translator {
  var kit: WhisperKit?
  static let base: URL = {
    if !Set(CommandLine.arguments).isDisjoint(with: ["--check-workflow", "--check-typed", "--check-setup", "--check-apple-speech"]) {
      return FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    // Only the benchmark command can inspect a separate set of local test models.
    if CommandLine.arguments.contains("--benchmark-all"),
      let path = ProcessInfo.processInfo.environment["HANASOU_BENCHMARK_ROOT"]
    {
      return URL(fileURLWithPath: path, isDirectory: true)
    }
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Hanasou!/Whisper")
  }()
  static func installed(_ name: String) -> Bool {
    ModelFiles.complete(name, in: ModelFiles.folder(name))
  }
  func load(_ name: String) async throws {
    guard Self.installed(name) else {
      throw Failure.message(ui("Model files are incomplete. Download again."))
    }
    let folder = ModelFiles.folder(name)
    let tokenizer = folder.appendingPathComponent("Tokenizer")
    let fresh = try await WhisperKit(
      WhisperKitConfig(
        modelFolder: folder.path,
        tokenizerFolder: tokenizer,
        verbose: false, prewarm: false, load: true, download: false))
    kit = fresh
  }
  func process(_ audio: [Float], _ o: Options) async throws -> Phrase {
    let text = try await transcribe(audio, o)
    return try await Translation.translate(text, o)
  }
  // Reject isolated peaks and high zero-crossing hiss before opening the shorter
  // decode window. This is a conservative short-clip check, not streaming VAD.
  static func eligible(_ audio: [Float]) -> Bool {
    guard audio.count > 4500, audio.contains(where: { abs($0) > 0.002 }) else { return false }
    if audio.count > 24000 { return true }
    var active = 0
    for start in stride(from: 0, through: audio.count - 320, by: 320) {
      var power: Float = 0
      var crossings = 0
      for i in start..<(start + 320) {
        power += audio[i] * audio[i]
        if i > start && audio[i].sign != audio[i - 1].sign { crossings += 1 }
      }
      if power > 320 * 0.001 * 0.001 && crossings < 100 {
        active += 1
        if active >= 3 { return true }
      }
    }
    return false
  }

  func transcribe(_ audio: [Float], _ o: Options) async throws -> String {
    if #available(macOS 26, *), o.engine == .apple {
      return try await AppleStream(source: o.source).finish(audio)
    }
    guard let kit, Self.eligible(audio) else {
      throw Failure.silence
    }
    let detect = o.source == "Auto-detect"
    let results = try await kit.transcribe(
      audioArray: audio,
      decodeOptions: DecodingOptions(
        language: detect ? nil : code(o.source), temperatureFallbackCount: 1,
        detectLanguage: detect, skipSpecialTokens: true, withoutTimestamps: true,
        windowClipTime: audio.count <= 16000 ? 0 : 1))
    let text = results.map { $0.text }.joined(separator: " ").trimmingCharacters(
      in: .whitespacesAndNewlines)
    guard !text.isEmpty else { throw Failure.silence }
    return text
  }
}
final class Capture {
  let engine = AVAudioEngine()
  let lock = NSLock()
  var pcm = [Float]()
  private(set) var rate = 0.0

  func unread(after index: Int) -> [Float] {
    lock.lock()
    defer { lock.unlock() }
    guard pcm.count - index >= Int(rate / 10) else { return [] }
    return Array(pcm.dropFirst(index))
  }
  func start(_ uid: String) throws {
    let input = engine.inputNode
    if !uid.isEmpty {
      guard let mic = Mic.list().first(where: { $0.id == uid }), let unit = input.audioUnit else {
        throw Failure.mic
      }
      var id = mic.device
      guard
        AudioUnitSetProperty(
          unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id,
          UInt32(MemoryLayout.size(ofValue: id))) == noErr
      else { throw Failure.mic }
    }
    let f = input.outputFormat(forBus: 0)
    guard f.channelCount > 0, f.sampleRate > 0, f.commonFormat == .pcmFormatFloat32 else {
      throw Failure.mic
    }
    rate = f.sampleRate
    input.installTap(onBus: 0, bufferSize: 1024, format: f) { [weak self] b, _ in
      guard let self, let p = b.floatChannelData?[0] else { return }
      self.lock.lock()
      defer { self.lock.unlock() }
      let channels = Int(b.format.channelCount)
      if b.format.isInterleaved && channels > 1 {
        for i in 0..<Int(b.frameLength) { self.pcm.append(p[i * channels]) }
      } else {
        self.pcm.append(contentsOf: UnsafeBufferPointer(start: p, count: Int(b.frameLength)))
      }
    }
    do { try engine.start() } catch {
      input.removeTap(onBus: 0)
      throw error
    }
  }
  func level() -> Double {
    lock.lock()
    defer { lock.unlock() }
    let recent = pcm.suffix(2304)
    let peak = recent.reduce(Float(0)) { max($0, abs($1)) }
    return min(1, max(0, 1 + 20 * log10(max(Double(peak), 0.0001)) / 54))
  }
  func stop() {
    let input = engine.inputNode
    engine.stop()
    input.removeTap(onBus: 0)
  }
  func finish(timing: VoiceTiming? = nil) -> [Float] {
    stop()
    lock.lock()
    defer { lock.unlock() }
    guard rate > 0, pcm.count > 0,
      let f = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
      let buf = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(pcm.count))
    else { return [] }
    buf.frameLength = buf.frameCapacity
    pcm.withUnsafeBufferPointer {
      buf.floatChannelData![0].update(from: $0.baseAddress!, count: $0.count)
    }
    let start = VoiceTiming.now
    let samples = samples16(buf)
    timing?.seconds["conversion"] = VoiceTiming.now - start
    return samples
  }
}
func samples16(_ b: AVAudioPCMBuffer) -> [Float] {
  guard let m = AudioProcessor.resampleAudio(fromBuffer: b, toSampleRate: 16000, channelCount: 1)
  else { return [] }
  return AudioProcessor.convertBufferToArray(buffer: m)
}
