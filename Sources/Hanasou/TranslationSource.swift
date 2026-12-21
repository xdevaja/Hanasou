import Foundation

// Store only the routing facts needed for review. Never serialize a profile or network request.
struct TranslationSource: Codable, Equatable {
  let provider: TranslationProvider
  let local: Bool
  let template: String?
  let requestedModel: String?
  let reportedModel: String?
  let fallbackFrom: TranslationProvider?
  let presetName: String
  let cleanupEnabled: Bool
  let reviewedInput: Bool
  var cleanupApplied: Bool { cleanupEnabled && !reviewedInput }

  static func modelID(_ value: String?) -> String? {
    guard let value, value.utf8.count <= 256,
      value.range(of: #"^@?[a-zA-Z0-9_][a-zA-Z0-9_./:+@-]*$"#, options: .regularExpression) != nil,
      !value.contains("://"), !value.hasPrefix("sk-"), !value.hasPrefix("AIza"),
      !value.hasPrefix("gsk_"), !value.contains("..")
    else { return nil }
    return value
  }

  init(options: Options, ollama: Bool, reported: String?, origin: TranscriptOrigin, primary: TranslationProvider? = nil) {
    provider = ollama ? .ollama : options.provider
    fallbackFrom = primary ?? (ollama && options.provider != .ollama ? options.provider : nil)
    let profile = options.activeProfile
    let loopback = ["localhost", "127.0.0.1", "[::1]", "::1"]
    local =
      ollama || (provider == .custom && loopback.contains(profile?.url?.host?.lowercased() ?? ""))
    // Retain a public template label only for an exact known base. User-defined
    // profile names and private endpoints must stay out of the collection.
    template =
      provider == .custom
      ? ProviderTemplate.allCases.first { !$0.base.isEmpty && $0.base == profile?.endpoint }?
        .rawValue
      : nil
    let selected =
      ollama
      ? options.model : (provider == .cloudflare ? options.cloudModel.rawValue : profile?.model)
    requestedModel = Self.modelID(selected)
    reportedModel = Self.modelID(reported)
    presetName = options.presets.current.name
    cleanupEnabled =
      origin != .typed && options.presets.current.cleanup && options.prompt == options.presets.current.text
    reviewedInput = origin == .reviewed
  }
}

enum TranslationQuality: String, Codable {
  case corrected = "A · Corrected"
  case verified = "B · Verified"
  case unverified = "C · Unverified"
  case excluded = "D · Excluded"
}

extension Example.TranslationOutput {
  // Prior versions only stored validated Ollama results.
  var provider: TranslationProvider { source?.provider ?? .ollama }
  var local: Bool { source?.local ?? true }
  var providerTitle: String {
    if let template = source?.template { return template }
    return provider == .custom ? (local ? ui("Custom · Local") : ui("Custom · Remote")) : ui(provider.rawValue)
  }
  var modelTitle: String {
    guard let source else { return model }
    if let reported = source.reportedModel { return reported }
    return source.requestedModel.map { $0 + ui(" (requested)") } ?? ui("Unknown model")
  }
  var summary: String {
    [providerTitle, modelTitle, source?.presetName].compactMap { $0 }.joined(separator: " · ")
  }
}

extension Example {
  var quality: TranslationQuality {
    guard let translation, use != .excluded, translation.label != .excluded else {
      return .excluded
    }
    guard translation.label == .verified else { return .unverified }
    return translation.text == translation.displayed ? .verified : .corrected
  }
}

enum TranslationScope: String, CaseIterable, Codable {
  case all = "All providers"
  case local = "Local only"
  case cloud = "Cloud only"
}

struct TranslationFilter: Codable {
  var scope: TranslationScope = .all
  var correctedOnly = false

  func includes(_ row: Example) -> Bool {
    guard let output = row.translation,
      row.quality == .corrected || (row.quality == .verified && !correctedOnly)
    else { return false }
    switch scope {
    case .all: return true
    case .local: return output.local
    case .cloud: return !output.local
    }
  }
}

// Keep provenance separate from the text pairs. Omit profile names, user-named
// presets, speaker aliases, service addresses, full prompts and raw responses.
struct TranslationManifest: Codable {
  struct Entry: Codable {
    let id: UUID
    let inputMethod: String
    let provider: TranslationProvider
    let template: String?
    let local: Bool
    let requestedModel, reportedModel: String?
    let fallbackFrom: TranslationProvider?
    let quality: TranslationQuality
    let cleanupApplied, reviewedInput: Bool?
    let promptSHA256: String
  }

  struct Counts: Codable {
    var rows = 0
    var inputMethods = [String: Int]()
    var providers = [String: Int]()
    var models = [String: Int]()
    var quality = [String: Int]()
    var local = 0
    var cloud = 0
    var fallbacks = 0

    mutating func add(_ entry: Entry) {
      rows += 1
      inputMethods[entry.inputMethod, default: 0] += 1
      providers[entry.template ?? entry.provider.rawValue, default: 0] += 1
      let model = entry.reportedModel ?? entry.requestedModel ?? "Unknown"
      models[model, default: 0] += 1
      quality[entry.quality.rawValue, default: 0] += 1
      if entry.local { local += 1 } else { cloud += 1 }
      if entry.fallbackFrom != nil { fallbacks += 1 }
    }
  }

  var version = 2
  let split: String
  let filter: TranslationFilter
  var translations = Counts()
  var imperfectInputs = Counts()
  var examples = [String: Entry]()

  mutating func record(_ row: Example, imperfect: Bool) {
    guard let output = row.translation else { return }
    let source = output.source
    let entry = Entry(
      id: row.id, inputMethod: row.inputMethod, provider: output.provider, template: source?.template, local: output.local,
      requestedModel: source == nil
        ? TranslationSource.modelID(output.model) : source?.requestedModel,
      reportedModel: source?.reportedModel, fallbackFrom: source?.fallbackFrom,
      quality: row.quality,
      cleanupApplied: source?.cleanupApplied, reviewedInput: source?.reviewedInput,
      promptSHA256: output.systemSHA256)
    examples[row.id.uuidString] = entry
    if imperfect { imperfectInputs.add(entry) } else { translations.add(entry) }
  }
}
