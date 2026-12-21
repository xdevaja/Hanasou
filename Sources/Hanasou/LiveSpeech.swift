import AVFoundation
import WhisperKit

// One converter per hold. The audio tap only appends native samples. Drain on
// the controller's polling clock, feeding each block once, including at 44.1 kHz.
final class LivePCM {
  private let converter: AVAudioConverter
  private(set) var consumed = 0
  private(set) var samples: [Float] = []
  private(set) var energy: [Float] = []

  init?(rate: Double) {
    guard rate > 0, let source = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
      let target = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
      let converter = AVAudioConverter(from: source, to: target)
    else { return nil }
    self.converter = converter
  }

  func append(_ source: [Float]) throws {
    guard !source.isEmpty else { return }
    consumed += source.count
    if converter.inputFormat.sampleRate == 16000 {
      samples.append(contentsOf: source)
    } else {
      let capacity = ceil(Double(source.count) * 16000 / converter.inputFormat.sampleRate) + 256
      guard
        let input = AVAudioPCMBuffer(
          pcmFormat: converter.inputFormat, frameCapacity: AVAudioFrameCount(source.count)),
        let output = AVAudioPCMBuffer(
          pcmFormat: converter.outputFormat, frameCapacity: AVAudioFrameCount(capacity))
      else { throw Failure.mic }
      var cursor = 0
      var error: NSError?
      let status = converter.convert(to: output, error: &error) { requested, state in
        let count = min(Int(requested), source.count - cursor)
        guard count > 0 else {
          state.pointee = .noDataNow
          return nil
        }
        input.frameLength = AVAudioFrameCount(count)
        source.withUnsafeBufferPointer {
          input.floatChannelData![0].update(from: $0.baseAddress! + cursor, count: count)
        }
        cursor += count
        state.pointee = .haveData
        return input
      }
      guard status != .error, cursor == source.count else { throw Failure.mic }
      samples += AudioProcessor.convertBufferToArray(buffer: output)
    }
    while (energy.count + 1) * 1600 <= samples.count {
      let i = energy.count * 1600
      let frame = Array(samples[i..<(i + 1600)])
      energy.append(AudioProcessor.calculateRelativeEnergy(of: frame, relativeTo: 0.0001))
    }
  }
}

struct LiveText: Equatable {
  var confirmed = ""
  var provisional = ""
  var empty: Bool { confirmed.isEmpty && provisional.isEmpty }
}

struct SpeechSnapshot {
  let count: Int
  let confirmed: [TranscriptionSegment]
  let provisional: [TranscriptionSegment]

  static func join(_ segments: [TranscriptionSegment]) -> String {
    segments.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }.joined(separator: " ")
  }

  var preview: LiveText {
    LiveText(confirmed: Self.join(confirmed), provisional: Self.join(provisional))
  }

  // Decode the last confirmed segment again as an anchor. Only splice on a
  // complete word boundary match. Ambiguous boundaries go to full recovery.
  func reconcile(_ tail: String) -> String? {
    guard let anchor = confirmed.last else { return nil }
    let words = Self.join([anchor]).split(whereSeparator: \.isWhitespace)
    let next = tail.split(whereSeparator: \.isWhitespace)
    guard !words.isEmpty, next.count > words.count, next.starts(with: words) else { return nil }
    return Self.join(confirmed) + " " + next.dropFirst(words.count).joined(separator: " ")
  }
}

// Owned by a single push-to-talk session. All mutable scheduling state lives
// on the main actor. Argmax performs inference on its own actor.
@MainActor final class LiveSpeech {
  typealias Decode = ([Float], [Float]) async throws -> SpeechSnapshot?
  private let decode: Decode
  private var worker: Task<Void, Never>?
  private var stopped = false
  private var attempted = 0
  private(set) var failed = false
  private(set) var latest: SpeechSnapshot?
  private(set) var route = "batch"
  let pcm: LivePCM

  init(pcm: LivePCM, decode: @escaping Decode) {
    self.pcm = pcm
    self.decode = decode
  }

  convenience init?(kit: WhisperKit?, options: Options, rate: Double) {
    guard let kit, let tokenizer = kit.tokenizer, let pcm = LivePCM(rate: rate) else { return nil }
    let detect = options.source == "Auto-detect"
    let actor = AudioStreamTranscriber(
      audioEncoder: kit.audioEncoder, featureExtractor: kit.featureExtractor,
      segmentSeeker: kit.segmentSeeker, textDecoder: kit.textDecoder, tokenizer: tokenizer,
      audioProcessor: kit.audioProcessor,
      decodingOptions: DecodingOptions(
        language: detect ? nil : code(options.source),
        temperatureFallbackCount: 0, detectLanguage: detect, skipSpecialTokens: true,
        withoutTimestamps: false),
      requiredSegmentsForConfirmation: 2, silenceThreshold: 0.3, useVAD: true,
      stateChangeCallback: nil)
    self.init(pcm: pcm) { samples, energy in
      guard let state = try await actor.transcribeSnapshot(samples, energy: energy) else {
        return nil
      }
      return SpeechSnapshot(
        count: state.lastBufferSize, confirmed: state.confirmedSegments,
        provisional: state.unconfirmedSegments)
    }
  }

  func feed(_ chunk: [Float], preview: @escaping (LiveText) -> Void) {
    guard !stopped, !failed else { return }
    do { try pcm.append(chunk) } catch {
      failed = true
      return
    }
    let count = pcm.samples.count
    guard worker == nil, count > 16000, count - attempted >= 1600,
      count - (latest?.count ?? 0) > 16000
    else { return }
    // Keep the first preview prompt. For follow-ups prefer a word boundary,
    // with a 1.7 s cap on new audio even if the speaker never pauses.
    if let latest, count - latest.count < 27200,
      pcm.samples.suffix(1600).contains(where: { abs($0) > 0.001 })
    { return }
    attempted = count
    let audio = pcm.samples
    let energy = pcm.energy
    worker = Task {
      defer { worker = nil }
      do {
        try Task.checkCancellation()
        guard let snapshot = try await decode(audio, energy) else { return }
        try Task.checkCancellation()
        latest = snapshot
        if !stopped && !failed { preview(snapshot.preview) }
      } catch {
        if !Task.isCancelled { failed = true }
      }
    }
  }

  func cancel() {
    stopped = true
    worker?.cancel()
  }

  func settle() async { await worker?.value }

  func finish(_ audio: [Float], batch: ([Float]) async throws -> String) async throws -> String {
    guard !stopped else { throw CancellationError() }
    stopped = true
    // Never overlap a streaming pass with the release pass on this kit.
    if attempted < audio.count && audio.dropFirst(attempted).contains(where: { abs($0) > 0.001 }) {
      worker?.cancel()
    }
    await settle()
    try Task.checkCancellation()
    guard Translator.eligible(audio) else { throw Failure.silence }
    // Long streams can invent a closing phrase during silence. Verify from
    // the audio without carrying over any confirmed or provisional words.
    if latest != nil, audio.count >= 15 * 16000,
      audio.suffix(8000).allSatisfy({ abs($0) <= 0.001 })
    {
      route = "verify"
      return try await batch(audio)
    }
    if !failed, let last = latest, last.count <= audio.count, !last.preview.empty {
      // Require a quiet margin inside the decoded snapshot as well as a quiet
      // tail. The authoritative full conversion includes converter latency.
      if !last.provisional.isEmpty,
        !audio.dropFirst(max(0, last.count - 1600)).contains(where: { abs($0) > 0.001 })
      {
        route = "covered"
        return SpeechSnapshot.join(last.confirmed + last.provisional)
      }
      if let anchor = last.confirmed.last, anchor.start.isFinite, anchor.start > 0,
        anchor.start < Float(last.count) / 16000
      {
        let offset = Int((anchor.start * 16000).rounded())
        do {
          let tail = try await batch(Array(audio.dropFirst(offset)))
          try Task.checkCancellation()
          if let merged = last.reconcile(tail) {
            route = "tail"
            return merged
          }
        } catch is CancellationError { throw CancellationError() } catch
        { /* Retry the complete recording below. */  }
      }
    }
    try Task.checkCancellation()
    return try await batch(audio)
  }
}
