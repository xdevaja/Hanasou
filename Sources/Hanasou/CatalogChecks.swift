import Foundation

func checkCatalogSettings(_ p: Preferences) {
  let snapshot = Data(
    #"""
    {"data":[
      {"id":"@cf/qwen/qwen3.8-27b","pricing":{"prompt":"0.00000045","completion":"0.0000032"}},
      {"id":"meta/llama-3.3-70b-instruct-fp8-fast"},
      {"id":"@cf/zai-org/glm-5.3","pricing":{"prompt":"0","completion":"0"}},
      {"id":"@cf/unverified/model","pricing":{"prompt":"0","completion":"0"}}
    ]}
    """#.utf8)
  let list = try! CatalogSource.parse(snapshot, kind: .cloudflare).models
  precondition(list.count == 4 && CloudAccess.eligibleIDs.isDisjoint(with: CloudAccess.paidIDs))
  precondition(
    list.filter { $0.matches("", onlyFree: true, provider: .cloudflare) }.map(\.id)
      == [CloudModel.qwen.rawValue, CloudModel.llama.rawValue])
  precondition(list.filter { $0.matches("QWEN", onlyFree: true, provider: .cloudflare) }.count == 1)
  precondition(
    CloudAccess.classify(list[2].id) == .paid && CloudAccess.classify(list[3].id) == .unknown)
  precondition(!list[0].matches("", onlyFree: true, provider: .openRouter))
  var legacyProfile = ProviderProfile(.custom)
  legacyProfile.apply(.llama)
  precondition(legacyProfile.base == "http://127.0.0.1:9931/v1")
  legacyProfile.base = "http://127.0.0.1:8080/v1"
  let restoredProfile = try! JSONDecoder().decode(
    ProviderProfile.self, from: JSONEncoder().encode(legacyProfile))
  precondition(restoredProfile.base == legacyProfile.base && restoredProfile.setup != nil)
  precondition(LocalServerProbe.request(ProviderProfile(.groq)) == nil)
  legacyProfile.base = "https://localhost.example.org/v1"
  precondition(LocalServerProbe.request(legacyProfile) == nil)
  print("Passed provider-specific eligibility, pricing, default and saved local ports")
  let saved = p.o
  defer { p.o = saved }
  precondition(p.o.fallbackSeconds == 4)
  for seconds in [2, 4, 6, 10, 15] {
    p.o.fallbackSeconds = seconds
    precondition(Preferences(defaults: p.defaults).o.fallbackSeconds == seconds)
  }
  p.o.fallbackSeconds = 120
  precondition(p.o.fallbackSeconds == 4)
  let legacy = try! JSONDecoder().decode(
    CloudModel.self, from: Data(#""@cf/qwen/qwen3.8-27b""#.utf8))
  precondition(legacy == .qwen)
  p.o.cloudModel = CloudModel(rawValue: "@cf/example/chat")
  precondition(Preferences(defaults: p.defaults).o.cloudModel == p.o.cloudModel)
  let items = try! CatalogSource.parse(
    Data(
      #"""
      {"data":[
        {"id":"a","name":"Foo","pricing":{"prompt":"0","completion":"0"}},
        {"id":"b","pricing":{"prompt":"0.000001","completion":"0.000002"}},
        {"id":"c","pricing":{"prompt":"0","completion":"0","request":"0.00001"}},
        {"id":"d"},{"id":"e","pricing":{"prompt":"-1","completion":"-1"}},
        {"id":"f","architecture":{"output_modalities":["image"]}},
        {"id":"g","active":false},{"id":"whisper-large-v3"}]}
      """#.utf8), kind: .openRouter
  ).models
  precondition(items.count == 5 && items.filter { $0.free }.count == 1)
  precondition(items[0].matches("FOO", onlyFree: true) && !items[1].matches("", onlyFree: true))
  precondition(items[1].price.contains("$1 in") && items[1].price.contains("$2 out"))
  precondition(!items[3].free && items[3].price == "Price unknown")
  let cf = CatalogSource.cloud(
    CloudCredentials(account: String(repeating: "a", count: 32), token: "fixture"))
  let request = try! cf.request()
  precondition(request.url!.path.hasSuffix("/ai/models/search") && request.httpMethod == "GET")
  let cfModels = try! CatalogSource.parse(
    Data(#"{"result":[{"id":"123","name":"@cf/example/chat"}]}"#.utf8), kind: .cloudflare)
  precondition(cfModels.models.first?.id == "@cf/example/chat")
  let open = try! CatalogSource.profile(ProviderProfile(.openRouter), "unused").request()
  precondition(
    open.url?.absoluteString == "https://openrouter.ai/api/v1/models"
      && open.value(forHTTPHeaderField: "Authorization") == nil)
  var local = ProviderProfile(.custom)
  local.apply(.studio)
  let req = try! CatalogSource.profile(local, "").request()
  precondition(req.url?.absoluteString == "http://127.0.0.1:1234/v1/models")
  let groq = try! CatalogSource.profile(ProviderProfile(.groq), "fixture").request()
  precondition(groq.url?.path == "/openai/v1/models")
  let response = HTTPURLResponse(
    url: groq.url!, statusCode: 200, httpVersion: nil,
    headerFields: ["X-RateLimit-Remaining-Requests": "31"])!
  let usage = Usage.chat(
    Data(#"{"model":"actual","usage":{"prompt_tokens":11,"completion_tokens":7}}"#.utf8), response)
  precondition(
    usage.model == "actual" && usage.input == 11 && usage.output == 7 && usage.dailyRemaining == 31)
  let quota = try! Usage.quota(
    Data(#"{"data":{"free_model_daily_requests":{"used":9,"limit":50}}}"#.utf8))
  precondition(quota == 41)
  let result = Usage.ollama(["prompt_eval_count": 25, "eval_count": 8])
  precondition(result.input == 25 && result.output == 8 && result.dailyRemaining == nil)
  for (provider, model, effort) in [
    (TranslationProvider.groq, "openai/gpt-oss-120b", "medium"),
    (.groq, "openai/gpt-oss-20b", "low"),
    (.gemini, "gemini-3.1-flash-lite", "minimal"), (.groq, "qwen/qwen3.8-27b", "none"),
  ] {
    var profile = ProviderProfile(provider)
    profile.model = model
    let r = try! profile.request(key: "fake", system: "system", input: "text")
    let body = try! JSONSerialization.jsonObject(with: r.httpBody!) as! [String: Any]
    precondition(body["reasoning_effort"] as? String == effort)
  }
  print(
    "Passed timeout migration, manual IDs, catalogs, price filtering, quota, token counts and reasoning options"
  )
}

func checkCatalogPages() async throws {
  for template in [ProviderTemplate.studio, .llama] {
    var local = ProviderProfile(.custom)
    local.apply(template)
    for (status, body, expected) in [
      (200, #"{"data":[{"id":"chat"}]}"#, ProviderState.connected),
      (200, #"{"data":[]}"#, .empty),
      (200, "unrelated service", .unavailable),
      (401, "", .auth),
      (503, "", .unavailable),
    ] {
      let answer = await LocalServerProbe.check(local) { request in
        precondition(request.url?.absoluteString == template.base + "/models")
        precondition(
          request.httpMethod == "GET" && request.httpBody == nil
            && request.value(forHTTPHeaderField: "Authorization") == nil)
        return (
          Data(body.utf8),
          HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        )
      }
      precondition(answer == expected)
    }
  }
  print("Passed loopback-only server detection, auth, unavailable and empty model states")
  for (provider, excluded, allowed) in [
    (TranslationProvider.groq, ["openai/gpt-oss-safeguard-20b", "meta-llama/llama-prompt-guard-2-22m"],
     "openai/gpt-oss-120b"),
    (.cloudflare, ["@cf/cloudflare/clef-2", "cloudflare/clairic-flash", "@cf/meta/llama-guard-3-8b"],
     CloudModel.recommended.rawValue),
    (.openRouter, ["scaledown/toolcall-fast:free"], "openrouter/free"),
  ] {
    let fixture = try JSONSerialization.data(withJSONObject: [
      "data": (excluded + [allowed]).map { ["id": $0] }
    ])
    let parsed = try CatalogSource.parse(fixture, kind: provider)
    precondition(parsed.models.map(\.id) == [allowed])
  }
  let excluded = [
    "gemini-decision-2",
    "gemini-nano-banana-3", "gemini-omni-flash-preview", "gemini-2.5-flash-native-audio",
    "gemini-3.1-flash-lite-image", "gemini-3.8-flash-tts", "gemini-transcribe-1",
    "gemini-robotics-er-2-preview", "gemini-3.1-pro-preview-customtools", "other-unknown",
  ]
  let discoverable = ["gemini-3.8-flash", "gemini-3.7-flash", "gemini-future-text", "gemma-future-it"]
  let rows: [[String: Any]] = (excluded + discoverable).map {
    ["name": "models/" + $0, "supportedGenerationMethods": ["generateContent"]]
  }
  let catalog = try JSONSerialization.data(withJSONObject: ["models": rows])
  let visible = try CatalogSource.parse(catalog, kind: .gemini)
  precondition(visible.models.map(\.id) == discoverable)
  var pages = 0
  let items = try await CatalogSource.profile(ProviderProfile(.gemini), "test-key").load { r in
    pages += 1
    let url = r.url!
    precondition(
      r.value(forHTTPHeaderField: "x-goog-api-key") == "test-key"
        && !url.absoluteString.contains("test-key"))
    let first =
      #"{"models":[{"name":"models/gemini-3.5-flash-lite","supportedGenerationMethods":["generateContent"]},{"name":"models/no","supportedGenerationMethods":["embedContent"]}],"nextPageToken":"second"}"#
    let second =
      #"{"models":[{"name":"models/gemini-3.1-flash-lite","supportedGenerationMethods":["generateContent"]},{"name":"models/gemini-3.5-flash-lite","supportedGenerationMethods":["generateContent"]}]}"#
    precondition(pages == 1 || url.absoluteString.contains("pageToken=second"))
    return (
      Data((pages == 1 ? first : second).utf8),
      HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
    )
  }
  precondition(pages == 2 && items.map(\.id) == [GeminiModels.recommended, GeminiModels.alternative])
  precondition(TranslationProvider.openRouter.suggestion == nil)
  for kind in [TranslationProvider.groq, .gemini, .cloudflare] {
    let id = kind.suggestion!
    let known = ListedModel(id: id, name: id, rates: [:])
    let other = ListedModel(id: "unknown", name: "Other", rates: ["prompt": 0, "completion": 0])
    precondition(known.matches("", onlyFree: true, provider: kind))
    precondition(!other.matches("", onlyFree: true, provider: kind))
    precondition(other.matches("other", onlyFree: false, provider: kind))
    let source: CatalogSource = kind == .cloudflare
      ? .cloud(CloudCredentials(account: String(repeating: "a", count: 32), token: "fixture"))
      : .profile(ProviderProfile(kind), "fixture")
    let data = try JSONSerialization.data(withJSONObject: [
      "data": ["aaa", id].map { ["id": $0, "supportedGenerationMethods": ["generateContent"]] as [String: Any] }
    ])
    let sorted = try await source.load { r in
      (data, HTTPURLResponse(url: r.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    precondition(sorted.first?.id == id)
  }
  for (kind, id) in [(TranslationProvider.openRouter, "z-ai/glm-5.3:free"),
                     (.gemini, GeminiModels.alternative), (.groq, "future-chat")] {
    var profile = ProviderProfile(kind)
    profile.model = id
    let restored = try JSONDecoder().decode(ProviderProfile.self, from: JSONEncoder().encode(profile))
    let request = try restored.request(key: "fixture", system: "test", input: "Halo")
    let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
    precondition(body["model"] as? String == id && body["reasoning"] == nil && body["reasoning_effort"] == nil)
  }
  let fallback = try! CatalogSource.profile(ProviderProfile(.openRouter), "").request()
  precondition(fallback.httpMethod == "GET" && fallback.httpBody == nil)
  print("Passed simulated Gemini discovery, pagination, de-duplication and filtering")
}
