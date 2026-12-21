import Foundation

func checkCompatibleProfiles(_ p: Preferences) {
  precondition(TranslationProvider.builtIns.count == 5)
  let original = p.o
  precondition(p.o.translationModelTitle == LocalModel.title(original.model))
  p.o.savedCloudModel = .qwen
  p.chooseProvider(TranslationProvider.cloudflare.rawValue)
  precondition(p.o.provider == .cloudflare && p.sheet == nil)
  precondition(p.o.translationModelTitle == CloudModel.qwen.title)
  p.chooseProvider("add")
  precondition(p.sheet == .profile && p.editingProvider?.kind == .custom)
  p.sheet = nil
  p.editingProvider = nil
  p.o = original
  for (kind, host, path) in [
    (
      TranslationProvider.gemini, "generativelanguage.googleapis.com",
      "/v1beta/openai/chat/completions"
    ),
    (.groq, "api.groq.com", "/openai/v1/chat/completions"),
    (.openRouter, "openrouter.ai", "/api/v1/chat/completions"),
  ] {
    var profile = ProviderProfile(kind)
    profile.model = kind.suggestion ?? "openrouter/free"
    precondition(profile.issue("") != nil)
    let req = try! profile.request(key: "test-fixture", system: "system", input: "Halo")
    precondition(req.url?.host == host && req.url?.path == path && req.httpMethod == "POST")
    precondition(req.value(forHTTPHeaderField: "Authorization") == "Bearer test-fixture")
  }
  p.chooseProvider(TranslationProvider.gemini.rawValue)
  precondition(p.editingProvider?.model == "gemini-3.1-flash-lite" && p.o == original)
  p.sheet = nil
  p.editingProvider = nil
  let gemini = try! ProviderProfile(.gemini).request(key: "fixture", system: "test", input: "Halo")
  let body = try! JSONSerialization.jsonObject(with: gemini.httpBody!) as! [String: Any]
  precondition(body["reasoning_effort"] as? String == "minimal" && gemini.timeoutInterval == 20)
  let privateResponse = Data(#"{"error":{"message":"private-fixture"}}"#.utf8)
  for (status, expected) in [(404, nil), (429, CloudInterruption.geminiLimit), (503, .geminiBusy)] {
    do {
      _ = try WorkersAI.completion(privateResponse, status: status, request: gemini)
      preconditionFailure("Gemini error accepted")
    } catch {
      precondition(!error.localizedDescription.contains("private-fixture"))
      precondition(CloudInterruption.classify(error) == expected)
      if status == 404 { precondition(error.localizedDescription.contains("another model")) }
    }
  }
  let pause = CloudPause()
  let now = Date()
  pause.record(.geminiLimit, at: now)
  precondition(pause.active(at: now) == .geminiLimit && pause.active(at: now.addingTimeInterval(60)) == nil)
  var custom = ProviderProfile(.custom)
  for t in ProviderTemplate.allCases where t != .custom {
    custom.apply(t)
    custom.model = "test-model"
    var settings = original
    custom.configured = true
    settings.profiles = [custom]
    settings.select(custom)
    precondition(settings.translationModelTitle == custom.model && settings.providerName == custom.name)
    let required = t != .studio && t != .llama
    precondition(custom.needsKey == required && custom.isLocal == !required)
    let req = try! custom.request(key: required ? "fixture" : "", system: "system", input: "Halo")
    precondition(req.url?.absoluteString == t.base + "/chat/completions")
    precondition(
      req.value(forHTTPHeaderField: "Authorization") == (required ? "Bearer fixture" : nil))
  }
  for url in [
    "http://example.org/v1", "http://localhost.example.org/v1", "https://user@host/v1",
    "https://api.test/v1?token=abc", "https://host/v1#fragment", "https://host/v1/chat/completions",
    "file:///tmp", "https://host/../chat", "http://127.0.0.1:1234@evil.example/v1",
  ] {
    custom.base = url
    precondition(custom.url == nil, "Invalid URL accepted")
  }
  custom.apply(.studio)
  custom.model = "example"
  precondition(custom.issue("key\nheader") != nil)
  var copy = ProviderProfile(.custom)
  copy.apply(.studio)
  copy.model = "example"
  precondition(copy.issue("", among: [custom]) != nil)
  print(
    "Passed five providers, compatible templates, old Cloudflare selection, endpoint and name validation"
  )
}

@MainActor func checkProfileRouting(_ root: CloudKeychain) async throws {
  let suite = "com.devaja.hanasou.test.profiles." + UUID().uuidString
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let p = Preferences(defaults: defaults)
  var profiles = [ProviderProfile]()
  defer { for profile in profiles { try? profile.keychain(in: root).remove() } }
  for kind in [TranslationProvider.gemini, .groq, .openRouter, .custom, .custom] {
    var profile = ProviderProfile(kind)
    let n = profiles.count
    if kind == .custom {
      profile.apply(n == 3 ? .studio : .deepSeek)
      profile.name = "Fixture " + String(n)
    }
    profile.model = "model-" + String(n)
    profiles.append(profile)
    try p.o.store(profile, key: n == 3 ? "" : "fixture-private-" + String(n), in: root)
  }
  let restored = Preferences(defaults: defaults)
  let json = String(decoding: try JSONEncoder().encode(restored.o), as: UTF8.self)
  precondition(!json.contains("fixture-private-") && restored.o.profiles?.count == 5)
  for (n, profile) in profiles.enumerated() {
    restored.chooseProvider(profile.id)
    let options = restored.o
    precondition(options.activeProfile?.model == profile.model && restored.sheet == nil)
    let result = try await Translation.translate(
      "Halo", options, keychain: root, local: { _, _, _ in fatalError("Unexpected fallback") },
      send: { req in
        precondition(req.url == profile.url)
        let auth = req.value(forHTTPHeaderField: "Authorization")
        precondition(auth == (n == 3 ? nil : "Bearer fixture-private-" + String(n)))
        let body = try JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
        precondition(body["model"] as? String == profile.model)
        precondition(
          body["messages"] as? [[String: String]] == [
            ["role": "system", "content": options.system()],
            ["role": "user", "content": options.message("Halo")],
          ])
        return try WorkersAI.decode(
          Data(#"{"choices":[{"finish_reason":"stop","message":{"content":"こんにちは"}}]}"#.utf8),
          status: 200, cloudflare: false)
      })
    precondition(result.roman == "konnichiwa")
    var backup = options
    backup.fallbackEnabled = true
    let fallback = try await Translation.translate(
      "Halo", backup, keychain: root, canFallback: { _ in true },
      local: { _, o, _ in
        precondition(o.provider == .ollama)
        return Phrase(source: "Halo", output: "fallback", language: "Japanese")
      }, send: { _ in throw URLError(.notConnectedToInternet) })
    precondition(fallback.output == "fallback")
  }
  func checkBlocked(_ options: Options) async throws {
    var blocked = options
    blocked.fallbackEnabled = true
    let pause = CloudPause()
    pause.record(.limited)
    for origin in [TranscriptOrigin.typed, .automatic] {
      do {
        _ = try await Translation.translate(
          "Halo", blocked, origin: origin, keychain: root, pause: pause,
          canFallback: { _ in fatalError("Probed a backup after forgetting credentials") },
          local: { _, _, _ in fatalError("Unexpected local translation") },
          send: { _ in fatalError("Unexpected remote translation") })
        preconditionFailure("Missing credentials ignored")
      } catch Failure.message(let message) {
        precondition(message == options.reconnectTitle)
      }
    }
  }
  for (index, profile) in profiles.enumerated() {
    try restored.o.store(profile, key: "fixture", in: root)
    restored.cloudPause.record(.limited)
    let title = restored.o.translationModelTitle
    try restored.o.remove(profile, delete: false, in: root)
    let reopened = Preferences(defaults: defaults).o
    let key = try profile.keychain(in: root).key(for: profile.endpoint)
    precondition(key == nil && reopened.providerID == profile.id && reopened.activeProfile == nil)
    precondition(reopened.translationModelTitle == title && reopened.providerName == profile.name)
    precondition(reopened.missingCredentials == (profile.needsKey ? .auth : .setupRequired))
    precondition(restored.cloudPause.active() == nil)
    try await checkBlocked(reopened)
    restored.configureProvider()
    precondition(restored.sheet == .profile && restored.editingProvider?.id == profile.id)
    precondition(restored.editingProvider?.model == profile.model)
    restored.sheet = nil
    try restored.o.store(profile, key: index == 3 ? "" : "replacement", in: root)
    precondition(restored.o.missingCredentials == nil && restored.o.activeProfile?.model == profile.model)
  }
  let pair = try root.load()!
  restored.o.provider = .cloudflare
  restored.o.cloudModel = .llama
  restored.o.cloudConfigured = true
  try restored.o.forgetCloudflare(in: root)
  let cloud = Preferences(defaults: defaults).o
  let removed = try root.load()
  precondition(removed == nil && cloud.provider == .cloudflare && cloud.cloudModel == .llama)
  precondition(cloud.missingCredentials == .cloudAuth)
  try await checkBlocked(cloud)
  try root.save(pair)
  restored.o.cloudConfigured = true
  precondition(restored.o.missingCredentials == nil)
  print("Passed credential removal, restart, blocked requests, paused fallback and reconnection")
  var last = profiles.last!
  last.name = "Renamed"
  try restored.o.store(last, key: "replacement", in: root)
  precondition(restored.o.profiles?.count == 5 && restored.o.providerName == "Renamed")
  do {
    _ = try last.keychain(in: root).key(for: "https://example.org")
    preconditionFailure("Key not bound to endpoint")
  } catch Failure.message {}
  try restored.o.remove(last, delete: true, in: root)
  let deleted = try last.keychain(in: root).key(for: last.endpoint)
  precondition(deleted == nil && restored.o.provider == .ollama && restored.o.profiles?.count == 4)
  try restored.o.remove(profiles[0], delete: false, in: root)
  restored.chooseProvider(profiles[0].id)
  precondition(restored.sheet == .profile && restored.editingProvider?.model == profiles[0].model)
  print(
    "Passed simulated chat, key isolation, optional auth, fallback, switching, edit, remove and deletion"
  )
}
