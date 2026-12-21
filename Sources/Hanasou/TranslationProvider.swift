import Foundation
import Security

enum TranslationProvider: String, Codable, CaseIterable {
  case ollama = "Ollama (Local)"
  case cloudflare = "Cloudflare Workers AI"
  case gemini = "Google Gemini"
  case groq = "Groq"
  case openRouter = "OpenRouter"
  case custom = "Custom"

  static var builtIns: [Self] { allCases.filter { $0 != .custom } }
  var base: String {
    switch self {
    case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
    case .groq: return "https://api.groq.com/openai/v1"
    case .openRouter: return "https://openrouter.ai/api/v1"
    default: return ""
    }
  }
  var keyPage: String? {
    switch self {
    case .gemini: return "https://aistudio.google.com/apikey"
    case .groq: return "https://console.groq.com/keys"
    case .openRouter: return "https://openrouter.ai/settings/keys"
    default: return nil
    }
  }
  var suggestion: String? {
    switch self {
    case .gemini: return GeminiModels.recommended
    case .groq: return "openai/gpt-oss-120b"
    case .cloudflare: return CloudModel.recommended.rawValue
    default: return nil
    }
  }
}

struct CloudModel: RawRepresentable, Codable, Hashable {
  let rawValue: String
  static let qwen = Self(rawValue: "@cf/qwen/qwen3.8-27b")
  static let llama = Self(rawValue: "@cf/meta/llama-3.3-70b-instruct-fp8-fast")
  static let recommended = Self(rawValue: "@cf/openai/gpt-oss-120b")
  static let smallOSS = Self(rawValue: "@cf/openai/gpt-oss-20b")
  static let allCases = [recommended, smallOSS, qwen, llama]
  var title: String {
    switch self {
    case .recommended: return "GPT-OSS 120B"
    case .smallOSS: return "GPT-OSS 20B"
    case .qwen: return "Qwen3.8 27B"
    case .llama: return "Llama 3.3 70B Fast"
    default: return rawValue
    }
  }
  var valid: Bool { !rawValue.isEmpty && !rawValue.contains(where: { $0.isWhitespace }) }
}

extension Options {
  var provider: TranslationProvider {
    get { savedProvider ?? .ollama }
    set { savedProvider = newValue }
  }
  var cloudModel: CloudModel {
    get { savedCloudModel ?? .qwen }
    set { savedCloudModel = newValue }
  }
  static let timeoutChoices = [2, 4, 6, 10, 15]
  var fallbackSeconds: Int {
    get { savedTimeout.flatMap { Self.timeoutChoices.contains($0) ? $0 : nil } ?? 4 }
    set { savedTimeout = newValue }
  }
  var fallbackEnabled: Bool {
    get { savedFallback ?? false }
    set { savedFallback = newValue }
  }
  var usesOllama: Bool { provider == .ollama || fallbackEnabled }
  // Only the unedited built-ins promise a bare translation. Keep custom formats intact.
  func translationOutput(_ raw: String) throws -> String {
    guard target == "Japanese", prompt == presets.current.factory?.text else {
      return raw
    }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let body = trimmed.replacingOccurrences(
      of: #"(?i)^(?:JA|Japanese|日本語訳|翻訳結果|Translation|Japanese translation)\s*[:：]\s*"#,
      with: "", options: .regularExpression)
    let output = body.replacingOccurrences(
      of: #"(?is)\n[ \t]*(?:Romaji|Explanation|Pronunciation|ローマ字|解説)\s*[:：].*$"#,
      with: "", options: .regularExpression
    ).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !output.isEmpty else { throw Failure.translation }
    return output
  }

  var translationLabel: String {
    switch provider {
    case .ollama: return LocalModel.title(model)
    case .cloudflare: return "Cloudflare · " + cloudModel.title
    default: return selectedProfile.map { $0.name + " · " + $0.model } ?? ui("Configure provider")
    }
  }
}

struct CloudCredentials: Codable, Equatable {
  var account = ""
  var token = ""
  var valid: Bool {
    account.utf8.count == 32 && account.allSatisfy(\.isHexDigit)
      && !token.isEmpty && token.utf8.allSatisfy { (33...126).contains($0) }
  }
}

struct CloudKeychain {
  static let shared = CloudKeychain(service: AppIdentity.identifier)
  let service: String
  var label = "Cloudflare Workers AI"
  private var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
      kSecAttrAccount as String: service == Self.shared.service ? "Workers AI" : "Translation",
    ]
  }
  private func readData() throws -> Data? {
    var q = query
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = result as? Data else {
      throw Failure.message(ui("Cannot read credentials. Check Keychain access."))
    }
    return data
  }
  func load() throws -> CloudCredentials? {
    guard let data = try readData() else { return nil }
    guard let pair = try? JSONDecoder().decode(CloudCredentials.self, from: data), pair.valid else {
      throw Failure.message(ui("Check Cloudflare credentials in Translation → Provider."))
    }
    return pair
  }
  func save(_ pair: CloudCredentials) throws {
    guard pair.valid else { throw Failure.message(ui("Check your account ID and token.")) }
    try writeData(JSONEncoder().encode(pair))
  }
  private struct BoundKey: Codable {
    let endpoint: String
    let token: String
  }
  func key(for endpoint: String) throws -> String? {
    guard let data = try readData() else { return nil }
    guard let saved = try? JSONDecoder().decode(BoundKey.self, from: data),
      saved.endpoint == endpoint
    else {
      throw Failure.message(
        ui("The saved key belongs to a different endpoint. Re-enter it in Configure."))
    }
    return saved.token
  }
  func saveKey(_ key: String, for endpoint: String) throws {
    if key.isEmpty {
      try remove()
      return
    }
    try writeData(JSONEncoder().encode(BoundKey(endpoint: endpoint, token: key)))
  }
  private func writeData(_ data: Data) throws {
    let fields = [kSecValueData as String: data]
    var status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
    if status == errSecItemNotFound {
      var q = query
      q[kSecAttrLabel as String] = "Hanasou! · " + label
      q[kSecValueData as String] = data
      status = SecItemAdd(q as CFDictionary, nil)
    }
    guard status == errSecSuccess else {
      throw Failure.message(ui("Could not save to Keychain. Check access and try again."))
    }
  }
  func remove() throws {
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw Failure.message(ui("Could not remove credentials. Check Keychain access."))
    }
  }
}

private final class NoCloudRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
}

enum CloudInterruption: String, LocalizedError, Codable {
  case transport = "Couldn’t reach provider"
  case network = "Network unavailable"
  case timeout = "Provider timed out"
  case daily = "Daily quota reached"
  case limited = "Provider limit reached"
  case server = "Provider unavailable"
  case geminiLimit = "Gemini quota or rate limit reached"
  case geminiBusy = "Gemini is temporarily busy"

  var errorDescription: String? {
    switch self {
    case .geminiLimit: return ui(rawValue) + ui(". Check your limits in Google AI Studio.")
    case .geminiBusy: return ui(rawValue) + ui(". Try again shortly or choose another model.")
    default: return ui(rawValue) + ui(". Try later or select Ollama.")
    }
  }

  static func classify(_ error: Error) -> Self? {
    if let interruption = error as? Self { return interruption }
    guard let urlError = error as? URLError else { return nil }
    switch urlError.code {
    case .timedOut: return .timeout
    case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: return .network
    case .cannotFindHost, .cannotConnectToHost, .networkConnectionLost, .dnsLookupFailed: return .transport
    default: return nil
    }
  }
}

// ProviderHealth restores pauses from recorded timestamps without changing the selected provider.
final class CloudPause {
  private var reason: CloudInterruption?
  private var until = Date.distantPast
  func clear() {
    reason = nil
    until = .distantPast
  }
  func active(at now: Date = Date()) -> CloudInterruption? { now < until ? reason : nil }
  func record(_ issue: CloudInterruption, at now: Date = Date()) {
    guard active(at: now) != .daily else { return }
    switch issue {
    case .daily:
      var utc = Calendar(identifier: .gregorian)
      utc.timeZone = TimeZone(secondsFromGMT: 0)!
      until = utc.startOfDay(for: now).addingTimeInterval(86400)
    case .limited, .geminiLimit: until = now.addingTimeInterval(60)
    default: return
    }
    reason = issue
  }
}

enum WorkersAI {
  static func request(_ pair: CloudCredentials, model: CloudModel, system: String, input: String)
    throws -> URLRequest
  {
    guard model.valid else { throw Failure.message(ui("Enter a model ID.")) }
    guard pair.valid,
      let url = URL(
        string:
          "https://api.cloudflare.com/client/v4/accounts/\(pair.account)/ai/v1/chat/completions")
    else {
      throw Failure.message(ui("Check your Cloudflare account ID and token."))
    }
    var req = URLRequest(url: url, timeoutInterval: 20)
    req.httpMethod = "POST"
    req.setValue("Bearer " + pair.token, forHTTPHeaderField: "Authorization")
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    var body: [String: Any] = [
      "model": model.rawValue, "stream": false, "temperature": 0.2,
      "messages": [["role": "system", "content": system], ["role": "user", "content": input]],
    ]
    switch model {
    case .recommended, .smallOSS:
      // Workers AI can use its entire default completion budget for reasoning.
      body.removeValue(forKey: "temperature")
      body["reasoning_effort"] = "low"
      body["max_completion_tokens"] = 1024
    case .qwen:
      body["reasoning_effort"] = "low"
      body["max_completion_tokens"] = 1024
    case .llama: body["max_tokens"] = 384
    default: body.removeValue(forKey: "temperature")
    }
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    return req
  }

  static func decode(_ data: Data, status: Int, cloudflare: Bool = true) throws -> String {
    try parse(data, status: status, cloudflare: cloudflare).text
  }

  private static func parse(_ data: Data, status: Int, cloudflare: Bool) throws -> Completion {
    switch status {
    case 200..<300: break
    case 401, 403:
      if !cloudflare {
        throw ProviderFailure(state: .invalid, message: ui("Check the API key and model permissions in Configure."))
      }
      throw ProviderFailure(state: .invalid, message: ui("Check the Cloudflare account ID, token and Workers AI permissions."))
    case 408: throw CloudInterruption.timeout
    case 402, 429:
      let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      let errors = body?["errors"] as? [[String: Any]] ?? []
      let single = body?["error"] as? [String: Any] ?? [:]
      let daily = (errors + [single]).contains { entry in
        entry["code"] as? Int == 3036 || entry["code"] as? String == "3036"
      }
      if cloudflare && daily { throw CloudInterruption.daily }
      if status == 402 { throw Failure.message(ui("Check billing with your provider.")) }
      throw CloudInterruption.limited
    case 404:
      throw ProviderFailure(state: .missingModel, message: ui("Model or endpoint unavailable. Check the model ID and base URL."))
    case 500...599: throw CloudInterruption.server
    default:
      throw Failure.message(
        ui("Provider rejected the request (HTTP %@). Check configuration.", status))
    }
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let choice = (obj["choices"] as? [[String: Any]])?.first,
      choice["finish_reason"] as? String == "stop",
      let message = choice["message"] as? [String: Any],
      let content = message["content"] as? String
    else {
      throw Failure.message(
        ui("Provider returned no complete translation. Try a shorter phrase or another model."))
    }
    let output = content.replacingOccurrences(
      of: #"(?is)<(think|thought|reasoning)\b[^>]*>.*?</\1\s*>"#, with: "", options: .regularExpression
    ).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !output.isEmpty,
      output.range(of: #"(?i)</?(think|thought|reasoning)\b"#, options: .regularExpression) == nil
    else {
      throw Failure.message(ui("No usable translation. Try another model."))
    }
    return Completion(text: output, model: TranslationSource.modelID(obj["model"] as? String))
  }

  struct Completion {
    let text: String
    let model: String?
  }

  static func completion(_ data: Data, status: Int, request: URLRequest) throws -> Completion {
    if request.url?.host == "generativelanguage.googleapis.com" {
      switch status {
      case 404:
        throw ProviderFailure(state: .missingModel, message: ui("This Gemini model is unavailable for your project. Choose another model."))
      case 429: throw CloudInterruption.geminiLimit
      case 503: throw CloudInterruption.geminiBusy
      default: break
      }
    }
    let result = try parse(
      data, status: status, cloudflare: request.url?.host == "api.cloudflare.com")
    // A service can echo a credential or an account path component instead of a model ID.
    guard let model = result.model else { return result }
    let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
    if auth.hasSuffix(" " + model) || request.url?.pathComponents.contains(model) == true {
      return Completion(text: result.text, model: nil)
    }
    return result
  }

  static func complete(_ req: URLRequest) async throws -> Completion {
    let (data, response) = try await fetch(req)
    return try completion(data, status: response.statusCode, request: req)
  }

  static func send(_ req: URLRequest) async throws -> String {
    try await chat(req).0
  }
  static func chat(_ req: URLRequest) async throws -> (String, Usage) {
    let (data, response) = try await fetch(req)
    let text = try completion(data, status: response.statusCode, request: req).text
    return (text, Usage.chat(data, response))
  }
  static func fetch(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    configuration.timeoutIntervalForResource = req.timeoutInterval
    let session = URLSession(
      configuration: configuration, delegate: NoCloudRedirect(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    do {
      let (data, response) = try await session.data(for: req)
      guard let http = response as? HTTPURLResponse else {
        throw Failure.message(ui("Invalid HTTP response."))
      }
      return (data, http)
    } catch let e as URLError {
      if e.code == .cancelled { throw CancellationError() }
      if let issue = CloudInterruption.classify(e) { throw issue }
      throw Failure.message(ui("Connection failed. Check the provider URL and network."))
    }
  }

  static func test(_ pair: CloudCredentials, model: CloudModel) async throws {
    let req = try request(
      pair, model: model,
      system: "Translate Indonesian to Japanese. Return only the Japanese translation.",
      input: "Halo")
    _ = try await send(req)
  }
}

enum Translation {
  typealias FallbackProbe = (String) async -> Bool

  @MainActor static func translate(
    _ text: String, _ o: Options, origin: TranscriptOrigin = .automatic,
    keychain: CloudKeychain = .shared,
    pause: CloudPause? = nil, health: ProviderHealth? = nil,
    onCloud: (Options) -> Void = { _ in }, served: (Options) -> Void = { _ in },
    canFallback: FallbackProbe = LocalAPI.probe.canTranslate,
    resolvedSystem: (String) -> Void = { _ in },
    onFallback: (CloudInterruption) -> Void = { _ in },
    local: (String, Options, String) async throws -> Phrase = Ollama.translate,
    send: (URLRequest) async throws -> String = WorkersAI.send
  ) async throws -> Phrase {
    try Task.checkCancellation()
    let system = o.system(origin)
    resolvedSystem(system)
    if o.provider == .ollama {
      var result = try await local(text, o, system)
      try Task.checkCancellation()
      result.attribute(o, primary: o, reason: nil)
      return result
    }
    if let message = o.reconnectTitle { throw Failure.message(message) }
    let revision = health?.revision
    let chain = [o] + (o.cloudFallbackEnabled ? o.backupProviders : [])
    let ready = o.fallbackEnabled ? await canFallback(o.model) : false
    try Task.checkCancellation()
    if health == nil && !ready { pause?.clear() }
    let input = o.message(text)
    var first: CloudInterruption?
    var last: CloudInterruption?
    for (index, route) in chain.enumerated() {
      try Task.checkCancellation()
      guard health?.revision == revision else { throw Failure.message(ui("Provider settings changed. Try again.")) }
      let key = route.modelKey
      let cooling = health?.cooldown(key) ?? (index == 0 && ready ? pause?.active() : nil)
      if let cooling {
        first = first ?? cooling
        last = cooling
        continue
      }
      do {
        var req = try route.translationRequest(input, system: system, keychain: keychain)
        if ready || chain.count > 1 { req.timeoutInterval = TimeInterval(o.fallbackSeconds) }
        if index > 0 { onCloud(route) }
        try Task.checkCancellation()
        let output = try await send(req)
        try Task.checkCancellation()
        var result = Phrase(source: text, output: try o.translationOutput(output), language: o.target)
        result.attribute(route, primary: o, reason: first)
        if health?.revision == revision { health?.record(.connected, for: key) }
        served(route)
        return result
      } catch {
        try Task.checkCancellation()
        if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
        if health?.revision == revision { health?.record(.failure(error), for: key) }
        guard let issue = CloudInterruption.classify(error) else { throw error }
        first = first ?? issue
        last = issue
        if issue == .network { break }
      }
    }
    guard let issue = last else { throw Failure.translation }
    guard ready else { throw issue }
    let stillReady = await canFallback(o.model)
    try Task.checkCancellation()
    guard stillReady else {
      if health == nil { pause?.clear() }
      throw issue
    }
    onFallback(issue)
    var backup = o
    backup.provider = .ollama
    do {
      var result = try await local(text, backup, system)
      try Task.checkCancellation()
      result.attribute(backup, primary: o, reason: first)
      if health == nil && pause?.active() == nil { pause?.record(issue) }
      return result
    } catch {
      if health == nil { pause?.clear() }
      if Task.isCancelled || error is CancellationError { throw CancellationError() }
      throw Failure.message(
        ui(issue.rawValue) + ui(". Ollama fallback failed. ") + error.localizedDescription)
    }
  }
}

extension Translation {
  typealias LocalRequest = (String, Options, String) async throws -> (
    phrase: Phrase, raw: String, seconds: [String: Double], digest: String, reportedModel: String?
  )
  struct Receipt {
    let phrase: Phrase
    let raw, digest, reportedModel, system: String?
    let origin: TranscriptOrigin
    let deliveredOptions: Options?

    func example(_ final: Phrase, options: Options) -> Example {
      Example.make(
        final, options: deliveredOptions ?? options, localDigest: digest, raw: raw,
        system: system, match: .unknown, verified: false, reportedModel: reportedModel,
        origin: origin)
    }
  }

  // Capture the successful response on the same request, including local fallback.
  @MainActor static func request(
    _ text: String, _ options: Options, origin: TranscriptOrigin,
    keychain: CloudKeychain, pause: CloudPause?, timing: VoiceTiming? = nil,
    health: ProviderHealth? = nil, onCloud: (Options) -> Void = { _ in },
    canFallback: FallbackProbe,
    onFallback: (CloudInterruption) -> Void,
    local: LocalRequest, remote: (URLRequest) async throws -> WorkersAI.Completion
  ) async throws -> Receipt {
    var raw: String?
    var digest: String?
    var reportedModel: String?
    var resolvedPrompt: String?
    var deliveredOptions: Options?
    let result = try await Translation.translate(
      text, options, origin: origin, keychain: keychain, pause: pause, health: health,
      onCloud: onCloud, served: { deliveredOptions = $0 }, canFallback: canFallback,
      resolvedSystem: { resolvedPrompt = $0 },
      onFallback: onFallback,
      local: { input, options, system in
        timing?.localCalls += 1
        let response = try await local(input, options, system)
        timing?.seconds.merge(response.seconds) { _, new in new }
        digest = response.digest
        reportedModel = response.reportedModel
        raw = response.raw
        return response.phrase
      },
      send: { request in
        let response = try await remote(request)
        reportedModel = response.model
        raw = response.text
        return response.text
      })
    return Receipt(
      phrase: result, raw: raw, digest: digest, reportedModel: reportedModel,
      system: resolvedPrompt, origin: origin, deliveredOptions: deliveredOptions)
  }
}
