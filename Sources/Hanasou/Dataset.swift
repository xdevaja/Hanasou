import AVFoundation
import CryptoKit

struct DatasetClip {
  var frames = 0
  var checksum = Data()
  init(_ header: Data) {
    // FLAC STREAMINFO: rate (20 bits), channels-1 (3), depth-1 (5), frames (36), PCM MD5.
    guard header.count >= 42, header.starts(with: "fLaC".utf8),
      header[4] & 0x7f == 0, header[5...7] == Data([0, 0, 34])
    else { return }
    let info = header[18..<26].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    let n = Int(info & 0xf_ffff_ffff)
    guard info >> 36 == (16000 << 8 | 15), (1...496000).contains(n) else { return }
    frames = n
    checksum = Data(header[26..<42])
  }

  func valid(_ file: URL) -> Bool {
    // Check the FLAC stream checksum against decoded little-endian PCM, including the final frame.
    guard frames > 0,
      let reader = try? AVAudioFile(
        forReading: file, commonFormat: .pcmFormatInt16, interleaved: true),
      reader.fileFormat.sampleRate == 16000, reader.fileFormat.channelCount == 1,
      reader.length == frames,
      let samples = AVAudioPCMBuffer(
        pcmFormat: reader.processingFormat, frameCapacity: AVAudioFrameCount(frames + 1))
    else { return false }
    do { try reader.read(into: samples) } catch { return false }
    guard samples.frameLength == frames, let pcm = samples.int16ChannelData?[0] else {
      return false
    }
    return Data(Insecure.MD5.hash(data: Data(bytes: pcm, count: frames * 2))) == checksum
  }
}

extension Example {
  // Export one cleanup candidate per example. A submitted edit alone is not a Whisper error.
  var imperfectCandidate: String? {
    guard !isTyped, speechEngine != .apple, use != .excluded, speech == .verified, match == .verbatim,
      let output = translation, output.label == .verified
    else { return nil }
    let corrected = transcript.datasetKey
    let raw = original.datasetKey
    guard !corrected.isEmpty, !raw.isEmpty, raw != corrected else { return nil }
    // Honor an earlier explicit choice of submitted text if it is still distinct.
    if let selected = imperfectInput, selected == output.input,
      !selected.datasetKey.isEmpty, selected.datasetKey != corrected
    {
      return selected
    }
    return original
  }

  func matchesDataset(_ search: String) -> Bool {
    let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
    return term.isEmpty
      || [
        original, transcript, translation?.text, translation?.input, translation?.displayed,
        inputMethod, speaker, inputLanguage, outputLanguage, speechEngine?.rawValue, whisper, translation?.model,
        translation?.summary,
        translation?.source?.requestedModel,
      ].compactMap { $0 }.contains { $0.localizedStandardContains(term) }
  }
  var sourceKeys: Set<String> {
    Set(
      [transcript, original, translation?.input].compactMap { $0?.datasetKey }.filter {
        !$0.isEmpty
      })
  }
}

extension String {
  var datasetKey: String {
    folding(
      options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX")
    )
    .components(separatedBy: .punctuationCharacters.union(.whitespacesAndNewlines)).joined()
  }
}

enum ReviewStatus {
  case corrected, verified, unreviewed, changed, rewrite, missing, invalid, excluded

  var title: String {
    switch self {
    case .corrected: ui("Corrected")
    case .verified: ui("Confirmed")
    case .unreviewed, .changed: ui("Unchecked")
    case .rewrite: ui("Rewritten")
    case .missing: ui("No saved audio")
    case .invalid: ui("Invalid audio")
    case .excluded: ui("Excluded")
    }
  }

  var confirmed: Bool { self == .verified || self == .corrected }
}

extension Example {
  func speechStatus(_ clip: DatasetClip?) -> ReviewStatus? {
    guard !isTyped else { return nil }
    guard use != .excluded else { return .excluded }
    if match == .rewrite { return .rewrite }
    if speech == .excluded { return .excluded }
    guard let clip else { return .missing }
    guard clip.frames > 0 else { return .invalid }
    guard speech == .verified && match == .verbatim else { return .unreviewed }
    return transcript == original ? .verified : .corrected
  }

  var translationStatus: ReviewStatus? {
    guard let translation else { return nil }
    guard use != .excluded else { return .excluded }
    if translation.label == .verified {
      return translation.text == translation.displayed ? .verified : .corrected
    }
    if translation.input != transcript { return .changed }
    return translation.label == .excluded ? .excluded : .unreviewed
  }
}

struct ReviewFilters {
  var speech: ReviewStatus?
  var translation: ReviewStatus?

  static let common: [ReviewStatus] = [.verified, .corrected, .unreviewed]

  static func options(for task: DatasetKind, developer: Bool) -> [ReviewStatus] {
    guard developer else { return common }
    return common + (task == .speech ? [.rewrite, .missing, .invalid, .excluded] : [.excluded])
  }

  mutating func clearDeveloperSelections() {
    if let speech, !Self.common.contains(speech) { self.speech = nil }
    if let translation, !Self.common.contains(translation) { self.translation = nil }
  }

  func includes(_ row: Example, clip: DatasetClip?) -> Bool {
    if let speech, row.speechStatus(clip) != speech { return false }
    if let translation {
      let status = row.translationStatus
      // Changed inputs and never-reviewed translations share the Unchecked label.
      return status == translation || (translation == .unreviewed && status == .changed)
    }
    return true
  }
}

struct ReviewTotals {
  var speech = 0, speechCorrections = 0, frames = 0
  var translations = 0, translationCorrections = 0
}

struct DatasetCatalog {
  var totals: ReviewTotals {
    examples.reduce(into: ReviewTotals()) { counts, row in
      if let clip = clips[row.id], let status = row.speechStatus(clip), status.confirmed {
        counts.speech += 1
        counts.frames += clip.frames
        if status == .corrected { counts.speechCorrections += 1 }
      }
      if let status = row.translationStatus, status.confirmed {
        counts.translations += 1
        if status == .corrected { counts.translationCorrections += 1 }
      }
    }
  }

  var examples: [Example] = []
  var clips: [UUID: DatasetClip] = [:]
  var bytes = 0
  var duration: Double { Double(clips.values.reduce(0) { $0 + $1.frames }) / 16000 }
  var summary: String {
    let seconds = Int(duration.rounded())
    return ui("%@ examples   ·   %@ recordings   ·   ", examples.count, clips.count)
      + String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) + "   ·   "
      + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
  }
}

enum DatasetKind: String { case speech, translation }

struct ExportSummary {
  var conflicts = 0
  var written = 0, imperfect = 0, duplicates = 0, overlap = 0, speakerOverlap = 0, invalid = 0
  var message: String {
    var parts = [ui("%@ verified", written), ui("%@ cleanup candidates", imperfect)]
    if conflicts > 0 { parts.append(ui("%@ conflicting assignments skipped", conflicts)) }
    if duplicates > 0 { parts.append(ui("%@ duplicates skipped", duplicates)) }
    if overlap > 0 { parts.append(ui("%@ testing matches skipped", overlap)) }
    if speakerOverlap > 0 { parts.append(ui("%@ speaker matches skipped", speakerOverlap)) }
    if invalid > 0 { parts.append(ui("%@ recordings unavailable", invalid)) }
    return parts.joined(separator: " · ")
  }
}

struct DatasetLine: Codable, Equatable {
  let id: UUID
  let split, kind, language: String
  var audio: String?
  var text: String?
  var targetLanguage: String?
  var input: String?
  var output: String?
  var correctedInput: String?
}

extension ExampleStore {
  // Always use the whole collection for split checks, even when the browser is filtered.
  func export(
    _ kind: DatasetKind, use: DatasetUse, to parent: URL, filter: TranslationFilter = .init()
  ) throws -> ExportSummary {
    guard use != .excluded else { throw CocoaError(.fileWriteNoPermission) }
    let fm = FileManager.default
    var ancestor = parent.resolvingSymlinksInPath().standardizedFileURL
    while ancestor.path != "/" {
      guard !fm.fileExists(atPath: ancestor.appendingPathComponent(".git").path),
        ancestor.path != directory.resolvingSymlinksInPath().standardizedFileURL.path
      else {
        throw Failure.message(ui("Choose a folder outside Git and the collection."))
      }
      let next = ancestor.deletingLastPathComponent()
      guard next.path != ancestor.path else { throw CocoaError(.fileWriteNoPermission) }
      ancestor = next
    }
    let catalog = try catalog()
    let plan = DatasetSplit(catalog)
    let split = use.rawValue.lowercased()
    var manifest = TranslationManifest(split: split, filter: filter)
    let name = "Hanasou-\(split)-\(kind.rawValue)-" + UUID().uuidString
    let stage = parent.appendingPathComponent("." + name)
    let folder = parent.appendingPathComponent(name)
    let privateMode: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
    try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: privateMode)
    defer { try? fm.removeItem(at: stage) }
    if kind == .speech {
      try fm.createDirectory(
        at: stage.appendingPathComponent("audio"), withIntermediateDirectories: false,
        attributes: privateMode)
    }
    var report = ExportSummary()
    let reserved =
      use == .training
      ? catalog.examples.filter {
        plan.assignments[$0.id] == .evaluation || $0.use == .evaluation
      } : []
    let sources = Set(reserved.flatMap(\.sourceKeys))
    let speakers = Set(reserved.compactMap { $0.speaker?.datasetKey }.filter { !$0.isEmpty })
    let recordings = Set(
      reserved.compactMap { catalog.clips[$0.id]?.checksum }.filter { !$0.isEmpty })
    var seenAudio = Set<Data>()
    var seenPairs = Set<[String]>()
    var seenImperfect = Set<[String]>()
    var trusted = Data()
    var imperfect = Data()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    func append(_ line: DatasetLine, to data: inout Data) throws {
      let bytes = try encoder.encode(line)
      guard try JSONDecoder().decode(DatasetLine.self, from: bytes) == line else {
        throw CocoaError(.fileWriteUnknown)
      }
      data.append(bytes)
      data.append(10)
    }

    report.conflicts = plan.blocked.count
    for row in catalog.examples where plan.assignments[row.id] == use {
      try Task.checkCancellation()
      guard !row.transcript.datasetKey.isEmpty else { continue }
      switch kind {
      case .speech:
        guard !row.isTyped, row.speech == .verified, row.match == .verbatim else { continue }
      case .translation:
        guard filter.includes(row), let t = row.translation, !t.text.datasetKey.isEmpty else {
          continue
        }
      }
      let speaker = row.speaker?.datasetKey ?? ""
      if speakers.contains(speaker) {
        report.speakerOverlap += 1
        continue
      }
      let clip = catalog.clips[row.id]
      if !sources.isDisjoint(with: row.sourceKeys) || recordings.contains(clip?.checksum ?? Data())
      {
        report.overlap += 1
        continue
      }
      var line = DatasetLine(
        id: row.id, split: split, kind: kind.rawValue, language: row.inputLanguage)
      switch kind {
      case .speech:
        guard let clip, clip.frames > 0, let data = try audio(row.id) else {
          report.invalid += 1
          continue
        }
        guard !seenAudio.contains(clip.checksum) else {
          report.duplicates += 1
          continue
        }
        let path = "audio/" + row.id.uuidString + ".flac"
        let url = stage.appendingPathComponent(path)
        try data.write(to: url, options: .withoutOverwriting)
        guard clip.valid(url) else {
          try fm.removeItem(at: url)
          report.invalid += 1
          continue
        }
        seenAudio.insert(clip.checksum)
        line.audio = path
        line.text = row.transcript
      case .translation:
        guard let output = row.translation else { continue }
        let pair = [
          row.inputLanguage, row.outputLanguage, row.transcript.datasetKey, output.text.datasetKey,
        ]
        if let noisy = row.imperfectCandidate,
          seenImperfect.insert(pair + [noisy.datasetKey]).inserted
        {
          let extra = DatasetLine(
            id: row.id, split: split, kind: "imperfect_input", language: row.inputLanguage,
            targetLanguage: row.outputLanguage, input: noisy, output: output.text,
            correctedInput: row.transcript)
          try append(extra, to: &imperfect)
          manifest.record(row, imperfect: true)
          report.imperfect += 1
        }
        guard seenPairs.insert(pair).inserted else {
          report.duplicates += 1
          continue
        }
        manifest.record(row, imperfect: false)
        line.targetLanguage = row.outputLanguage
        line.input = row.transcript
        line.output = output.text
      }
      try append(line, to: &trusted)
      report.written += 1
    }
    guard report.written > 0 else { return report }
    try trusted.write(
      to: stage.appendingPathComponent(kind.rawValue + ".jsonl"), options: .withoutOverwriting)
    if !imperfect.isEmpty {
      try imperfect.write(
        to: stage.appendingPathComponent("imperfect-input.jsonl"), options: .withoutOverwriting)
    }
    if kind == .translation {
      encoder.outputFormatting.insert(.prettyPrinted)
      let metadata = try encoder.encode(manifest)
      try metadata.write(
        to: stage.appendingPathComponent("metadata.json"), options: .withoutOverwriting)
    }
    try Task.checkCancellation()
    try freezeSplits(plan.changes)
    try fm.moveItem(at: stage, to: folder)
    return report
  }
}
