import AVFoundation
import Speech

enum SpeechEngine: String, Codable, CaseIterable {
  case whisper = "WhisperKit", apple = "Apple Speech"
}

enum AppleModelState: Equatable {
  case checking, missing, installing, ready, unsupported, failed

  var message: String {
    switch self {
    case .checking: ui("Checking Apple speech model…")
    case .missing: ui("Download the speech model managed by macOS.")
    case .installing: ui("Downloading speech model…")
    case .ready: ui("Apple Speech is ready")
    case .unsupported: ui("Choose a preset with a supported input language or use WhisperKit for Auto-detect.")
    case .failed: ui("Couldn’t prepare Apple Speech. Retry or switch to WhisperKit.")
    }
  }
}

@available(macOS 26, *)
enum AppleSpeech {
  static func locale(_ source: String) -> Locale? {
    let ids = ["id": "id-ID", "ja": "ja-JP", "en": "en-US", "ko": "ko-KR", "zh": "zh-CN",
               "es": "es-ES", "fr": "fr-FR", "de": "de-DE", "th": "th-TH", "vi": "vi-VN", "pt": "pt-BR"]
    return ids[code(source)].map { Locale(identifier: $0) }
  }

  static func module(_ source: String) async -> (any SpeechModule)? {
    guard let locale = locale(source) else { return nil }
    if SpeechTranscriber.isAvailable,
      let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
      return SpeechTranscriber(locale: supported, preset: .progressiveTranscription)
    }
    if let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
      return DictationTranscriber(locale: supported, preset: .progressiveLongDictation)
    }
    return nil
  }

  static func prepare(_ source: String, install: Bool) async -> AppleModelState {
    guard let module = await module(source) else { return .unsupported }
    do {
      try Task.checkCancellation()
      if install, let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
        try Task.checkCancellation()
        try await request.downloadAndInstall()
      }
      switch await AssetInventory.status(forModules: [module]) {
      case .installed: return .ready
      case .unsupported: return .unsupported
      default: return install ? .failed : .missing
      }
    } catch { return .failed }
  }

  // Both transcribers accept mono 16 kHz signed PCM. Keep microphone data in memory.
  static func input(_ samples: [Float]) throws -> AnalyzerInput {
    guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000,
      channels: 1, interleaved: false),
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
      let pcm = buffer.int16ChannelData?[0] else { throw Failure.mic }
    buffer.frameLength = buffer.frameCapacity
    for i in samples.indices {
      pcm[i] = Int16(clamping: Int((max(-1, min(1, samples[i])) * 32768).rounded()))
    }
    return AnalyzerInput(buffer: buffer)
  }

  static func recognize(_ source: String, chunks: AsyncStream<[Float]>,
    preview: @escaping @MainActor (LiveText) -> Void) async throws -> String {
    guard let module = await module(source), await AssetInventory.status(forModules: [module]) == .installed
    else { throw Failure.message(ui("Check Apple Speech in Settings → Speech → Engine.")) }
    let analyzer = SpeechAnalyzer(modules: [module])
    let results = Task<String, Error> {
      var text = ""
      func receive(_ segment: AttributedString, final: Bool) async {
        let value = String(segment.characters)
        if final { text += value }
        await preview(LiveText(confirmed: text, provisional: final ? "" : value))
      }
      if let dictation = module as? DictationTranscriber {
        for try await part in dictation.results { await receive(part.text, final: part.isFinal) }
      } else if let speech = module as? SpeechTranscriber {
        for try await part in speech.results { await receive(part.text, final: part.isFinal) }
      }
      return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return try await withTaskCancellationHandler {
      do {
        try Task.checkCancellation()
        let end = try await analyzer.analyzeSequence(chunks.map { try input($0) })
        guard let end else { throw Failure.silence }
        try await analyzer.finalizeAndFinish(through: end)
        let text = try await results.value
        try Task.checkCancellation()
        guard !text.isEmpty else { throw Failure.silence }
        return text
      } catch {
        results.cancel()
        await analyzer.cancelAndFinishNow()
        throw error
      }
    } onCancel: {
      results.cancel()
      Task { await analyzer.cancelAndFinishNow() }
    }
  }
}

// One stream per recording. Only the unsubmitted tail comes from the complete capture.
final class AppleStream {
  private let input: AsyncStream<[Float]>.Continuation
  private let job: Task<String, Error>
  private let pcm: LivePCM?
  private var sent = 0
  private(set) var paused = false
  var consumed: Int { pcm?.consumed ?? 0 }

  @available(macOS 26, *)
  init(source: String, rate: Double? = nil, preview: @escaping @MainActor (LiveText) -> Void = { _ in }) {
    pcm = rate.flatMap { LivePCM(rate: $0) }
    let (chunks, continuation) = AsyncStream<[Float]>.makeStream()
    input = continuation
    job = Task { try await AppleSpeech.recognize(source, chunks: chunks, preview: preview) }
  }

  func feed(_ chunk: [Float]) {
    guard !paused, !chunk.isEmpty else { return }
    guard let pcm else { paused = true; return }
    do {
      try pcm.append(chunk)
    } catch {
      // Keep the submitted prefix. On release the full capture supplies the
      // failed chunk and everything after it, without a gap or double feed.
      paused = true
      return
    }
    if pcm.samples.count > sent {
      input.yield(Array(pcm.samples.dropFirst(sent)))
      sent = pcm.samples.count
    }
  }

  func finish(_ audio: [Float]) async throws -> String {
    guard Translator.eligible(audio) else { cancel(); throw Failure.silence }
    if audio.count > sent { input.yield(Array(audio.dropFirst(sent))) }
    input.finish()
    return try await withTaskCancellationHandler {
      try await job.value
    } onCancel: { self.job.cancel() }
  }

  func cancel() {
    job.cancel()
    input.finish()
  }
}

extension Controller {
  func prepareApple(install: Bool = false) {
    guard #available(macOS 26, *), p.o.engine == .apple else { return }
    applePreparation?.cancel()
    tr.kit = nil
    ready = false
    p.lab.available = false
    p.lab.failedModel = nil
    p.appleState = install ? .installing : .checking
    let source = p.o.source
    applePreparation = Task { @MainActor in
      let state = await AppleSpeech.prepare(source, install: install)
      guard !Task.isCancelled, p.o.engine == .apple, p.o.source == source else { return }
      p.appleState = state
      ready = state == .ready
      p.lab.available = ready
      applePreparation = nil
    }
  }

  func changeEngine(_ engine: SpeechEngine) {
    guard !p.working, p.loadingModel == nil, p.lab.downloading == nil, engine != p.o.engine else { return }
    applePreparation?.cancel()
    applePreparation = nil
    p.lab.raw = ""
    p.lab.detail = ""
    p.o.engine = engine
    p.lab.available = false
    ready = false
    loadInitialModel()
  }
}
