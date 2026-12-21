import Foundation

struct Usage {
  var model: String?
  var input: Int?
  var output: Int?
  var dailyRemaining: Int?
  static func ollama(_ obj: [String: Any]) -> Self {
    Self(
      model: obj["model"] as? String, input: obj["prompt_eval_count"] as? Int,
      output: obj["eval_count"] as? Int)
  }
  static func chat(_ data: Data, _ response: HTTPURLResponse) -> Self {
    let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    let usage = obj?["usage"] as? [String: Any]
    let remaining =
      response.url?.host == "api.groq.com"
      ? response.value(forHTTPHeaderField: "x-ratelimit-remaining-requests").flatMap(Int.init) : nil
    return Self(
      model: obj?["model"] as? String, input: usage?["prompt_tokens"] as? Int,
      output: usage?["completion_tokens"] as? Int, dailyRemaining: remaining)
  }
  static func quota(_ data: Data) throws -> Int {
    let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    let info = obj?["data"] as? [String: Any]
    guard let limits = info?["free_model_daily_requests"] as? [String: Any] else {
      throw Failure.message(ui("Daily quota unavailable."))
    }
    if let remaining = limits["remaining"] as? Int { return max(remaining, 0) }
    guard let used = limits["used"] as? Int, let limit = limits["limit"] as? Int else {
      throw Failure.message(ui("Daily quota unavailable."))
    }
    return max(0, limit - used)
  }
  static func openRouterQuota(_ profile: ProviderProfile) async throws -> Int {
    guard profile.kind == .openRouter, let token = try profile.keychain().key(for: profile.endpoint)
    else { throw Failure.message(ui("Configure OpenRouter first.")) }
    var request = URLRequest(
      url: URL(string: TranslationProvider.openRouter.base + "/key")!, timeoutInterval: 10)
    request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    let (data, response) = try await WorkersAI.fetch(request)
    guard response.statusCode == 200 else {
      throw Failure.message(ui("Quota unavailable. Check OpenRouter."))
    }
    return try quota(data)
  }
}

struct ListedModel: Identifiable {
  let id: String
  let name: String
  let rates: [String: Double]
  var free: Bool {
    rates["prompt"] == 0 && rates["completion"] == 0 && rates.values.allSatisfy { $0 == 0 }
  }
  var price: String {
    if free { return ui("Free") }
    guard let a = rates["prompt"], let b = rates["completion"], a >= 0, b >= 0 else {
      return ui("Price unknown")
    }
    var label = String(format: ui("$%.4g in · $%.4g out / 1M tokens"), a * 1e6, b * 1e6)
    if let fee = rates["request"], fee > 0 { label += String(format: ui(" · $%.4g/request"), fee) }
    return label
  }
  func matches(_ query: String, onlyFree: Bool, provider: TranslationProvider = .openRouter) -> Bool
  {
    let eligible = provider == .openRouter ? free : provider.access(for: id) == .eligible
    return (!onlyFree || eligible)
      && (query.isEmpty || id.localizedCaseInsensitiveContains(query)
        || name.localizedCaseInsensitiveContains(query))
  }
}

enum GeminiModels {
  static let recommended = "gemini-3.1-flash-lite"
  static let alternative = "gemini-3.5-flash-lite"

  static func title(_ id: String) -> String {
    switch id {
    case recommended: return "Gemini 3.1 Flash-Lite"
    case alternative: return "Gemini 3.5 Flash-Lite"
    default: return id
    }
  }
}

// Public plan eligibility, independent of account access or success of a test request.
// Snapshot 2026-12-21. Keep unknown model IDs searchable outside the eligible filter.
extension TranslationProvider {
  private static let geminiFree: Set<String> = [
    GeminiModels.recommended, GeminiModels.alternative, "gemini-3-flash-preview",
    "gemini-3.6-flash", "gemini-3.8-flash", "gemini-4-hydrogen", "gemini-helium",
    "gemma-4-26b-a4b-it", "gemma-4-31b-it",
  ]
  private static let groqFree: Set<String> = [
    "openai/gpt-oss-120b", "openai/gpt-oss-20b", "qwen/qwen3.8-27b",
  ]

  func access(for id: String) -> CloudAccess {
    switch self {
    case .cloudflare: return CloudAccess.classify(id)
    case .groq: return Self.groqFree.contains(id) ? .eligible : .unknown
    case .gemini:
      if Self.geminiFree.contains(id) { return .eligible }
      if ["gemini-4-carbon", "gemini-4-neon", "gemini-3.1-pro-preview"].contains(id) {
        return .paid
      }
      return .unknown
    default: return .unknown
    }
  }

  var recommendationNote: String? {
    switch self {
    case .groq: return ui("Recommended for fast, accurate conversation")
    case .gemini: return ui("Recommended for casual Japanese")
    case .cloudflare: return ui("Recommended for longer conversations")
    default: return nil
    }
  }
}

enum CatalogSource {
  case cloud(CloudCredentials)
  case profile(ProviderProfile, String)
  var kind: TranslationProvider {
    switch self {
    case .cloud: return .cloudflare
    case .profile(let profile, _): return profile.kind
    }
  }
  var pricingNote: String {
    switch self {
    case .cloud: return CloudAccess.explanation
    case .profile(let profile, _):
      if profile.isLocal {
        return
          ui("Local server on this Mac. Check the server’s settings if it forwards requests to a cloud service.")
      }
      switch profile.kind {
      case .openRouter:
        return
          ui("Free means zero reported rates. Limits may apply. Prices are in USD. Unknown rates are excluded from the free filter.")
      case .gemini:
        return ui("Selected text models only. Check access and pricing in Google AI Studio.")
      case .groq:
        return ui("Your Groq plan sets your free limits. Check the Groq console for model rates.")
      default: return ui("Prices unknown. Check this provider’s rates and chat support before use.")
      }
    }
  }
  func request(page: Int = 1, cursor: String? = nil) throws -> URLRequest {
    var address: String
    var token: String
    var items = [URLQueryItem]()
    switch self {
    case .cloud(let pair):
      guard pair.valid else { throw Failure.message(ui("Enter a Cloudflare account ID and token.")) }
      address = "https://api.cloudflare.com/client/v4/accounts/\(pair.account)/ai/models/search"
      token = pair.token
      items = [
        URLQueryItem(name: "task", value: "Text Generation"),
        URLQueryItem(name: "page", value: String(page)),
        URLQueryItem(name: "per_page", value: "100"),
        URLQueryItem(name: "format", value: "openrouter"),
      ]
    case .profile(let profile, let key):
      guard profile.url != nil, [.gemini, .openRouter, .groq, .custom].contains(profile.kind) else {
        throw Failure.message(ui("Check the provider base URL."))
      }
      token = key
      if profile.kind == .gemini {
        address = "https://generativelanguage.googleapis.com/v1beta/models"
        items = [URLQueryItem(name: "pageSize", value: "100")]
        if let cursor { items.append(URLQueryItem(name: "pageToken", value: cursor)) }
      } else {
        address = profile.endpoint + "/models"
        if profile.kind == .openRouter { token = "" }
      }
    }
    guard !token.isEmpty || kind == .custom || kind == .openRouter,
      token.utf8.allSatisfy({ (33...126).contains($0) }), var parts = URLComponents(string: address)
    else { throw Failure.message(ui("Enter a valid API key first.")) }
    if !items.isEmpty { parts.queryItems = items }
    guard let url = parts.url else { throw Failure.message(ui("Invalid catalog URL.")) }
    var request = URLRequest(url: url, timeoutInterval: 15)
    if kind == .gemini {
      request.setValue(token, forHTTPHeaderField: "x-goog-api-key")
    } else if !token.isEmpty {
      request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    }
    return request
  }
  static func parse(_ data: Data, kind: TranslationProvider) throws -> (
    models: [ListedModel], next: String?, count: Int
  ) {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let rows = (json["data"] ?? json["models"] ?? json["result"]) as? [[String: Any]]
    else {
      throw Failure.message(ui("This provider did not return a model list. Enter a model ID manually."))
    }
    var models = [ListedModel]()
    for row in rows {
      guard row["active"] as? Bool != false, row["deprecated"] as? Bool != true else { continue }
      let name = row["name"] as? String ?? ""
      var id = row["id"] as? String ?? name
      if kind == .cloudflare {
        if name.hasPrefix("@") { id = name }
        // Marketplace feeds may omit the namespace on known Workers AI IDs.
        if !id.hasPrefix("@"), CloudAccess.classify("@cf/" + id) != .unknown { id = "@cf/" + id }
      }
      if kind == .gemini {
        guard (row["supportedGenerationMethods"] as? [String])?.contains("generateContent") == true
        else { continue }
        if id.hasPrefix("models/") { id = String(id.dropFirst(7)) }
        guard id.hasPrefix("gemini-") || id.hasPrefix("gemma-"),
          !["-image", "-decision-", "nano-banana", "-robotics", "-omni", "-live", "-music",
            "computer-use", "deep-research", "-customtools", "-audio", "native-audio"].contains(where: id.lowercased().contains)
        else { continue }
      }
      let lower = id.lowercased()
      if kind == .groq && (lower.contains("orpheus") || lower.contains("guard")) { continue }
      if kind == .cloudflare && [
        "@cf/cloudflare/clef", "@cf/cloudflare/clairic", "cloudflare/clef", "cloudflare/clairic",
      ].contains(where: lower.hasPrefix) { continue }
      if kind == .openRouter && lower.hasPrefix("scaledown/toolcall") { continue }
      guard !id.isEmpty, !id.contains(where: { $0.isWhitespace }),
        ![
          "embedding", "whisper-", "-tts", "-image-generation", "-transcribe", "-moderation",
          "-rerank", "-audio-preview", "-guard-",
        ].contains(where: lower.contains)
      else { continue }
      if let architecture = row["architecture"] as? [String: Any] {
        if let outputs = architecture["output_modalities"] as? [String], !outputs.contains("text") {
          continue
        }
        if let inputs = architecture["input_modalities"] as? [String], !inputs.contains("text") {
          continue
        }
      }
      let title =
        kind == .gemini ? (row["displayName"] as? String ?? id) : (name.isEmpty ? id : name)
      var rates = [String: Double]()
      if [.cloudflare, .openRouter].contains(kind), let pricing = row["pricing"] as? [String: Any] {
        for (k, v) in pricing where !(v is NSNull) {
          rates[k] = Double(String(describing: v)) ?? -1
        }
      }
      models.append(ListedModel(id: id, name: title, rates: rates))
    }
    return (models, json["nextPageToken"] as? String, rows.count)
  }
  func load(fetch: (URLRequest) async throws -> (Data, HTTPURLResponse) = WorkersAI.fetch)
    async throws -> [ListedModel]
  {
    var map = [String: ListedModel]()
    var cursor: String?
    for page in 1...25 {
      try Task.checkCancellation()
      let (data, response) = try await fetch(request(page: page, cursor: cursor))
      switch response.statusCode {
      case 200: break
      case 401, 403: throw Failure.message(ui("Check your credentials and model-list permissions."))
      case 429: throw Failure.message(ui("Catalog rate limit reached. Try again later."))
      default:
        throw Failure.message(
          ui("Catalog unavailable (HTTP %@). Enter a model ID manually.", response.statusCode))
      }
      let parsed = try Self.parse(data, kind: kind)
      let before = map.count
      for model in parsed.models { map[model.id] = model }
      if kind == .gemini, let next = parsed.next, !next.isEmpty, next != cursor {
        cursor = next
        continue
      }
      if kind == .cloudflare && parsed.count >= 100 && before != map.count { continue }
      break
    }
    let suggested = kind.suggestion
    return map.values.sorted {
      if ($0.id == suggested) != ($1.id == suggested) { return $0.id == suggested }
      return $0.name.localizedStandardCompare($1.name) == .orderedAscending
    }
  }
}
