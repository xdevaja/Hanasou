import CryptoKit
import SwiftUI

enum ExampleLabel: String, Codable { case unreviewed, accepted, corrected, verified, excluded }
enum SpeechMatch: String, Codable, CaseIterable {
  case unknown = "Unchecked"
  case verbatim = "Verbatim"
  case rewrite = "Rewrite"
}

enum DatasetUse: String, Codable, CaseIterable {
  case training = "Training"
  case evaluation = "Evaluation"
  case excluded = "Excluded"
}

struct Example: Codable, Equatable, Identifiable {
  struct TranslationOutput: Codable, Equatable {
    let model, presetID, systemSHA256: String
    let digest: String?
    var source: TranslationSource?
    let input, message, raw, displayed: String
    var text: String
    var label: ExampleLabel
  }
  let id: UUID
  let date: Date
  let inputLanguage, outputLanguage: String
  let whisper, whisperRevision: String?
  var speechEngine: SpeechEngine?
  var typed: Bool?
  var isTyped: Bool { typed == true }
  var inputMethod: String { isTyped ? "typed" : "voice" }
  let original: String
  var transcript: String
  var speech: ExampleLabel
  var match: SpeechMatch
  var translation: TranslationOutput?
  // Missing in 5E records. Eligibility always requires separate verification.
  var allocation: DatasetUse?
  // Written atomically before publishing an export. Older records have neither field.
  var frozenSplit: DatasetUse?
  var splitKeys: Set<Data>?
  var speaker: String?  // Legacy aliases still protect previous evaluation groups.
  var imperfectInput: String?
  var use: DatasetUse { allocation ?? frozenSplit ?? .training }

  static func make(
    _ phrase: Phrase, options: Options, localDigest: String?, raw: String?,
    system: String?, match: SpeechMatch, verified: Bool,
    reportedModel: String? = nil, origin: TranscriptOrigin = .automatic
  ) -> Example {
    let keyboard = origin == .typed || phrase.typed == true
    let original = phrase.originalSource ?? phrase.source
    let folder =
      SpeechModel.supported.first { $0.name == options.whisper }?.folder ?? options.whisper
    let revision =
      ModelFiles.manifest[options.whisper]?.first?.url.path.components(separatedBy: "/resolve/")
        .last?
        .components(separatedBy: "/").prefix(2).joined(separator: "/") ?? folder
    let whisper = !keyboard && options.engine == .whisper
    var row = Example(
      id: phrase.id, date: phrase.date, inputLanguage: options.source,
      outputLanguage: options.target, whisper: whisper ? options.whisper : nil,
      whisperRevision: whisper ? revision : nil, speechEngine: keyboard ? nil : options.engine, typed: keyboard,
      original: original, transcript: phrase.source,
      speech: !keyboard && options.reviewTranscript
        ? (original == phrase.source ? .accepted : .corrected) : .unreviewed,
      match: keyboard ? .unknown : match)
    if row.match == .verbatim { row.speech = .verified }
    if row.match == .rewrite { row.speech = .excluded }
    if let raw, let system, localDigest != nil || options.provider != .ollama {
      let source = TranslationSource(
        options: options, ollama: localDigest != nil,
        reported: reportedModel, origin: keyboard ? .typed : origin, primary: phrase.fallbackFrom)
      let displayed = phrase.originalOutput ?? phrase.output
      row.translation = TranslationOutput(
        model: source.reportedModel ?? source.requestedModel ?? "Unknown",
        presetID: options.presets.current.id,
        systemSHA256: SHA256.hash(data: Data(system.utf8)).map { String(format: "%02x", $0) }
          .joined(),
        digest: localDigest, source: source, input: phrase.source,
        message: options.message(phrase.source), raw: raw,
        displayed: displayed,
        text: phrase.output,
        label: verified ? .verified : .unreviewed)
    }
    return row
  }

  // Only explicit changes in this edit are eligible. Never import intervening private edits.
  mutating func revise(from old: Phrase, to new: Phrase, match: SpeechMatch, verified: Bool) {
    let match: SpeechMatch = isTyped ? .unknown : match
    if old.source != new.source || old.output != new.output || !verified || match == .rewrite {
      imperfectInput = nil
    }
    if old.source != new.source || (transcript != new.source && (verified || match == .verbatim)) {
      imperfectInput = nil
      transcript = new.source
      if !isTyped { speech = .corrected }
      self.match = .unknown
      translation?.label = .excluded
    }
    if transcript == new.source && match != self.match {
      self.match = match
      switch match {
      case .unknown: speech = transcript == original ? .unreviewed : .corrected
      case .verbatim: speech = .verified
      case .rewrite: speech = .excluded
      }
    }
    guard var output = translation else { return }
    if old.output != new.output || (verified && output.text != new.output) {
      imperfectInput = nil
      output.text = new.output
      output.label = transcript == new.source ? .corrected : .excluded
    }
    if output.text == new.output && transcript == new.source {
      if verified {
        output.label = .verified
      } else if output.label == .verified {
        output.label =
          output.input != transcript
          ? .excluded : (output.text == output.displayed ? .unreviewed : .corrected)
      }
    }
    translation = output
  }
}

// Accessed only on LocalCollection's serial queue. Session-only audio never enters SQLite.
private final class CollectionFiles: @unchecked Sendable {
  let store: ExampleStore
  init(_ store: ExampleStore) { self.store = store }
  var memory = [UUID: (Example, Data?)]()
  var history = Set<UUID>()
  var persistent = false

  func sync(_ ids: Set<UUID>, persist: Bool) throws {
    history = ids
    persistent = persist
    memory = memory.filter { ids.contains($0.key) }
    let disk = try store.recent.index()
    for id in disk.keys where !ids.contains(id) || !persist {
      if ids.contains(id), let row = try store.recent.load(id) {
        memory[id] = (row, try store.recent.audio(id))
      }
      try store.recent.delete(id)
    }
    if persist {
      for (id, pair) in memory {
        try store.recent.save(pair.0, inserting: disk[id] == nil, audio: pair.1)
        memory[id] = nil
      }
    }
  }

  func example(_ id: UUID) throws -> Example? {
    try store.load(id) ?? memory[id]?.0 ?? store.recent.load(id)
  }

  func audio(_ id: UUID) throws -> Data? {
    try store.audio(id) ?? memory[id]?.1 ?? store.recent.audio(id)
  }

  func insert(_ row: Example, clip: Data?) throws {
    if row.speech == .verified && clip != nil {
      try store.save(row, inserting: true, audio: clip)
    } else if history.contains(row.id) {
      if persistent {
        try store.recent.save(row, inserting: true, audio: clip)
      } else {
        memory[row.id] = (row, clip)
      }
    }
  }

  func revise(_ row: Example) throws {
    var row = row
    let id = row.id
    let saved = try store.load(id)
    if let saved {
      row.frozenSplit = saved.frozenSplit
      row.splitKeys = saved.splitKeys
    }
    guard saved != nil || history.contains(id) else { return }
    if row.speech == .verified, try store.audio(id) == nil, let clip = try audio(id) {
      try store.save(row, inserting: saved == nil, audio: clip, promote: true)
      memory[id] = nil
    } else if saved != nil || row.translation?.label == .verified {
      // A translation alone never extends the recording's lifetime.
      try store.save(row, inserting: saved == nil, promote: row.isTyped && saved == nil)
      if row.isTyped { memory[id] = nil }
    } else if let pair = memory[id] {
      memory[id] = (row, pair.1)
    } else {
      try store.recent.save(row, inserting: false)
    }
  }

  func discardTemporary() throws {
    memory.removeAll()
    try store.recent.clear(audioOnly: false)
  }

  func clear(audioOnly: Bool) throws {
    let paired = try store.index(matching: Set(memory.keys))
    try store.clear(audioOnly: audioOnly)
    if audioOnly {
      memory = memory.mapValues { ($0.0, nil) }
    } else {
      for id in paired.keys { memory[id] = nil }
    }
  }

  func remove(_ id: UUID) throws {
    try store.delete(id)
    memory[id] = nil
  }

  func status() throws -> (Bool, Set<UUID>) {
    let saved = try store.index(matching: history)
    let recent = try store.recent.index()
    return (
      try store.hasRows(),
      Set(
        history.filter {
          saved[$0] == true || recent[$0] == true || memory[$0]?.1 != nil
        })
    )
  }
}

final class LocalCollection: ObservableObject {
  struct Permit { fileprivate let token: UUID }
  private let defaults: UserDefaults
  let store: ExampleStore
  private let files: CollectionFiles
  private let queue = DispatchQueue(label: "Hanasou.Collection", qos: .utility)
  private var token = UUID()
  @Published private(set) var developerMode: Bool
  @Published private(set) var enabled: Bool
  @Published private(set) var note = ""
  @Published private(set) var deleting = false
  @Published private(set) var hasData = false
  @Published private(set) var recordings = Set<UUID>()
  @Published private(set) var revision = 0
  @Published var replayID: UUID?
  private var pending: Task<Void, Never>?
  private var lastIDs = Set<UUID>()
  private var persistent: Bool?

  init(defaults: UserDefaults, directory: URL? = nil) {
    self.defaults = defaults
    let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    store = ExampleStore(directory: directory ?? root.appendingPathComponent("Hanasou!/Collection"))
    files = CollectionFiles(store)
    let optedIn = defaults.bool(forKey: "collection.v1") && defaults.bool(forKey: "collection.audio.v1")
    enabled = optedIn
    developerMode = optedIn || defaults.bool(forKey: "developerMode.v1")
    syncContributorID()
  }

  static var stopMessage: String {
    ui("Temporary recordings, translation details and your contributor ID will be removed. Your training examples and History text will be kept.")
  }

  @MainActor func setDeveloperMode(_ value: Bool) {
    if !value && enabled { setEnabled(false) }
    developerMode = value
    defaults.set(value, forKey: "developerMode.v1")
  }

  // Installation preference only. Never use as a speaker alias or attach to examples.
  static let contributorKey = "collection.contributorID.v1"
  private func syncContributorID() {
    let key = Self.contributorKey
    if !enabled {
      defaults.removeObject(forKey: key)
    } else if defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) == nil {
      defaults.set(UUID().uuidString, forKey: key)
    }
  }

  // Submit synchronously so History expiry, saves and consent changes stay ordered.
  @MainActor @discardableResult private func write(
    _ work: @escaping (CollectionFiles) throws -> Void
  ) -> Task<Void, Never> {
    replayID = nil
    let result = AsyncStream<Result<(Bool, Set<UUID>), Error>>.makeStream()
    queue.async { [files] in
      result.continuation.yield(
        Result {
          try work(files)
          return try files.status()
        })
      result.continuation.finish()
    }
    let prior = pending
    let task = Task {
      await prior?.value
      for await state in result.stream {
        do {
          (hasData, recordings) = try state.get()
          revision += 1
        } catch { note = ui("Couldn’t update local data. Check storage and folder access.") }
      }
    }
    pending = task
    return task
  }

  @MainActor func settle() async { await pending?.value }

  private func read<T>(_ work: @escaping (CollectionFiles) throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
      queue.async { [files] in continuation.resume(with: Result { try work(files) }) }
    }
  }

  @MainActor func sync(_ ids: Set<UUID>, persist: Bool) {
    guard ids != lastIDs || persist != persistent else { return }
    let initial = persistent == nil
    lastIDs = ids
    persistent = persist
    if !enabled && !initial && !hasData { return }
    let participating = enabled
    write { files in
      if !participating { try files.discardTemporary() }
      try files.sync(ids, persist: persist)
    }
  }

  @MainActor func setEnabled(_ value: Bool) {
    guard value != enabled else { return }
    if value && !developerMode { setDeveloperMode(true) }
    token = UUID()
    enabled = value
    defaults.set(value, forKey: "collection.v1")
    defaults.set(value, forKey: "collection.audio.v1")
    syncContributorID()
    if value {
      let ids = lastIDs
      let persist = persistent ?? false
      write { try $0.sync(ids, persist: persist) }
    } else {
      recordings.removeAll()
      write { try $0.discardTemporary() }
    }
  }
  @MainActor var permit: Permit? { enabled && !deleting ? Permit(token: token) : nil }
  @MainActor func allowed(_ grant: Permit?) -> Bool {
    enabled && !deleting && grant?.token == token
  }

  @MainActor func collectTyped(_ example: Example, grant: Permit) {
    guard example.isTyped, example.translation != nil, allowed(grant), !Task.isCancelled else {
      return
    }
    write { try $0.insert(example, clip: nil) }
  }

  @MainActor func collect(_ example: Example, grant: Permit, samples: [Float]) async {
    guard !example.isTyped, allowed(grant), !Task.isCancelled else { return }
    let clip = await Task.detached(priority: .utility) {
      try? ClipFLAC.encode(samples, directory: FileManager.default.temporaryDirectory)
    }.value
    guard allowed(grant), !Task.isCancelled else { return }
    if clip == nil { note = ui("Recording unavailable. Speech can’t be exported.") }
    await write { try $0.insert(example, clip: clip) }.value
  }

  @MainActor func existing(_ id: UUID, grant: Permit?) async -> Example? {
    guard allowed(grant) else { return nil }
    do {
      let row = try await read { try $0.example(id) }
      return allowed(grant) ? row : nil
    } catch {
      note = ui("Couldn’t read the collection.")
      return nil
    }
  }

  func saved(_ id: UUID) async throws -> Example? { try await read { try $0.store.load(id) } }
  func audio(_ id: UUID) async throws -> Data? { try await read { try $0.audio(id) } }
  func catalog() async throws -> DatasetCatalog { try await read { try $0.store.catalog() } }
  @MainActor func export(
    _ kind: DatasetKind, use: DatasetUse, to url: URL, filter: TranslationFilter = .init()
  ) async throws -> ExportSummary {
    defer { revision += 1 }
    return try await read { try $0.store.export(kind, use: use, to: url, filter: filter) }
  }

  @MainActor func update(_ row: Example, grant: Permit?) async {
    guard allowed(grant) else { return }
    await write { try $0.revise(row) }.value
  }

  @MainActor func prepare(_ row: Example, replacing original: Example) async -> Bool {
    guard row.id == original.id, !deleting, row.frozenSplit == original.frozenSplit,
      row.frozenSplit == nil || row.use == .excluded || row.use == row.frozenSplit
    else { return false }
    do {
      try await read { files in
        guard try files.store.load(row.id) == original else { throw CocoaError(.fileWriteUnknown) }
        try files.store.save(row, inserting: false)
      }
      revision += 1
      return true
    } catch { return false }
  }

  @MainActor func editSaved(_ row: Example) async {
    await write { files in
      guard try files.store.load(row.id) != nil else { throw CocoaError(.fileNoSuchFile) }
      try files.revise(row)
    }.value
  }

  @MainActor func remove(_ id: UUID) async {
    await write { try $0.remove(id) }.value
  }

  @MainActor func clear(audioOnly: Bool) async {
    guard !deleting else { return }
    deleting = true
    defer { deleting = false }
    token = UUID()
    note = ""
    await write { try $0.clear(audioOnly: audioOnly) }.value
  }
}

struct CollectionSettings: View {
  @ObservedObject var collection: LocalCollection
  @EditorState private var confirming = false

  var body: some View {
    if collection.developerMode {
      Toggle(ui("Collect training examples"), isOn: Binding(
        get: { collection.enabled }, set: { _ in confirming = true }))
        .disabled(collection.deleting)
        .alert(
          collection.enabled ? ui("Stop collecting training examples?") : ui("Keep recordings and translation details?"),
          isPresented: $confirming
        ) {
          Button(ui("Cancel"), role: .cancel) {}
          if collection.enabled {
            Button(ui("Turn Off"), role: .destructive) { collection.setEnabled(false) }
          } else {
            Button(ui("Turn On")) { collection.setEnabled(true) }
          }
        } message: {
          Text(collection.enabled ? LocalCollection.stopMessage :
            ui("Keep recordings and translations locally for review. Nothing is uploaded for training."))
        }
    }
    if !collection.note.isEmpty { Text(collection.note).font(.callout) }
  }
}
