import Foundation

@MainActor func checkCloudFallback(_ store: CloudKeychain) async throws {
  let suite = "Hanasou.CloudRouting." + UUID().uuidString
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let p = Preferences(defaults: defaults)
  let gem = ProviderProfile(.gemini)
  var groq = ProviderProfile(.groq)
  groq.model = "fixture-chat"
  let cf = TranslationProvider.cloudflare.rawValue
  defer {
    try? gem.keychain(in: store).remove()
    try? groq.keychain(in: store).remove()
  }
  p.o.cloudConfigured = true
  try p.o.store(groq, key: "fake-groq", in: store)
  let groqKey = p.o.modelKey
  try p.o.store(gem, key: "fake-gemini", in: store)
  let gemKey = p.o.modelKey
  precondition(!p.o.cloudFallbackEnabled && !p.o.fallbackEnabled)
  p.health.record(.connected, for: gemKey)
  p.chooseProvider(groq.id)
  precondition(p.providerState == .unchecked)
  p.chooseProvider(gem.id)
  precondition(p.providerState == .connected)
  let source = CatalogSource.profile(gem, "fake-gemini")
  try await source.test("another-model") { request in
    let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
    let messages = body["messages"] as! [[String: String]]
    precondition(body["model"] as? String == "another-model" && messages.last?["content"] == "Halo")
    return "こんにちは"
  }
  p.health.record(.invalid, for: source.key("another-model"))
  precondition(p.providerState == .connected && p.o.modelKey == gemKey)
  p.o.backupIDs = [gem.id, "missing", groq.id, groq.id, cf]
  let restored = Preferences(defaults: defaults)
  precondition(restored.providerState == .connected && restored.o.cloudFallbackEnabled)
  precondition(restored.o.backupProviders.map(\.providerID) == [groq.id, cf])
  precondition(restored.health.state(gemKey, at: Date().addingTimeInterval(86401)) == .previous)
  let options = restored.o
  let health = restored.health
  var hosts = [String]()
  let receipt = try await Translation.request(
    "Halo", options, origin: .typed, keychain: store, pause: nil, health: health,
    canFallback: { _ in fatalError("Local fallback disabled") },
    onFallback: { _ in fatalError("Unexpected Ollama") },
    local: { _, _, _ in fatalError("Unexpected local request") }, remote: { request in
      hosts.append(request.url!.host!)
      precondition(request.timeoutInterval == 4)
      let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
      let messages = body["messages"] as! [[String: String]]
      precondition(messages.first?["content"] == options.system(.typed))
      precondition(messages.last?["content"] == options.message("Halo"))
      if hosts.count == 1 {
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fake-gemini")
        throw CloudInterruption.geminiLimit
      }
      precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fake-groq")
      return WorkersAI.Completion(text: "こんにちは", model: "served-model")
    })
  precondition(hosts == ["generativelanguage.googleapis.com", "api.groq.com"])
  let result = receipt.phrase
  precondition(result.servedBy == .groq && result.fallbackFrom == .gemini && result.fallbackLabel != nil)
  let row = receipt.example(result, options: options)
  precondition(row.translation?.source?.provider == .groq && row.translation?.source?.fallbackFrom == .gemini)
  precondition(row.translation?.source?.requestedModel == groq.model)
  precondition(health.state(gemKey) == .limited && health.state(groqKey) == .connected)
  precondition(ProviderHealth(defaults).cooldown(gemKey) != nil)
  precondition(health.state(gemKey, at: Date().addingTimeInterval(61)) == .retry)
  hosts = []
  let third = try await Translation.translate("Halo", options, keychain: store, health: health,
    send: { request in
      hosts.append(request.url!.host!)
      if hosts.count == 1 { throw CloudInterruption.server }
      return "こんにちは"
    })
  precondition(hosts == ["api.groq.com", "api.cloudflare.com"] && third.servedBy == .cloudflare)
  precondition(restored.o == options && restored.providerState == .limited)
  health.record(.connected, for: gemKey)
  var backup = options
  backup.fallbackEnabled = true
  hosts = []
  let local = try await Translation.translate("Halo", backup, keychain: store, health: health,
    canFallback: { _ in true }, local: { _, _, _ in Phrase(source: "Halo", output: "やあ", language: "Japanese") },
    send: { request in hosts.append(request.url!.host!); throw URLError(.notConnectedToInternet) })
  precondition(hosts.count == 1 && local.servedBy == .ollama && local.fallbackFrom == .gemini)
  for status in [400, 401, 402, 403, 404, -1] {
    var attempts = 0
    do {
      _ = try await Translation.translate("Halo", backup, keychain: store, health: health,
        canFallback: { _ in true }, local: { _, _, _ in fatalError("Unexpected retry") },
        send: { request in
          attempts += 1
          if status == -1 { throw CancellationError() }
          return try WorkersAI.completion(Data(), status: status, request: request).text
        })
      preconditionFailure()
    } catch {
      precondition(attempts == 1)
      if status == 401 { precondition(health.state(gemKey) == .invalid) }
      if status == 404 || status == -1 { precondition(health.state(gemKey) == .missingModel) }
    }
  }
  backup.cloudFallbackEnabled = false
  precondition(!backup.cloudFallbackEnabled && backup.backupIDs == options.backupIDs)
  backup.provider = .ollama
  backup.backupIDs = [gem.id]
  precondition(!backup.cloudFallbackEnabled && backup.backupProviders.isEmpty)
  backup = options
  backup.revokeBackups(groq.id)
  precondition(backup.backupProviders.map(\.providerID) == [cf])
  let cloudKey = ModelKey(cf, "", CloudModel.qwen.rawValue)
  let alternate = ModelKey(cf, "", CloudModel.llama.rawValue)
  health.record(.daily, for: cloudKey)
  precondition(ProviderHealth(defaults).state(alternate) == .daily)
  health.record(.connected, for: alternate)
  precondition(ProviderHealth(defaults).cooldown(cloudKey) == nil)
  var ordered = options
  ordered.backupIDs = [cf, groq.id]
  hosts = []
  let reordered = try await Translation.translate("Halo", ordered, keychain: store, health: health,
    send: { request in
      hosts.append(request.url!.host!)
      if hosts.count == 1 { throw CloudInterruption.timeout }
      return "こんにちは"
    })
  precondition(hosts == ["generativelanguage.googleapis.com", "api.cloudflare.com"])
  precondition(reordered.servedBy == .cloudflare && reordered.fallbackFrom == .gemini)
  let staged = ProviderHealth()
  staged.record(.connected, for: gemKey)
  health.replace(gem.id, with: staged)
  precondition(health.state(gemKey) == .connected && health.state(source.key("another-model")) == .unchecked)
  health.replace(gem.id)
  precondition(ProviderHealth(defaults).state(gemKey) == .unchecked)
  precondition(health.state(groqKey) == .unavailable)
  print("Passed model testing, persistent status, ordered cloud fallback, attribution, offline and terminal errors")
}
