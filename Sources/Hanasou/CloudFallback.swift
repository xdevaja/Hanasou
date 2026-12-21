import Foundation

extension Options {
  var isCloud: Bool { provider != .ollama && selectedProfile?.isLocal != true }

  var configuredClouds: [Options] {
    var choices = [Options]()
    if cloudConfigured ?? (savedCloudModel != nil) {
      var cf = self
      cf.provider = .cloudflare
      cf.customID = nil
      choices.append(cf)
    }
    for profile in profiles ?? [] where profile.configured && !profile.isLocal
      && profile.kind != .cloudflare && profile.kind != .ollama {
      var choice = self
      choice.select(profile)
      choices.append(choice)
    }
    return choices.filter { $0.providerID != providerID }
  }

  var backupIDs: [String] {
    get { cloudBackups?[providerID] ?? [] }
    set {
      var chains = cloudBackups ?? [:]
      chains[providerID] = newValue
      cloudBackups = chains
    }
  }

  var cloudFallbackEnabled: Bool {
    get { isCloud && !backupIDs.isEmpty && disabledBackups?.contains(providerID) != true }
    set {
      var disabled = disabledBackups ?? []
      if newValue { disabled.remove(providerID) } else { disabled.insert(providerID) }
      disabledBackups = disabled
    }
  }

  var backupProviders: [Options] {
    guard isCloud else { return [] }
    let choices = configuredClouds
    var seen = Set([providerID])
    return backupIDs.compactMap { id in
      guard seen.insert(id).inserted else { return nil }
      return choices.first { $0.providerID == id }
    }
  }

  mutating func revokeBackups(_ id: String) {
    guard var chains = cloudBackups else { return }
    chains.removeValue(forKey: id)
    cloudBackups = chains.mapValues { $0.filter { $0 != id } }
    disabledBackups?.remove(id)
  }

  func translationRequest(_ input: String, system: String, keychain: CloudKeychain) throws -> URLRequest {
    if provider == .cloudflare {
      guard let pair = try keychain.load() else {
        throw Failure.message(ui("Open Translation → Provider → Configure to add Cloudflare credentials."))
      }
      return try WorkersAI.request(pair, model: cloudModel, system: system, input: input)
    }
    guard let profile = activeProfile else {
      throw Failure.message(ui("Configure the selected provider first."))
    }
    let key = try profile.keychain(in: keychain).key(for: profile.endpoint) ?? ""
    return try profile.request(key: key, system: system, input: input)
  }
}

extension Phrase {
  mutating func attribute(_ chosen: Options, primary: Options, reason: CloudInterruption?) {
    servedBy = chosen.provider
    if chosen.providerID != primary.providerID {
      fallbackFrom = primary.provider
      fallbackReason = reason
    }
  }
}
