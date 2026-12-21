import SwiftUI

// Workers AI text models from https://developers.cloudflare.com/workers-ai/platform/pricing/
// Snapshot 2026-12-21. New IDs stay unknown until checked against the billing restrictions.
enum CloudAccess: String {
  case eligible = "Free-tier eligible"
  case paid = "Paid billing required"
  case unknown = "Eligibility unknown"
  static let eligibleIDs: Set<String> = [
    "@cf/meta/llama-3.2-1b-instruct", "@cf/meta/llama-3.2-3b-instruct",
    "@cf/meta/llama-3.1-8b-instruct-fp8-fast", "@cf/meta/llama-3.2-11b-vision-instruct",
    "@cf/meta/llama-3.1-70b-instruct-fp8-fast", "@cf/meta/llama-3.3-70b-instruct-fp8-fast",
    "@cf/deepseek-ai/deepseek-r1-distill-qwen-32b", "@cf/mistral/mistral-7b-instruct-v0.1",
    "@cf/mistralai/mistral-small-3.1-24b-instruct", "@cf/meta/llama-3.1-8b-instruct",
    "@cf/meta/llama-3.1-8b-instruct-fp8", "@cf/meta/llama-3.1-8b-instruct-awq",
    "@cf/meta/llama-3-8b-instruct", "@cf/meta/llama-3-8b-instruct-awq",
    "@cf/meta/llama-2-7b-chat-fp16", "@cf/meta/llama-4-scout-17b-16e-instruct",
    "@cf/google/gemma-3-12b-it", "@cf/qwen/qwq-32b", "@cf/qwen/qwen2.5-coder-32b-instruct",
    "@cf/qwen/qwen3.8-27b", "@cf/openai/gpt-oss-120b", "@cf/openai/gpt-oss-20b",
    "@cf/aisingapore/gemma-sea-lion-v4-27b-it", "@cf/ibm-granite/granite-4.0-h-micro",
    "@cf/zai-org/glm-4.7-flash", "@cf/nvidia/nemotron-3-120b-a12b", "@cf/moonshotai/kimi-k2.5",
    "@cf/google/gemma-4-26b-a4b-it", "@cf/daily-co/phonellm-mini-alpha-2",
  ]
  static let paidIDs: Set<String> = [
    "@cf/moonshotai/kimi-k2.6", "@cf/moonshotai/kimi-k2.7-code", "@cf/zai-org/glm-5.2",
    "@cf/zai-org/glm-5.3", "@cf/zai-org/glm-5.3-flash", "@cf/deepseek-ai/deepseek-v4-flash-0731",
    "@cf/deepseek-ai/deepseek-v4.1-flash-1017", "@cf/deepseek-ai/deepseek-v4.1-flash-1214",
    "@cf/deepseek-ai/deepseek-v4-pro-0813", "@cf/thinkingmachines/inkling-2-small",
  ]
  static func classify(_ id: String) -> Self {
    let key = id.lowercased()
    if paidIDs.contains(key) { return .paid }
    return eligibleIDs.contains(key) ? .eligible : .unknown
  }
  var icon: String {
    switch self {
    case .eligible: return "checkmark.circle"
    case .paid: return "lock"
    case .unknown: return "questionmark.circle"
    }
  }
  var badge: some View {
    Label(ui(rawValue), systemImage: icon).font(.caption.weight(.medium)).foregroundStyle(
      self == .eligible ? Color.green : self == .paid ? .orange : .secondary)
  }
  static var explanation: String {
    ui("Workers Free includes 10,000 neurons daily across eligible models. Rates apply beyond the allowance on paid plans.")
  }
  static let pricing = URL(
    string: "https://developers.cloudflare.com/workers-ai/platform/pricing/")!
}

extension ProviderProfile {
  var isLocal: Bool {
    guard kind == .custom, let host = url?.host?.lowercased() else { return false }
    return ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host)
  }
  var needsKey: Bool {
    if kind != .custom { return true }
    return [ProviderTemplate.openAI, .deepSeek, .together, .fireworks].contains { item in
      URL(string: item.base)?.host == url?.host?.lowercased()
    }
  }
  var setup: String? {
    switch kind {
    case .gemini: return "https://ai.google.dev/gemini-api/docs/api-key"
    case .groq: return "https://console.groq.com/docs/quickstart"
    case .openRouter: return "https://openrouter.ai/docs/quickstart"
    case .custom:
      if isLocal && (url?.port == 1234 || name == "LM Studio") {
        return "https://lmstudio.ai/docs/developer/core/server"
      }
      if isLocal && ([9931, 8080].contains(url?.port ?? -1) || name == "llama.cpp") {
        return "https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md"
      }
      switch url?.host {
      case "api.openai.com": return "https://platform.openai.com/docs/quickstart"
      case "api.deepseek.com": return "https://api-docs.deepseek.com/"
      case "api.together.ai": return "https://docs.together.ai/docs/openai-api-compatibility"
      case "api.fireworks.ai": return "https://docs.fireworks.ai/tools-sdks/openai-compatibility"
      default: return nil
      }
    default: return nil
    }
  }
}

enum ProviderState: String, Codable {
  case previous = "Previously connected"
  case limited = "Rate limited"
  case daily = "Quota exhausted"
  case invalid = "Invalid credentials or permissions"
  case missingModel = "Model unavailable"
  case retry = "Ready to retry"
  case connected = "Connected"
  case unchecked = "Not tested"
  case unavailable = "Connection failed"
  case checking = "Checking…"
  case auth = "API key required"
  case cloudAuth = "Account ID and token required"
  case setupRequired = "Setup required"
  case empty = "Connected · No models"
  var color: Color {
    switch self {
    case .connected: return .green
    case .unavailable, .invalid, .missingModel: return .red
    case .auth, .cloudAuth, .setupRequired, .empty, .limited, .daily: return .orange
    default: return .secondary
    }
  }
  var badge: some View {
    HStack(spacing: 5) {
      Circle().fill(color).frame(width: 8, height: 8)
      Text(ui(rawValue)).foregroundStyle(.secondary)
    }.font(.callout).help(
      self == .auth || self == .cloudAuth || self == .setupRequired
        ? ui("Open Configure to reconnect.") : ui("Last connection test or translation for this model"))
  }
}

// Probe only the loopback endpoint being configured. No secret, prompt or audio is attached.
enum LocalServerProbe {
  static func request(_ profile: ProviderProfile) -> URLRequest? {
    guard profile.isLocal, let url = URL(string: profile.endpoint + "/models") else { return nil }
    return URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2)
  }
  static func check(
    _ profile: ProviderProfile,
    fetch: (URLRequest) async throws -> (Data, HTTPURLResponse) = WorkersAI.fetch
  ) async -> ProviderState {
    guard let req = request(profile) else { return .unchecked }
    do {
      let (data, response) = try await fetch(req)
      if [401, 403].contains(response.statusCode) { return .auth }
      guard response.statusCode == 200,
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
        let models = json["data"] as? [[String: Any]],
        models.allSatisfy({ $0["id"] as? String != nil })
      else { return .unavailable }
      return models.isEmpty ? .empty : .connected
    } catch { return .unavailable }
  }
}

struct ServerIndicator: View {
  let profile: ProviderProfile
  @EditorState private var state = ProviderState.checking
  @EditorState private var attempt = 0
  var body: some View {
    HStack {
      state.badge
      Spacer()
      Button(ui("Recheck")) { attempt += 1 }.disabled(state == .checking)
    }.task(id: "\(profile.endpoint)|\(attempt)") {
      state = .checking
      do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
      let answer = await LocalServerProbe.check(profile)
      if !Task.isCancelled { state = answer }
    }
  }
}
