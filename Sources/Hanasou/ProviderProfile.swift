import Foundation

enum ProviderTemplate: String, CaseIterable {
  case custom = "Custom"
  case openAI = "OpenAI"
  case deepSeek = "DeepSeek"
  case studio = "LM Studio"
  case llama = "llama.cpp"
  case together = "Together AI"
  case fireworks = "Fireworks AI"

  var base: String {
    switch self {
    case .custom: return ""
    case .openAI: return "https://api.openai.com/v1"
    case .deepSeek: return "https://api.deepseek.com"
    case .studio: return "http://127.0.0.1:1234/v1"
    case .llama: return "http://127.0.0.1:9931/v1"
    case .together: return "https://api.together.ai/v1"
    case .fireworks: return "https://api.fireworks.ai/inference/v1"
    }
  }
  var keyPage: String? {
    switch self {
    case .openAI: return "https://platform.openai.com/api-keys"
    case .deepSeek: return "https://platform.deepseek.com/api_keys"
    case .together: return "https://api.together.ai/settings/api-keys"
    case .fireworks: return "https://fireworks.ai/account/api-keys"
    default: return nil
    }
  }
}

struct ProviderProfile: Codable, Identifiable, Equatable {
  let kind: TranslationProvider
  private let uuid: UUID
  var name: String
  var base: String
  var model = ""
  var configured = false
  var editorTitle: String { name.isEmpty ? ui("Add Provider") : name }
  var id: String { kind == .custom ? uuid.uuidString : kind.rawValue }
  var endpoint: String { kind == .custom ? base : kind.base }
  init(_ kind: TranslationProvider) {
    self.kind = kind
    uuid = UUID()
    name = kind == .custom ? "" : kind.rawValue
    base = kind.base
    if kind == .gemini { model = GeminiModels.recommended }
  }
  mutating func apply(_ template: ProviderTemplate) {
    guard kind == .custom else { return }
    name = template == .custom ? "" : template.rawValue
    base = template.base
    model = ""
  }
  var clean: Self {
    var p = self
    p.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    p.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
    p.base = base.trimmingCharacters(in: .whitespacesAndNewlines)
    while p.base.hasSuffix("/") { p.base.removeLast() }
    return p
  }
  var url: URL? {
    guard !endpoint.isEmpty, !endpoint.contains("\\"), !endpoint.contains("%"),
      !endpoint.contains(where: { $0.isWhitespace || $0.isNewline }),
      let c = URLComponents(string: endpoint), let host = c.host, !host.isEmpty,
      let scheme = c.scheme?.lowercased(), c.user == nil, c.password == nil,
      c.query == nil, c.fragment == nil, (1...65535).contains(c.port ?? 1),
      !c.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
      !c.path.lowercased().hasSuffix("/chat/completions"),
      scheme == "https"
        || (scheme == "http"
          && ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host.lowercased()))
    else { return nil }
    return c.url?.appendingPathComponent("chat/completions")
  }
  func issue(_ key: String, among profiles: [ProviderProfile] = []) -> String? {
    if kind == .ollama || kind == .cloudflare { return ui("Choose a compatible provider.") }
    if name.isEmpty { return ui("Enter a provider name.") }
    if kind == .custom
      && (TranslationProvider.allCases.map(\.rawValue) + ["Add Provider…"]
        + profiles.filter { $0.id != id }.map(\.name)).contains(where: {
          $0.caseInsensitiveCompare(name) == .orderedSame
        })
    {
      return ui("Choose a unique provider name.")
    }
    if url == nil {
      return
        ui("Use an HTTPS base URL without credentials, query, or /chat/completions. HTTP is allowed on localhost.")
    }
    if model.isEmpty || model.contains(where: { $0.isWhitespace }) {
      return ui("Enter a model ID without spaces.")
    }
    if needsKey && key.isEmpty { return ui("Enter your API key.") }
    if !key.utf8.allSatisfy({ (33...126).contains($0) }) {
      return ui("Check your API key for spaces or invalid characters.")
    }
    return nil
  }
  func keychain(in root: CloudKeychain = .shared) -> CloudKeychain {
    CloudKeychain(
      service: root.service + ".provider." + id,
      label: kind == .custom ? "Custom provider" : kind.rawValue)
  }
  func request(key: String, system: String, input: String) throws -> URLRequest {
    if let problem = issue(key) { throw Failure.message(problem) }
    guard let url else { throw Failure.message(ui("Invalid base URL.")) }
    var req = URLRequest(url: url, timeoutInterval: 20)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if !key.isEmpty { req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
    var body: [String: Any] = [
      "model": model, "stream": false,
      "messages": [["role": "system", "content": system], ["role": "user", "content": input]],
    ]
    switch kind {
    case .gemini:
      if model.hasPrefix("gemini-2.5-flash") {
        body["reasoning_effort"] = "none"
      } else if model.hasPrefix("gemini-3.1-flash-lite") || model.hasPrefix("gemini-3-flash") {
        body["reasoning_effort"] = "minimal"
      }
    case .groq:
      switch model {
      case "openai/gpt-oss-120b": body["reasoning_effort"] = "medium"
      case "openai/gpt-oss-20b": body["reasoning_effort"] = "low"
      case "qwen/qwen3.8-27b": body["reasoning_effort"] = "none"
      default: break
      }
    // OpenRouter can route to models that require reasoning. Leave effort to the endpoint.
    case .openRouter: break
    default: break
    }
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    return req
  }
}

extension Options {
  var providerID: String { provider == .custom ? (customID ?? "") : provider.rawValue }
  // Forgetting a key leaves the selection available for display and reconfiguration.
  var selectedProfile: ProviderProfile? {
    profiles?.first { $0.id == providerID && $0.kind == provider }
  }
  var activeProfile: ProviderProfile? {
    guard let profile = selectedProfile, profile.configured else { return nil }
    return profile
  }
  var providerName: String { selectedProfile?.name ?? provider.rawValue }
  var missingCredentials: ProviderState? {
    switch provider {
    case .ollama: return nil
    // Legacy Cloudflare settings can have a key without the configuration flag.
    case .cloudflare: return cloudConfigured == false ? .cloudAuth : nil
    default:
      guard activeProfile == nil else { return nil }
      return selectedProfile?.needsKey == false ? .setupRequired : .auth
    }
  }
  var reconnectTitle: String? {
    guard let missingCredentials else { return nil }
    switch missingCredentials {
    case .cloudAuth: return ui("Cloudflare needs an account ID and token.")
    case .setupRequired: return ui("Confirm your settings for ") + providerName + "."
    default: return providerName + ui(" needs an API key.")
    }
  }
  mutating func forgetCloudflare(in store: CloudKeychain) throws {
    try store.remove()
    revokeBackups(TranslationProvider.cloudflare.rawValue)
    cloudConfigured = false
  }
  var translationModelTitle: String {
    switch provider {
    case .ollama: return LocalModel.title(model)
    case .cloudflare: return cloudModel.title
    case .gemini: return selectedProfile.map { GeminiModels.title($0.model) } ?? ui("Setup required")
    default: return selectedProfile?.model ?? ui("Setup required")
    }
  }
  mutating func select(_ profile: ProviderProfile) {
    provider = profile.kind
    customID = profile.kind == .custom ? profile.id : nil
  }
  mutating func store(_ profile: ProviderProfile, key: String, in root: CloudKeychain = .shared)
    throws
  {
    var profile = profile.clean
    if let issue = profile.issue(key, among: profiles ?? []) { throw Failure.message(issue) }
    try profile.keychain(in: root).saveKey(key, for: profile.endpoint)
    var list = profiles ?? []
    profile.configured = true
    if let i = list.firstIndex(where: { $0.id == profile.id }) {
      list[i] = profile
    } else {
      list.append(profile)
    }
    profiles = list
    select(profile)
  }
  mutating func remove(_ profile: ProviderProfile, delete: Bool, in root: CloudKeychain = .shared)
    throws
  {
    try profile.keychain(in: root).remove()
    revokeBackups(profile.id)
    if delete && profile.kind == .custom {
      profiles?.removeAll { $0.id == profile.id }
    } else if let index = profiles?.firstIndex(where: { $0.id == profile.id }) {
      profiles?[index].configured = false
    }
    if delete && profile.kind == .custom && providerID == profile.id {
      provider = .ollama
      customID = nil
    }
  }
}

extension Preferences {
  func configureProvider() {
    guard sheet == nil, o.provider != .ollama else { return }
    if o.provider == .cloudflare {
      sheet = .cloud
    } else {
      edit(o.selectedProfile ?? ProviderProfile(o.provider))
    }
  }

  func edit(_ profile: ProviderProfile) {
    editingProvider = profile
    sheet = .profile
  }
  func chooseProvider(_ id: String) {
    if id == "add" {
      edit(ProviderProfile(.custom))
      return
    }
    if let profile = o.profiles?.first(where: { $0.id == id }) {
      if profile.configured { o.select(profile) } else { edit(profile) }
      return
    }
    guard let provider = TranslationProvider(rawValue: id) else { return }
    switch provider {
    case .ollama: o.provider = .ollama
    case .cloudflare:
      if o.cloudConfigured ?? (o.savedCloudModel != nil) {
        o.provider = .cloudflare
      } else {
        sheet = .cloud
      }
    case .custom: break
    default: edit(ProviderProfile(provider))
    }
  }
}
