import AVFoundation
import SwiftUI

extension Controller {
  @MainActor func checkDataset() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let store = ExampleStore(directory: root.appendingPathComponent("collection"))
    defer {
      try? fm.removeItem(at: root)
      p.defaults.removePersistentDomain(forName: workflowSuite)
    }
    let initial = try store.catalog()
    precondition(initial.examples.isEmpty && !fm.fileExists(atPath: root.path))
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    try checkTranslationExports(root)
    func clip(_ offset: Int) throws -> Data {
      let samples = (0..<16001).map { Float(Int16(truncatingIfNeeded: $0 * 37 + offset)) / 32768 }
      return try ClipFLAC.encode(samples, directory: root)
    }
    func example(_ text: String, speaker: String? = nil) -> Example {
      let phrase = Phrase(source: text, output: "こんにちは", language: "Japanese")
      var example = Example.make(
        phrase, options: Options(), localDigest: "test", raw: "private-format", system: "test",
        match: .verbatim, verified: true)
      example.allocation = .training
      example.speaker = speaker
      return example
    }
    let first = try clip(1)
    let reserved = try clip(2)
    let automatic = ExampleStore(directory: root.appendingPathComponent("automatic"))
    for index in 0..<10 {
      var entry = example("Independent \(index)")
      entry.allocation = nil
      try automatic.save(entry, inserting: true, audio: try clip(index + 20))
    }
    let originalCatalog = try automatic.catalog()
    let plan = DatasetSplit(originalCatalog)
    var reversed = originalCatalog
    reversed.examples.reverse()
    precondition(DatasetSplit(reversed).assignments == plan.assignments)
    precondition(plan.assignments.values.filter { $0 == .evaluation }.count == 2)
    let evalSpeech = try automatic.export(.speech, use: .evaluation, to: root)
    let trainingPairs = try automatic.export(.translation, use: .training, to: root)
    precondition(evalSpeech.written == 2 && trainingPairs.written == 8)
    let frozen = try automatic.catalog()
    precondition(frozen.examples.allSatisfy { $0.frozenSplit == plan.assignments[$0.id] })
    let benchmark = frozen.examples.first { $0.frozenSplit == .evaluation }!
    let training = frozen.examples.first { $0.frozenSplit == .training }!
    var related = example("Linked")
    related.allocation = nil
    related.transcript = benchmark.original.uppercased() + "!"
    try automatic.save(related, inserting: true, audio: try clip(34))
    var linked = example("Different", speaker: "Alias")
    linked.allocation = nil
    try automatic.save(linked, inserting: true, audio: try clip(34))
    var speaker = example("Another", speaker: "ALIAS")
    speaker.allocation = nil
    try automatic.save(speaker, inserting: true)
    let expanded = DatasetSplit(try automatic.catalog())
    precondition(
      [related, linked, speaker].allSatisfy { expanded.assignments[$0.id] == .evaluation })
    precondition(plan.assignments.allSatisfy { expanded.assignments[$0.key] == $0.value })
    let repeated = try automatic.export(.speech, use: .training, to: root)
    precondition(repeated.written == 8)
    var bridge = training
    bridge.transcript = benchmark.transcript
    try automatic.save(bridge, inserting: false)
    let conflict = DatasetSplit(try automatic.catalog())
    precondition(conflict.blocked.contains(training.id) && conflict.blocked.contains(benchmark.id))
    let safe = try automatic.export(.translation, use: .training, to: root)
    precondition(safe.written == 7 && safe.conflicts == 5)
    var held = example("Sampai nanti", speaker: "Test A")
    held.allocation = .evaluation
    try store.save(held, inserting: true, audio: reserved)
    try store.save(example("Sampai  NANTI!"), inserting: true, audio: try clip(3))
    try store.save(example("Sama", speaker: "test a"), inserting: true, audio: try clip(4))
    try store.save(example("Different text"), inserting: true, audio: reserved)
    var excluded = example("Ignore")
    excluded.allocation = .excluded
    try store.save(excluded, inserting: true, audio: try clip(5))
    var unverified = example("Unchecked")
    unverified.speech = .accepted
    unverified.translation?.label = .corrected
    try store.save(unverified, inserting: true, audio: try clip(6))
    var missing = example("Missing")
    missing.translation = nil
    try store.save(missing, inserting: true)
    var corrupt = example("Broken")
    corrupt.translation = nil
    try store.save(corrupt, inserting: true, audio: try clip(9).prefix(55))
    var rewrite = example("Rewrite")
    rewrite.match = .rewrite
    rewrite.speech = .excluded
    rewrite.translation?.label = .excluded
    try store.save(rewrite, inserting: true, audio: try clip(7))
    let phrase = Phrase(source: "Selamat\npagi", output: "おはよう", language: "Japanese")
    var updated = phrase
    updated.source = "Selamat\npagi, teman!"
    var row = Example.make(
      phrase, options: Options(), localDigest: "demo", raw: "private-format", system: "test",
      match: .verbatim, verified: true)
    let speechOnly = ExampleStore(directory: root.appendingPathComponent("speech-only"))
    row.revise(from: phrase, to: updated, match: .verbatim, verified: false)
    try speechOnly.save(row, inserting: true, audio: first)
    let snapshot = try speechOnly.catalog()
    let recording = snapshot.clips[row.id]
    precondition(row.translationStatus == .changed && row.speechStatus(recording) == .corrected)
    precondition(
      row.translationStatus?.title == "Unchecked" && ReviewStatus.unreviewed.title == "Unchecked")
    precondition(ReviewFilters(translation: .unreviewed).includes(row, clip: recording))
    precondition(
      ReviewFilters(speech: .corrected, translation: .unreviewed).includes(row, clip: recording))
    precondition(!ReviewFilters(speech: .verified).includes(row, clip: recording))
    precondition(!ReviewFilters(translation: .verified).includes(row, clip: recording))
    precondition(snapshot.totals.speech == 1 && snapshot.totals.speechCorrections == 1)
    precondition(snapshot.totals.frames == 16001 && snapshot.totals.translations == 0)
    let audioOnly = try speechOnly.export(.speech, use: .training, to: root)
    let noPairs = try speechOnly.export(.translation, use: .training, to: root)
    precondition(audioOnly.written == 1 && noPairs.written == 0)
    precondition(
      row.speechStatus(nil) == .missing && row.speechStatus(DatasetClip(Data())) == .invalid)
    precondition(rewrite.speechStatus(recording) == .rewrite)
    precondition(
      excluded.speechStatus(recording) == .excluded && excluded.translationStatus == .excluded)
    for task in [DatasetKind.speech, .translation] {
      precondition(
        ReviewFilters.options(for: task, developer: false).map(\.title)
          == ["Confirmed", "Corrected", "Unchecked"])
    }
    precondition(
      ReviewFilters.options(for: .translation, developer: true)
        == ReviewFilters.common + [.excluded])
    precondition(
      ReviewFilters.options(for: .speech, developer: true)
        == ReviewFilters.common + [.rewrite, .missing, .invalid, .excluded])
    var filters = ReviewFilters(speech: .excluded, translation: .excluded)
    precondition(filters.includes(excluded, clip: recording))
    filters.clearDeveloperSelections()
    precondition(filters.speech == nil && filters.translation == nil)
    precondition(ReviewFilters(speech: .rewrite).includes(rewrite, clip: recording))
    precondition(ReviewFilters(speech: .invalid).includes(row, clip: DatasetClip(Data())))
    precondition(ReviewFilters(speech: .missing).includes(missing, clip: nil))
    precondition(!ReviewFilters(translation: .unreviewed).includes(missing, clip: nil))
    precondition(
      ReviewFilters(speech: .unreviewed, translation: .unreviewed).includes(
        unverified, clip: recording))
    var partial = held
    partial.match = .unknown
    partial.speech = .unreviewed
    precondition(
      ReviewFilters(speech: .unreviewed, translation: .verified).includes(partial, clip: recording))
    partial.translation?.text = "別の訳"
    filters = ReviewFilters(speech: .missing, translation: .corrected)
    filters.clearDeveloperSelections()
    precondition(filters.speech == nil && filters.translation == .corrected)
    partial.typed = true
    precondition(filters.includes(partial, clip: nil))
    precondition(!ReviewFilters(translation: .verified).includes(partial, clip: nil))
    for speech in ReviewFilters.options(for: .speech, developer: true) {
      precondition(!ReviewFilters(speech: speech).includes(partial, clip: nil))
    }
    row.allocation = .training
    row.revise(from: updated, to: updated, match: .verbatim, verified: true)
    precondition(row.translationStatus == .verified && row.speechStatus(recording) == .corrected)
    row.speaker = "Demo B"
    precondition(row.imperfectInput == nil && row.imperfectCandidate == phrase.source)
    var ineligible = row
    ineligible.match = .rewrite
    precondition(ineligible.imperfectCandidate == nil)
    ineligible = row
    ineligible.speech = .unreviewed
    ineligible.imperfectInput = phrase.source
    precondition(ineligible.imperfectCandidate == nil)
    ineligible = row
    ineligible.transcript = phrase.source.uppercased() + "!"
    precondition(ineligible.imperfectCandidate == nil)
    ineligible = row
    ineligible.translation?.label = .unreviewed
    precondition(ineligible.imperfectCandidate == nil)
    ineligible = row
    ineligible.allocation = .excluded
    precondition(ineligible.imperfectCandidate == nil)
    var duplicate = example(updated.source)
    duplicate.translation?.text = updated.output
    try store.save(duplicate, inserting: true, audio: first)
    try store.save(row, inserting: true, audio: first)

    let catalog = try store.catalog()
    precondition(catalog.examples.count == 11 && catalog.bytes > 0 && catalog.clips.count == 10)
    precondition(abs(catalog.duration - 160010.0 / 16000) < 0.001)
    precondition(
      row.matchesDataset("pagi") && row.matchesDataset("おは") && row.matchesDataset("demo b")
        && !row.matchesDataset("absent"))
    let player = try AVAudioPlayer(data: first)
    precondition(abs(player.duration - 1.0) < 0.01)
    precondition(
      DatasetUse.evaluation.displayName == "Testing"
        && DatasetUse.evaluation.rawValue == "Evaluation")
    precondition(
      ExampleSheet(example: row, mode: .usage).id != ExampleSheet(example: row, mode: .details).id)
    if let path = ProcessInfo.processInfo.environment["HANASOU_DATASET_PREVIEW"] {
      let view = NSHostingView(
        rootView: DatasetView(
          p: p, collection: LocalCollection(defaults: p.defaults, directory: store.directory),
          developer: true))
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 540, height: 455), styleMask: [.titled],
        backing: .buffered, defer: false)
      window.contentView = view
      window.orderFrontRegardless()
      defer { window.orderOut(nil) }
      try await Task.sleep(nanoseconds: 600_000_000)
      view.layoutSubtreeIfNeeded()
      func capture(_ view: NSView, _ name: String) throws {
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
          throw Failure.message("No preview")
        }
        view.cacheDisplay(in: view.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(
          to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
      }
      try capture(view, "dataset")
      // Click the first row in this fixed-size preview without moving the system pointer.
      func click(_ target: NSWindow, x: CGFloat, y: CGFloat) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
          guard
            let event = NSEvent.mouseEvent(
              with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber,
              context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
          else { throw Failure.message("Missing preview event") }
          NSApp.postEvent(event, atStart: false)
        }
      }
      window.makeKeyAndOrderFront(nil)
      for usage in [true, false, true, false] {
        let name = usage ? "usage" : "details"
        try click(window, x: usage ? 395 : 465, y: view.bounds.height - (usage ? 182 : 263))
        try await Task.sleep(nanoseconds: 550_000_000)
        guard let panel = window.attachedSheet, let sheet = panel.contentView else {
          throw Failure.message("Missing sheet for " + name)
        }
        try capture(sheet, name)
        guard (sheet.bounds.height < 400) == usage else {
          throw Failure.message("Incorrect sheet for " + name)
        }
        // Cancel in the usage editor, Done in the read-only details sheet.
        try click(panel, x: sheet.bounds.width - (usage ? 125 : 52), y: 31)
        try await Task.sleep(nanoseconds: 450_000_000)
        guard window.attachedSheet == nil else { throw Failure.message("Sheet stayed open") }
      }
      print("Passed repeated Edit Usage and Details switching")
    }
    func lines(_ folder: URL, _ filename: String) throws -> [DatasetLine] {
      let data = try Data(contentsOf: folder.appendingPathComponent(filename))
      let text = String(decoding: data, as: UTF8.self)
      precondition(!text.contains("private-format") && !text.contains("Demo B") && data.last == 10)
      return try data.split(separator: 10).map {
        try JSONDecoder().decode(DatasetLine.self, from: Data($0))
      }
    }
    for kind in [DatasetKind.speech, .translation] {
      for use in [DatasetUse.training, .evaluation] {
        let destination = root.appendingPathComponent(kind.rawValue + use.rawValue)
        try fm.createDirectory(at: destination, withIntermediateDirectories: false)
        let summary = try store.export(kind, use: use, to: destination)
        precondition(summary.written == 1)
        let folders = try fm.contentsOfDirectory(at: destination, includingPropertiesForKeys: nil)
        precondition(folders.count == 1)
        let records = try lines(folders[0], kind.rawValue + ".jsonl")
        let hasCandidates = kind == .translation && use == .training
        precondition(summary.imperfect == (hasCandidates ? 1 : 0))
        precondition(
          fm.fileExists(atPath: folders[0].appendingPathComponent("imperfect-input.jsonl").path)
            == hasCandidates)
        let expected = use == .training ? row : held
        precondition(
          records.count == 1 && records[0].id == expected.id
            && records[0].split == use.rawValue.lowercased())
        if use == .training {
          precondition(
            summary.duplicates == 1 && summary.conflicts == 3)
        }
        if kind == .speech {
          let data = try Data(contentsOf: folders[0].appendingPathComponent(records[0].audio!))
          precondition(
            data == (use == .training ? first : reserved) && records[0].text == expected.transcript)
          precondition(summary.invalid == (use == .training ? 2 : 0))
        } else {
          precondition(
            records[0].input == expected.transcript
              && records[0].output == expected.translation?.text)
          if use == .training {
            let extra = try lines(folders[0], "imperfect-input.jsonl")
            precondition(
              extra.count == 1 && extra[0].id == row.id && extra[0].input == phrase.source
                && extra[0].output == updated.output && extra[0].split == "training"
                && extra[0].correctedInput == updated.source && extra[0].kind == "imperfect_input")
          } else {
            precondition(summary.imperfect == 0)
          }
        }
      }
    }
    row.imperfectInput = phrase.source
    row.revise(from: updated, to: phrase, match: .unknown, verified: false)
    try store.save(row, inserting: false)
    let saved = try store.load(row.id)
    precondition(saved?.translation?.label == .excluded && saved?.imperfectInput == nil)
    try store.delete(row.id)
    let deleted = try store.load(row.id)
    let audio = try store.audio(row.id)
    precondition(deleted == nil && audio == nil)
    do {
      try store.save(row, inserting: false)
      throw Failure.message("Restored deleted row")
    } catch is CocoaError {}
    let gitRoot = root.appendingPathComponent("checkout")
    try fm.createDirectory(
      at: gitRoot.appendingPathComponent(".git"), withIntermediateDirectories: true)
    for forbidden in [gitRoot, store.directory] {
      do {
        _ = try store.export(.translation, use: .training, to: forbidden)
        throw CocoaError(.fileWriteUnknown)
      } catch Failure.message(_) {}
    }
    let empty = ExampleStore(directory: root.appendingPathComponent("empty"))
    let result = try empty.export(.speech, use: .training, to: root)
    let leftovers = try fm.contentsOfDirectory(atPath: root.path)
    precondition(result.written == 0 && !leftovers.contains(where: { $0.hasPrefix(".Hanasou-") }))
    print(
      "Passed automatic splits, repeat exports, conflict protection, catalog, search, replay decoding, edits, deletion, JSONL, FLAC, imperfect inputs, duplicate, speaker and evaluation checks"
    )
  }
}

private func checkTranslationExports(_ root: URL) throws {
  let fm = FileManager.default
  let store = ExampleStore(directory: root.appendingPathComponent("provider-store"))
  func make(_ text: String, remote: Bool, corrected: Bool = false) -> Example {
    var options = Options()
    if remote { options.provider = .cloudflare }
    var phrase = Phrase(source: text, output: "こんにちは", language: "Japanese")
    phrase.originalSource = "Raw " + text
    var row = Example.make(
      phrase, options: options, localDigest: remote ? nil : "local-test",
      raw: "private-content", system: "private-prompt", match: .unknown, verified: true,
      reportedModel: nil, origin: .reviewed)
    row.allocation = .training
    if corrected {
      var edit = phrase
      edit.output = "おはよう"
      row.revise(from: phrase, to: edit, match: .verbatim, verified: true)
    }
    return row
  }
  var legacy = make("Legacy", remote: false)
  legacy.translation?.source = nil
  let cloud = make("Cloud", remote: true, corrected: true)
  let direct = make("Direct", remote: true)
  var rejected = make("Excluded", remote: true)
  rejected.allocation = .excluded
  var pending = make("Pending", remote: true)
  pending.translation?.label = .corrected
  var reserved = make("Reserved", remote: false)
  reserved.allocation = .evaluation
  let overlap = make("Reserved", remote: true)
  reserved.speech = .verified
  reserved.match = .verbatim
  reserved.transcript = "Corrected reservation"
  precondition(reserved.imperfectCandidate == reserved.original)
  reserved.imperfectInput = reserved.translation?.input
  precondition(reserved.imperfectCandidate == "Reserved")
  precondition(legacy.translation?.provider == .ollama && legacy.translation?.local == true)
  precondition(cloud.quality == .corrected && direct.quality == .verified)
  precondition(rejected.quality == .excluded && pending.quality == .unverified)
  precondition(cloud.translation?.source?.cleanupApplied == false)
  precondition(direct.translation?.modelTitle.contains("requested") == true)
  var loopback = Options()
  var profile = ProviderProfile(.custom)
  profile.apply(.studio)
  profile.configured = true
  profile.model = "local-model"
  loopback.profiles = [profile]
  loopback.select(profile)
  let local = TranslationSource(
    options: loopback, ollama: false, reported: "https://example.invalid/key", origin: .automatic)
  precondition(local.local && local.reportedModel == nil)
  for row in [legacy, cloud, direct, rejected, pending, reserved, overlap] {
    try store.save(row, inserting: true)
  }
  for scope in TranslationScope.allCases {
    for corrected in [true, false] {
      let folder = root.appendingPathComponent(UUID().uuidString)
      try fm.createDirectory(at: folder, withIntermediateDirectories: false)
      let filter = TranslationFilter(scope: scope, correctedOnly: corrected)
      let report = try store.export(.translation, use: .training, to: folder, filter: filter)
      let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
      let expected =
        corrected ? (scope == .local ? 0 : 1) : (scope == .all ? 3 : scope == .local ? 1 : 2)
      precondition(report.written == expected && files.count == (expected > 0 ? 1 : 0))
      guard let output = files.first else { continue }
      let data = try Data(contentsOf: output.appendingPathComponent("metadata.json"))
      let manifest = try JSONDecoder().decode(TranslationManifest.self, from: data)
      precondition(manifest.translations.inputMethods == ["voice": expected])
      precondition(manifest.translations.rows == expected && manifest.examples.count == expected)
      precondition(manifest.imperfectInputs.rows == (scope == .local ? 0 : 1))
      precondition(manifest.translations.local == (scope == .cloud || corrected ? 0 : 1))
      precondition(manifest.examples[overlap.id.uuidString] == nil)
      precondition(
        manifest.examples[rejected.id.uuidString] == nil
          && manifest.examples[pending.id.uuidString] == nil)
      precondition(!String(decoding: data, as: UTF8.self).contains("private-"))
      if scope != .local {
        precondition(manifest.examples[cloud.id.uuidString]?.quality == .corrected)
      }
    }
  }
  let evaluation = root.appendingPathComponent("legacy-evaluation")
  try fm.createDirectory(at: evaluation, withIntermediateDirectories: false)
  let report = try store.export(.translation, use: .evaluation, to: evaluation)
  precondition(report.written == 1 && report.imperfect == 1)
  let folders = try fm.contentsOfDirectory(at: evaluation, includingPropertiesForKeys: nil)
  let candidate = try JSONDecoder().decode(
    DatasetLine.self,
    from: Data(contentsOf: folders[0].appendingPathComponent("imperfect-input.jsonl")))
  precondition(
    candidate.id == reserved.id && candidate.input == "Reserved"
      && candidate.correctedInput == reserved.transcript && candidate.split == "evaluation")
  print(
    "Passed legacy output decoding, loopback, grades, filtered exports, metadata and split protection"
  )
}
