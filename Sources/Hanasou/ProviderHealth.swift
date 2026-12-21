import Foundation
import Observation
import CryptoKit

// Persist no URLs, keys, account IDs, prompts or provider responses.
struct ModelKey: Hashable, Codable {
  let provider: String
  let target: Data

  init(_ provider: String, _ endpoint: String, _ model: String) {
    self.provider = provider
    target = Data(SHA256.hash(data: Data((endpoint + "\0" + model).utf8)))
  }
}

extension Options {
  var modelKey: ModelKey {
    ModelKey(providerID, selectedProfile?.endpoint ?? "", selectedProfile?.model ?? cloudModel.rawValue)
  }
}

struct ProviderFailure: LocalizedError {
  let state: ProviderState
  let message: String
  var errorDescription: String? { message }
}

extension ProviderState {
  static func failure(_ error: Error) -> Self {
    if let problem = error as? ProviderFailure { return problem.state }
    switch CloudInterruption.classify(error) {
    case .limited, .geminiLimit: return .limited
    case .daily: return .daily
    default: return .unavailable
    }
  }
}

@Observable final class ProviderHealth {
  struct Record: Codable {
    let state: ProviderState
    let date: Date
  }
  private let defaults: UserDefaults?
  private static let storage = "providerHealth.v1"
  private var records: [ModelKey: Record]
  @ObservationIgnored private var pauses = [ModelKey: CloudPause]()
  @ObservationIgnored private(set) var revision = 0
  @ObservationIgnored var changed: (() -> Void)?

  init(_ defaults: UserDefaults? = nil) {
    self.defaults = defaults
    records = defaults?.data(forKey: Self.storage).flatMap {
      try? JSONDecoder().decode([ModelKey: Record].self, from: $0)
    } ?? [:]
    for (key, record) in records {
      restorePause(key, record)
    }
  }

  func routingChanged() { revision += 1 }

  private func save() {
    defaults?.set(try? JSONEncoder().encode(records), forKey: Self.storage)
    changed?()
  }

  func pause(_ key: ModelKey) -> CloudPause {
    if let existing = pauses[key] { return existing }
    let value = CloudPause()
    pauses[key] = value
    return value
  }

  private func restorePause(_ key: ModelKey, _ record: Record) {
    switch record.state {
    case .daily: pause(key).record(.daily, at: record.date)
    case .limited: pause(key).record(.limited, at: record.date)
    default: break
    }
  }

  func cooldown(_ key: ModelKey, at now: Date = Date()) -> CloudInterruption? {
    // Workers AI's daily allowance is shared by all models on the account.
    for (other, value) in pauses where other.provider == key.provider {
      if value.active(at: now) == .daily { return .daily }
    }
    return pauses[key]?.active(at: now)
  }

  func date(_ key: ModelKey) -> Date? { records[key]?.date }

  func state(_ key: ModelKey, at now: Date = Date()) -> ProviderState {
    let entry = records[key]
    if let issue = cooldown(key, at: now) { return issue == .daily ? .daily : .limited }
    guard let entry else { return .unchecked }
    if entry.state == .connected, now.timeIntervalSince(entry.date) >= 86400 { return .previous }
    if entry.state == .limited || entry.state == .daily { return .retry }
    return entry.state
  }

  func record(_ state: ProviderState, for key: ModelKey, at date: Date = Date()) {
    let entry = Record(state: state, date: date)
    if state == .connected {
      for (other, value) in pauses where other.provider == key.provider && value.active() == .daily {
        value.clear()
        if let old = records[other] { records[other] = Record(state: .retry, date: old.date) }
      }
    }
    pauses[key]?.clear()
    restorePause(key, entry)
    records[key] = entry
    save()
  }

  // Draft credentials have their own in-memory tests until Save & Use succeeds.
  func replace(_ id: String, with draft: ProviderHealth? = nil) {
    revision += 1
    records = records.filter { $0.key.provider != id }
    pauses = pauses.filter { $0.key.provider != id }
    for (key, entry) in draft?.records ?? [:] where key.provider == id {
      records[key] = entry
      restorePause(key, entry)
    }
    save()
  }
}

extension CatalogSource {
  func key(_ model: String) -> ModelKey {
    switch self {
    case .cloud: ModelKey(kind.rawValue, "", model)
    case .profile(let profile, _): ModelKey(profile.id, profile.endpoint, model)
    }
  }

  func test(_ model: String, send: (URLRequest) async throws -> String = WorkersAI.send) async throws {
    let system = "Translate Indonesian to Japanese. Return only the Japanese translation."
    let request: URLRequest
    switch self {
    case .cloud(let pair):
      request = try WorkersAI.request(pair, model: CloudModel(rawValue: model), system: system, input: "Halo")
    case .profile(var profile, let token):
      profile.model = model
      request = try profile.request(key: token, system: system, input: "Halo")
    }
    try Task.checkCancellation()
    _ = try await send(request)
    try Task.checkCancellation()
  }
}
