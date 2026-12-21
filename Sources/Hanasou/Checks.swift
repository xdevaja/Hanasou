import AppKit
import Foundation

func checkSettings() {
  checkInterfaceCatalogs()
  checkRecordingSession()
  let identifier = AppIdentity.identifier
  precondition(AppIdentity.displayVersion != "—")
  precondition((Int(AppIdentity.build) ?? 0) > 0)
  precondition(Bundle.main.bundleIdentifier == identifier)
  precondition(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "Hanasou!")
  precondition(CloudKeychain.shared.service == identifier)
  precondition(Translator.base.path.hasSuffix("/Application Support/Hanasou!/Whisper"))
  for directory in ["Turbo", "Tokenizer"] {
    precondition(!FileManager.default.fileExists(atPath: resources.appendingPathComponent(directory).path))
  }
  precondition(ModelFiles.bytes(defaultSpeechModel) == 648_433_645)
  precondition(
    !FileManager.default.fileExists(atPath: resources.appendingPathComponent("indonesian.aiff").path)
      && ["Hanasou-LICENSE", "WhisperKit-LICENSE", "WhisperKit-NOTICES"].allSatisfy {
        Bundle.main.url(forResource: $0, withExtension: "txt") != nil
      }
  )
  precondition(SpeechModel.catalog.map(\.name) == ["Large V3 Turbo", "Large V3"])
  precondition(Set(variants) == Set(ModelFiles.manifest.keys))
  precondition(Set(variants.map { ModelFiles.folder($0) }).count == 7)
  for variant in variants {
    let assets = ModelFiles.manifest[variant]!
    let paths = Set(assets.map(\.path))
    precondition(paths.count == assets.count)
    let slug = ModelFiles.folder(variant).lastPathComponent
    for component in ["AudioEncoder", "TextDecoder", "MelSpectrogram"] {
      for file in ["coremldata.bin", "model.mil", "weights/weight.bin"] {
        precondition(paths.contains(component + ".mlmodelc/" + file))
      }
    }
    for file in ["config.json", "tokenizer.json", "tokenizer_config.json"] {
      precondition(paths.contains("Tokenizer/" + file))
    }
    for asset in assets {
      let tokenizer = asset.path.hasPrefix("Tokenizer/")
      let source = tokenizer ? String(asset.path.dropFirst(10)) : slug + "/" + asset.path
      precondition(asset.url.path.hasSuffix("/" + source))
      precondition([40, 64].contains(asset.hash.count) && asset.hash.allSatisfy(\.isHexDigit))
    }
    precondition(
      assets.allSatisfy {
        !$0.path.hasPrefix("/") && !$0.path.contains("..") && $0.url.host == "huggingface.co"
          && $0.url.scheme == "https" && $0.size > 0
      })
    precondition(ModelFiles.bytes(variant) > 70_000_000)
    precondition(!ModelFiles.complete(variant, in: resources))
  }
  precondition(
    ModelFiles.bytes("Large V3") > ModelFiles.bytes("Medium")
      && ModelFiles.bytes("Medium") > ModelFiles.bytes("Large V3 (compressed)")
      && ModelFiles.bytes("Large V3 (compressed)") > ModelFiles.bytes("Small")
      && ModelFiles.bytes("Small") > ModelFiles.bytes("Base")
      && ModelFiles.bytes("Base") > ModelFiles.bytes("Tiny"))
  precondition(SpeechTiming(clip: 4, seconds: 0.5).summary.contains("8.0×"))
  let name = "com.devaja.hanasou.test." + UUID().uuidString
  let d = UserDefaults(suiteName: name)!
  defer { d.removePersistentDomain(forName: name) }
  let p = Preferences(defaults: d)
  precondition(p.showingSpeechInput && p.translationPage == .output)
  p.sheet = .ollama
  precondition(!p.showingSpeechInput)
  p.sheet = nil
  p.speechPage = .engine
  precondition(!p.showingSpeechInput)
  p.page = .general
  precondition(Preferences(defaults: d).page == .general && !p.showingSpeechInput)
  p.page = .translation
  p.translationPage = .provider
  let reopened = Preferences(defaults: d)
  precondition(
    reopened.page == .translation && reopened.speechPage == .engine
      && reopened.translationPage == .provider)
  precondition(reopened.o == p.o && d.data(forKey: "options.v3") == nil)
  d.set("obsolete", forKey: "settings.speech")
  let recovered = Preferences(defaults: d)
  precondition(recovered.speechPage == .input && recovered.translationPage == .provider)
  precondition(Set(Page.allCases.map(\.toolbarID)).count == 6)
  p.page = .shortcuts
  let shortcutsPage = Preferences(defaults: d)
  precondition(shortcutsPage.page == .shortcuts && !shortcutsPage.showingSpeechInput)
  precondition(shortcutsPage.o == p.o && d.data(forKey: "options.v3") == nil)
  print("Passed settings navigation defaults, independent restoration and invalid page recovery")
  checkProviderOptions(p)
  checkCompatibleProfiles(p)
  checkCatalogSettings(p)
  checkOverlaySettings(p)
  precondition(Page.allCases.map(\.rawValue) == ["General", "Speech", "Translation", "Shortcuts", "Appearance", "History"])
  precondition(
    p.o.source == "Indonesian" && p.o.target == "Japanese" && p.o.presets.current == .casual)
  precondition(p.o.whisper == defaultSpeechModel && p.o.model == defaultModel && p.o.duration == 15)
  precondition(p.o.romaji && p.o.overlayDesign.chunks && p.o.placement.anchor == .bottom)
  precondition(p.o.system().contains("plain Japanese"))
  p.o.presets.select(PromptPreset.polite.id)
  precondition(p.o.system().contains("です・ます"))
  precondition(!p.library.autoStart)
  p.library.autoStart = true
  precondition(Preferences(defaults: d).library.autoStart)
  precondition(Connection.detected(reachable: false, installed: false, running: false) == .missing)
  precondition(Connection.detected(reachable: false, installed: true, running: false) == .stopped)
  precondition(
    Connection.detected(reachable: false, installed: true, running: true) == .unavailable)
  precondition(Connection.detected(reachable: true, installed: false, running: false) == .connected)
  precondition(LocalModel.canonical(defaultModel) == defaultModel)
  precondition(LocalModel.canonical(" my-model ") == "my-model:latest")
  for bad in ["", "https://example.com/x", "foo:cloud", "registry.example/test", "../a", "a;b"] {
    precondition(LocalModel.canonical(bad) == nil)
  }
  let sample: [String: Any] = [
    "name": defaultModel, "digest": "abc", "size": 1000, "details": ["format": "gguf"],
  ]
  precondition(LocalModel.parse(sample)?.name == defaultModel)
  precondition(LocalModel.parse(sample.merging(["remote_host": "host"]) { $1 }) == nil)
  precondition(LocalModel.parse(sample.merging(["capabilities": ["embedding"]]) { $1 }) == nil)
  var meter = PullProgress()
  for line in [
    #"{"status":"pulling a","digest":"a","total":100,"completed":20}"#,
    #"{"status":"pulling a","digest":"a","total":100,"completed":100}"#,
    #"{"status":"pulling b","digest":"b","total":100,"completed":50}"#,
  ] { try! meter.read(Data(line.utf8)) }
  precondition(meter.done == 150 && meter.fraction == 0.75)
  print("Passed Hanasou! defaults, Ollama states, local model filtering and download progress")
  let phrase = Phrase(source: "Halo", output: "こんにちは", language: "Japanese")
  precondition(p.o.message("Hai") == "ID: Hai\nJA:")
  precondition(p.o.mask == 64)
  precondition(phrase.roman == "konnichiwa")
  p.remember(phrase)
  precondition(Preferences(defaults: d).history.isEmpty)
  p.o.save = true
  p.o.shortcut = "Right Control"
  p.o.romaji = false
  p.o.presets.add("Spanish", text: "Translate {source} into polite {target}.", language: "Spanish", input: "English")
  p.o.overlayDesign.chunks = false
  p.o.normalize()
  let copy = Preferences(defaults: d)
  precondition(copy.o == p.o && copy.history.count == 1)
  precondition(copy.o.mask == 0x2000 && copy.o.message("Hello") == "EN: Hello\nES:")
  precondition(copy.o.system() == "Translate English into polite Spanish.")
  precondition(copy.o.overlayDesign.layout == .minimal && !copy.o.overlayDesign.chunks)
  p.o.save = false
  precondition(Preferences(defaults: d).history.isEmpty)
  p.o.save = true
  p.clear()
  precondition(Preferences(defaults: d).history.isEmpty && p.history.isEmpty)
  for n in 1...120 { p.remember(Phrase(source: String(n), output: "Hello", language: "English")) }
  precondition(p.history.count == 100 && p.history.first?.source == "120")
  p.clear()
  print(
    "Passed defaults, presets, prompt variables, languages, shortcuts, persistence, private session, history cap, clear"
  )
}

private func checkProviderOptions(_ p: Preferences) {
  let initial = p.o
  precondition(initial.provider == .ollama && initial.cloudModel == .qwen)
  p.o.provider = .cloudflare
  precondition(!p.o.fallbackEnabled && !p.o.usesOllama)
  p.o.fallbackEnabled = true
  precondition(Preferences(defaults: p.defaults).o.fallbackEnabled && p.o.usesOllama)
  p.o.fallbackEnabled = false
  p.o.cloudModel = .llama
  var restored = Preferences(defaults: p.defaults).o
  precondition(restored.provider == .cloudflare && restored.cloudModel == .llama)
  precondition(!restored.fallbackEnabled && !restored.usesOllama)
  restored.provider = .ollama
  precondition(restored.model == initial.model && restored.cloudModel == .llama)
  p.o = initial
  let invalid = CloudCredentials(account: "../bad", token: "token")
  precondition(!invalid.valid)
  let valid = CloudCredentials(account: String(repeating: "a", count: 32), token: "dummy")
  for model in CloudModel.allCases {
    let req = try! WorkersAI.request(valid, model: model, system: "test", input: "Halo")
    precondition(req.url?.host == "api.cloudflare.com" && req.url?.scheme == "https")
    precondition(req.value(forHTTPHeaderField: "Authorization") == "Bearer dummy")
    let json = try! JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
    precondition(json["model"] as? String == model.rawValue)
    if model == .recommended || model == .smallOSS {
      precondition(json["reasoning_effort"] as? String == "low")
      precondition(json["max_completion_tokens"] as? Int == 1024 && json["temperature"] == nil)
    }
    precondition((json["messages"] as? [[String: String]])?.last?["content"] == "Halo")
  }
  for code in [401, 403, 404, 429, 500] {
    do {
      _ = try WorkersAI.decode(Data("secret".utf8), status: code)
      preconditionFailure("HTTP failure ignored")
    } catch { precondition(!error.localizedDescription.contains("secret")) }
  }
  for content in [
    "", #"{"choices":[{"finish_reason":"length","message":{"content":"partial"}}]}"#,
    #"{"choices":[{"finish_reason":"stop","message":{"content":"<think>partial"}}]}"#,
  ] {
    precondition((try? WorkersAI.decode(Data(content.utf8), status: 200)) == nil)
  }
  for tag in ["think", "THOUGHT", "reasoning"] {
    func decoded(_ content: String) -> String? {
      let json = try! JSONSerialization.data(withJSONObject: [
        "choices": [["finish_reason": "stop", "message": ["content": content]] as [String: Any]]
      ])
      return try? WorkersAI.decode(json, status: 200)
    }
    precondition(decoded("<\(tag)>hidden</\(tag)>Halo") == "Halo")
    precondition(decoded("<\(tag)>hidden") == nil && decoded("hidden</\(tag)>") == nil)
    precondition(decoded("<\(tag)>hidden</\(tag)>") == nil)
  }
  print("Passed local defaults, provider persistence, request checks and cloud error handling")
}

// Explicit integration check uses an isolated temporary Keychain record and simulated cloud requests.
@MainActor func checkProviderRouting(liveLocal: Bool = false) async throws {
  await checkDraftSaving()
  checkPromptPresets()
  checkPromptMigration()
  checkLanguagePresets()
  checkPromptEditor()
  try checkTranslationOutput()
  let store = CloudKeychain(service: "com.devaja.hanasou.test." + UUID().uuidString)
  var candidate = CloudCredentials(
    account: String(repeating: "a", count: 32), token: "fixture-token")
  try store.save(candidate)
  defer { try? store.remove() }
  let loaded = try store.load()
  precondition(loaded == candidate)
  candidate.token = "replacement-fixture"
  try store.save(candidate)
  var o = Options()
  o.provider = .cloudflare
  let json = String(decoding: try JSONEncoder().encode(o), as: UTF8.self)
  precondition(!json.contains(candidate.token) && !json.contains(candidate.account))
  let phrase = try await Translation.translate(
    "Halo", o, keychain: store,
    send: { req in
      precondition(req.value(forHTTPHeaderField: "Authorization") == "Bearer " + candidate.token)
      let body = try JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
      let messages = body["messages"] as! [[String: String]]
      precondition(
        messages.count == 2 && messages.first?["content"] == o.system()
          && messages.last?["content"] == o.message("Halo"))
      let reply =
        #"{"choices":[{"finish_reason":"stop","message":{"content":"<think>hidden</think>こんにちは"}}]}"#
      return try WorkersAI.decode(Data(reply.utf8), status: 200)
    })
  precondition(phrase.output == "こんにちは" && phrase.source == "Halo" && phrase.roman == "konnichiwa")
  try await checkSpeechPrompts(store)
  try await checkProfileRouting(store)
  try await checkCatalogPages()
  try await checkFallback(store, o, liveLocal: liveLocal)
  try await checkCloudFallback(store)
  try store.remove()
  let empty = try store.load()
  precondition(empty == nil)
  do {
    _ = try await Translation.translate(
      "Halo", o, keychain: store,
      send: { _ in
        fatalError("Sent without credentials")
      })
    preconditionFailure("Missing credentials ignored")
  } catch Failure.message(let message) { precondition(message.contains("Configure")) }
  print(
    "Passed isolated Keychain create, read, replace and remove, simulated cloud translation, romaji and missing credentials"
  )
}

@MainActor private func checkFallback(_ store: CloudKeychain, _ o: Options, liveLocal: Bool)
  async throws
{
  let daily = Data(#"{"errors":[{"code":3036}]}"#.utf8)
  var o = o
  o.fallbackEnabled = true
  let available: Translation.FallbackProbe = { $0 == o.model }
  let interrupted = CloudPause()
  interrupted.record(.geminiLimit)
  for enabled in [true, false] {
    var options = o
    options.fallbackEnabled = enabled
    do {
      _ = try await Translation.translate(
        "Halo", options, keychain: store, pause: interrupted,
        canFallback: { _ in precondition(enabled); return false },
        onFallback: { _ in fatalError("Reported an unavailable fallback") },
        local: { _, _, _ in fatalError("Tried unavailable Ollama") },
        send: { request in
          precondition(request.timeoutInterval == 20)
          throw CloudInterruption.geminiLimit
        })
      preconditionFailure("Missing provider error")
    } catch CloudInterruption.geminiLimit {}
    precondition(interrupted.active() == nil)
  }
  var running = true
  do {
    _ = try await Translation.translate(
      "Halo", o, keychain: store, pause: interrupted, canFallback: { _ in running },
      onFallback: { _ in fatalError("Reported stopped Ollama") },
      local: { _, _, _ in fatalError("Used stopped Ollama") },
      send: { request in
        precondition(request.timeoutInterval == 4)
        running = false
        throw CloudInterruption.limited
      })
    preconditionFailure("Cloud error hidden")
  } catch CloudInterruption.limited {}
  precondition(interrupted.active() == nil)
  print("Passed cloud-only timeout, unavailable and disabled fallback, stale pause and mid-request stop")
  let mockCases: [(CloudInterruption, (URLRequest) throws -> String)] = [
    (.network, { _ in throw URLError(.notConnectedToInternet) }),
    (.timeout, { _ in throw URLError(.timedOut) }),
    (.timeout, { _ in try WorkersAI.decode(Data(), status: 408) }),
    (.server, { _ in try WorkersAI.decode(Data(), status: 503) }),
    (.limited, { _ in try WorkersAI.decode(Data(), status: 429) }),
    (.daily, { _ in try WorkersAI.decode(daily, status: 429) }),
  ]
  for (reason, reply) in mockCases {
    var calls = 0
    var notices = [CloudInterruption]()
    let pause = CloudPause()
    var timed = o
    timed.fallbackSeconds = 10
    let result = try await Translation.translate(
      "Halo", timed, keychain: store, pause: pause, canFallback: available,
      onFallback: { notices.append($0) },
      local: { text, opts, system in
        calls += 1
        precondition(
          text == "Halo" && opts.provider == .ollama && opts.model == o.model
            && system == o.system())
        return Phrase(source: text, output: "こんにちは", language: opts.target)
      },
      send: { req in
        precondition(req.timeoutInterval == 10)
        return try reply(req)
      })
    precondition(calls == 1 && notices == [reason] && result.output == "こんにちは")
    if reason == .limited || reason == .daily {
      _ = try await Translation.translate(
        "Halo", o, keychain: store, pause: pause, canFallback: available, local: { _, _, _ in result },
        send: { _ in fatalError("Retried cloud during backoff") })
    } else {
      let next = try await Translation.translate(
        "Halo", o, keychain: store, pause: pause, canFallback: available,
        local: { _, _, _ in fatalError("Unexpected local request") }, send: { _ in "やあ" })
      precondition(next.output == "やあ")
    }
  }
  let pause = CloudPause()
  let now = Date(timeIntervalSince1970: 86380)
  pause.record(.limited, at: now)
  precondition(
    pause.active(at: now.addingTimeInterval(59)) == .limited
      && pause.active(at: now.addingTimeInterval(60)) == nil)
  pause.record(.daily, at: now)
  precondition(
    pause.active(at: now.addingTimeInterval(19)) == .daily
      && pause.active(at: now.addingTimeInterval(20)) == nil)
  for code in [400, 401, 403, 404, 429, 500, -1] {
    var settings = o
    settings.fallbackEnabled = code < 429
    do {
      _ = try await Translation.translate(
        "Halo", settings, keychain: store, canFallback: available,
        local: { _, _, _ in fatalError("Ineligible fallback") },
        send: { _ in
          if code == -1 { throw CancellationError() }
          return try WorkersAI.decode(Data(), status: code)
        })
      preconditionFailure("Failure hidden")
    } catch { if code == -1 { precondition(error is CancellationError) } }
  }
  do {
    _ = try await Translation.translate(
      "Halo", o, keychain: store, canFallback: available,
      local: { _, _, _ in throw Failure.message("Ollama stopped") },
      send: { _ in throw URLError(.timedOut) })
    preconditionFailure("Both providers failed")
  } catch {
    precondition(
      error.localizedDescription.contains("timed out")
        && error.localizedDescription.contains("Ollama stopped"))
  }
  if liveLocal {
    let result = try await Translation.translate(
      "Bisa bicara sedikit lebih pelan?", o, keychain: store,
      send: { _ in try WorkersAI.decode(daily, status: 429) })
    precondition(!result.output.isEmpty && !result.roman.isEmpty)
    print("Simulated daily quota → local Ollama:", result.output, result.roman)
  }
  print(
    "Passed network, timeout, outage, daily quota, throttling, recovery, cancellation, opt-out and dual failure"
  )
}

@MainActor private func checkDraftSaving() async {
  let name = "com.devaja.hanasou.editor." + UUID().uuidString
  let d = UserDefaults(suiteName: name)!
  defer { d.removePersistentDomain(forName: name) }
  let p = Preferences(defaults: d)
  let original = p.o
  let window = PromptWindow(p: p)
  precondition(!window.dirty && window.draft == .casual)
  window.draft.target = "English"
  precondition(window.japaneseWarning)
  window.draft.text = "  "
  precondition(!window.save() && p.o == original)
  window.draft.text = "Translate to {target}."
  window.draft.name = PromptPreset.polite.name
  precondition(!window.save())
  window.draft.name = "Travel"
  precondition(window.preview.system() == "Translate to English." && window.preview.message("Halo") == "ID: Halo\nEN:")
  precondition(p.o == original && Preferences(defaults: d).o == original)
  p.o.mic = "mock"
  p.o.provider = .cloudflare
  precondition(window.save())
  let saved = Preferences(defaults: d)
  precondition(saved.o.target == "English" && !window.dirty && !saved.o.presets.isCustom)
  precondition(saved.o.mic == "mock" && saved.o.provider == .cloudflare)
  precondition(saved.o.prompt == window.draft.text && saved.history.isEmpty)
  window.prepare(.new)
  window.draft.name = "New"
  precondition(!window.save())
  window.draft.text = "Test {target}"
  precondition(window.save() && p.o.presets.current.name == "New")
  window.open()
  precondition(p.promptEditorOpen && !window.dirty)
  window.draft.source = "English"
  precondition(p.o.source == "Indonesian" && window.preview.source == "English")
  let panel = window.window!
  panel.setContentSize(panel.contentMinSize)
  let frame = panel.frame
  let root = panel.contentView!
  func findTextView(_ view: NSView) -> NSTextView? {
    if let text = view as? NSTextView, !text.isFieldEditor { return text }
    for child in view.subviews {
      if let text = findTextView(child) { return text }
    }
    return nil
  }
  try? await Task.sleep(nanoseconds: 100_000_000)
  root.layoutSubtreeIfNeeded()
  let text = findTextView(root)!
  let long = String(repeating: "Long line {target} 日本語\n", count: 3000)
    + String(repeating: "a", count: 16000)
    + (0..<100).map { "{unknown\($0)}" }.joined()
  text.insertText(long, replacementRange: NSRange(location: 0, length: text.string.utf16.count))
  try? await Task.sleep(nanoseconds: 150_000_000)
  root.layoutSubtreeIfNeeded()
  let scroll = text.enclosingScrollView!
  let bounds = scroll.convert(scroll.bounds, to: nil)
  precondition(panel.frame == frame && bounds.minY > 35 && bounds.maxY < root.bounds.height)
  precondition(scroll.hasVerticalScroller && text.frame.height > scroll.bounds.height)
  precondition(window.draft.text == long && window.dirty)
  window.saveAndClose()
  precondition(Preferences(defaults: d).o.prompt == long && p.o.source == "English")
  print("Passed minimum-size editor, 3000 lines, unbroken text, warnings, scrolling and save")
  window.open()
  window.draft.source = "Auto-detect"
  window.draft.target = "Korean"
  window.draft.text = "Edited {target}"
  p.o.presets.select(PromptPreset.formal.id)
  window.saveAndClose()
  precondition(!p.promptEditorOpen && !window.dirty && p.o.prompt == "Edited {target}")
  precondition(Preferences(defaults: d).o == p.o)
  precondition(p.o.source == "Auto-detect" && p.o.target == "Korean")
  print("Passed draft isolation, blank validation, language switching and saving")
}

@MainActor private func checkPromptPresets() {
  let suite = "com.devaja.hanasou.presets." + UUID().uuidString
  let d = UserDefaults(suiteName: suite)!
  defer { d.removePersistentDomain(forName: suite) }
  var factory = Options()
  factory.prompt = LegacyPrompts.oldCasual
  d.set(try! JSONEncoder().encode(factory), forKey: "options.v3")
  precondition(Options.load(from: d).prompt == PromptPreset.casual.text)
  factory.prompt += " Keep my edits."
  d.set(try! JSONEncoder().encode(factory), forKey: "options.v3")
  precondition(Options.load(from: d).prompt == factory.prompt)
  let old = "Custom prompt for {target}.\n  Keep punctuation.  "
  var prior = Options()
  prior.target = "English"
  prior.prompt = old
  var legacy =
    try! JSONSerialization.jsonObject(with: JSONEncoder().encode(prior)) as! [String: Any]
  legacy["style"] = "Polite"
  d.set(try! JSONSerialization.data(withJSONObject: legacy), forKey: "options.v3")
  d.set(true, forKey: "preferences.v1")
  let p = Preferences(defaults: d)
  let migrated = p.o.presets.current
  precondition(migrated.name == "My Custom Prompt" && migrated.text == old)
  for preset in PromptPreset.builtIns {
    p.o.presets.select(preset.id)
    let loaded = Preferences(defaults: d).o
    precondition(loaded.prompt == preset.text && loaded.presets.current == preset)
    precondition(loaded.target == preset.target && loaded.source == "Indonesian")
    precondition(loaded.system().contains(loaded.target) && !loaded.system().contains("Keep punctuation"))
    precondition(!preset.isModifiedDefault)
    var changed = preset
    changed.text += " Extra instruction."
    precondition(changed.isModifiedDefault)
    var protected = loaded.presets
    protected.removeCurrent()
    precondition(protected == loaded.presets)
  }
  let editor = PromptWindow(p: p)
  editor.draft.name = "Work"
  editor.draft.source = "English"
  editor.draft.target = "Korean"
  editor.draft.text = "Work {target}"
  precondition(editor.save())
  let restored = Preferences(defaults: d)
  precondition(restored.o.presets.current == editor.draft && !restored.o.presets.isCustom)
  precondition(restored.o.presets.current.isModifiedDefault)
  editor.prepare(.duplicate)
  precondition(editor.draft.name == "Work Copy" && editor.save())
  precondition(p.o.presets.isCustom && p.o.source == "English" && p.o.target == "Korean")
  precondition(!p.o.presets.current.isModifiedDefault)
  p.o.presets.removeCurrent()
  p.o.presets.select(PromptPreset.formal.id)
  p.o.presets.restoreCurrent()
  precondition(!Preferences(defaults: d).o.presets.current.isModifiedDefault)
  precondition(p.o.presets.current == .formal && p.o.source == "Indonesian" && p.o.target == "English")
  p.o.presets.select(migrated.id)
  precondition(p.o.prompt == old && Preferences(defaults: d).o.presets.custom == [migrated])
  print("Passed legacy migration, editable defaults, restore, duplicate, delete and reload")
}

@MainActor private func checkPromptEditor() {
  let session = PromptWindow(p: Preferences(defaults: UserDefaults(suiteName: workflowSuite)!))
  session.draft.source = "Auto-detect"
  session.draft.text = "{sourceCode} → {targetCode} {source} {target}"
  let jp = session.preview
  precondition(jp.system().hasPrefix("AUTO → JA "))
  precondition(jp.system().hasSuffix("the detected language Japanese"))
  precondition(jp.message("Halo {target}\nこんにちは") == "Halo {target}\nこんにちは\nJA:")
  precondition(PromptPreview.validate(session.draft.text, target: session.draft.target).isEmpty)
  session.draft.source = "Indonesian"
  session.draft.target = "English"
  session.draft.text = "{target} {unknown} {unknown}"
  precondition(session.preview.system() == "English {unknown} {unknown}")
  let warnings = PromptPreview.validate(session.draft.text, target: session.draft.target)
  precondition(warnings.count == 1 && warnings[0].components(separatedBy: "{unknown}").count == 2)
  precondition(PromptPreview.validate("Translate into Japanese.", target: session.draft.target).count == 1)
  precondition(PromptPreview.validate("  ", target: session.draft.target).count == 1)
  precondition(PromptPreview.validate("{targetCode}", target: session.draft.target).isEmpty)
  precondition(PromptPreview.validate(#"{"lang":"{target}"}"#, target: session.draft.target).isEmpty)
  let insertion = PromptInsertion()
  let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
  editor.string = "日本語 🇮🇩 to English."
  insertion.editor = editor
  editor.setSelectedRange((editor.string as NSString).range(of: "English"))
  insertion.insert("{target}")
  precondition(editor.string == "日本語 🇮🇩 to {target}.")
  editor.setSelectedRange(NSRange(location: 0, length: 0))
  insertion.insert("{source}")
  precondition(editor.string == "{source}日本語 🇮🇩 to {target}.")
  print("Passed Unicode insertion, selection replacement, validation and draft preview checks")
}

private func checkLanguagePresets() {
  precondition(PromptPreset.builtIns.count == 4)
  precondition(PromptPreset.builtIns.map(\.shortRoute) == ["ID → JA", "ID → JA", "ID → EN", "ID → EN"])
  var options = Options()
  options.presets.add("Universal", text: "Any {target}")
  options.presets.add("Travel", text: "Travel", language: "Japanese", input: "Auto-detect")
  for active in ["informal", "custom"] {
    let suite = "com.devaja.hanasou.fixed." + UUID().uuidString
    let d = UserDefaults(suiteName: suite)!
    defer { d.removePersistentDomain(forName: suite) }
    var old = options
    old.source = "Korean"
    old.target = "Spanish"
    old.prompt = active == "custom" ? "Any {target}" : PromptPreset.informal.text
    var library = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(old.presets)) as! [String: Any]
    library.removeValue(forKey: "overrides")
    library["selected"] = active == "custom" ? options.presets.custom[0].id : active
    old.savedPresets = try! JSONDecoder().decode(PromptLibrary.self, from: JSONSerialization.data(withJSONObject: library))
    d.set(try! JSONEncoder().encode(old), forKey: "options.v3")
    let updated = Options.load(from: d)
    precondition(updated.source == old.source && updated.target == old.target && updated.prompt == old.prompt)
    precondition(updated.presets.all.count == (active == "custom" ? 6 : 7))
    precondition(updated.presets.custom[0].route == "Korean → Spanish")
    precondition(updated.presets.custom[1].route == "Auto-detect → Japanese")
    let backup = try! JSONDecoder().decode(PresetBackup.self, from: d.data(forKey: PresetBackup.key)!)
    precondition(backup.presets == old.presets && backup.prompt == old.prompt)
    precondition(Options.load(from: d) == updated)
  }
  for id in ["daily", "simple", "literal"] {
    for target in ["English", "Japanese"] {
      let suite = "com.devaja.hanasou.retired." + UUID().uuidString
      let d = UserDefaults(suiteName: suite)!
      defer { d.removePersistentDomain(forName: suite) }
      var old = options
      old.source = "Indonesian"
      old.target = target
      old.prompt = "Original " + id
      var library = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(old.presets)) as! [String: Any]
      library["selected"] = id
      old.savedPresets = try! JSONDecoder().decode(PromptLibrary.self, from: JSONSerialization.data(withJSONObject: library))
      d.set(try! JSONEncoder().encode(old), forKey: "options.v3")
      let updated = Options.load(from: d)
      precondition(updated.target == target && updated.presets.custom.prefix(2).map(\.id) == options.presets.custom.map(\.id))
      if id == "literal" {
        precondition(updated.presets.isCustom && updated.prompt == old.prompt)
      } else {
        precondition(updated.presets.current == (target == "Japanese" ? .casual : .informal))
      }
      let backup = try! JSONDecoder().decode(PreviousPrompt.self, from: d.data(forKey: PreviousPrompt.key)!)
      precondition(backup.selected == id && backup.text == old.prompt && backup.target == target)
      precondition(Options.load(from: d) == updated)
    }
  }
  print("Passed language pairs, fixed preset migration, personal links and retired preset backups")
}

private func checkPromptMigration() {
  for (style, target, expected) in [
    ("Casual", "Japanese", "ja-casual"), ("Polite", "Japanese", "ja-polite"),
    ("Polite", "English", "informal"),
  ] {
    let suite = "com.devaja.hanasou.migration." + UUID().uuidString
    let d = UserDefaults(suiteName: suite)!
    defer { d.removePersistentDomain(forName: suite) }
    var old = Options()
    old.provider = .cloudflare
    old.target = target
    // This name was available before Japanese Casual became a built-in.
    let customID = "old-personal"
    let fixture: [String: Any] = [
      "selected": "daily",
      "custom": [
        [
          "id": customID, "name": "Japanese Casual",
          "text": "Translate to {style} {target}. {tone}",
        ],
        ["id": "unchanged", "name": "No tokens", "text": "Keep this exactly.\n  "],
      ],
    ]
    let list = try! JSONDecoder().decode(
      PromptLibrary.self, from: JSONSerialization.data(withJSONObject: fixture))
    old.savedPresets = list
    old.prompt = LegacyPrompts.oldDaily
    var json = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
    json["style"] = style
    d.set(try! JSONSerialization.data(withJSONObject: json), forKey: "options.v3")
    d.set(true, forKey: "preferences.v1")
    let p = Preferences(defaults: d)
    let backup = d.data(forKey: LegacyPrompts.backupKey)!
    let decoded = try! JSONDecoder().decode(LegacyPrompts.self, from: backup)
    precondition(decoded.savedPresets == list && decoded.style == style)
    precondition(
      p.o.presets.selected == expected && p.o.target == target && p.o.provider == .cloudflare)
    precondition(p.o.presets.custom.count == 2 && p.o.presets.custom.last?.text == list.custom.last?.text)
    p.o.presets.select(customID)
    precondition(p.o.presets.current.name == "Japanese Casual")
    precondition(p.o.prompt.contains(style.lowercased()) && p.o.prompt.contains("{target}"))
    precondition(!p.o.prompt.contains("{tone}") && !p.o.prompt.contains("{style}"))
    precondition(p.o.presets.current.language == target)
    precondition(
      p.o.prompt.contains(
        target == "English" ? "Speak politely" : style == "Casual" ? "タメ口" : "です・ます"))
    p.o.presets.add("New", text: "{tone} {style}", language: "Spanish")
    precondition(p.o.target == "Spanish" && p.o.system() == "{tone} {style}")
    let reload = Preferences(defaults: d)
    precondition(reload.o == p.o && d.data(forKey: LegacyPrompts.backupKey) == backup)
    reload.o.presets.select("formal")
    precondition(reload.o.target == "English" && reload.o.source == "Indonesian")
  }
  print("Passed prompt-only migration, backups, language links, placeholders and reload")
}

private func checkTranslationOutput() throws {
  var o = Options()
  let labeled = "JA： 今何してる？\nRomaji: ima nani shiteru?"
  let cleaned = try o.translationOutput(labeled)
  precondition(cleaned == "今何してる？")
  let multi = try o.translationOutput("日本語訳：もしもし。\n聞こえる？\n解説：電話で使う")
  precondition(multi == "もしもし。\n聞こえる？")
  let plain = try o.translationOutput("答え：はい。")
  precondition(plain == "答え：はい。")
  var edited = o.presets.current
  edited.text = "Include romaji"
  precondition(o.presets.store(edited))
  let raw = try o.translationOutput(labeled)
  precondition(raw == labeled)
  o.presets.restoreCurrent()
  let restored = try o.translationOutput(labeled)
  precondition(restored == cleaned)
  o.presets.add("Personal", text: PromptPreset.casual.text, language: "Japanese", input: "Indonesian")
  let custom = try o.translationOutput(labeled)
  precondition(custom == labeled)
  print("Passed Japanese label cleanup, multi-line preservation and custom prompt isolation")
}

@MainActor private func checkSpeechPrompts(_ store: CloudKeychain) async throws {
  let partial: [String: Any] = ["done_reason": "length", "message": ["content": "unfinished"]]
  precondition((try? Ollama.content(partial)) == nil)
  let suite = "com.devaja.hanasou.prompts." + UUID().uuidString
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let p = Preferences(defaults: defaults)
  let editor = PromptWindow(p: p)
  for preset in PromptPreset.builtIns {
    p.o.presets.select(preset.id)
    let base = p.o.fill(preset.text)
    editor.prepare(.edit)
    precondition(editor.preview.system(draft: editor.draft) == p.o.system())
    precondition(
      p.o.system().hasPrefix(base) && p.o.system().contains(TranscriptOrigin.automatic.instruction)
    )
    precondition(
      p.o.system(.reviewed).hasPrefix(base)
        && p.o.system(.reviewed).contains(TranscriptOrigin.reviewed.instruction))
    precondition(!p.o.system(.reviewed).contains("Gue gue"))
    if preset.target == "Japanese" {
      precondition(p.o.system().contains("Jumat=金曜日"))
      precondition(p.o.system().contains("belum makam"))
      precondition(!p.o.system(.reviewed).contains("belum makam"))
    }
    editor.prepare(.duplicate)
    precondition(editor.draft.cleanup && editor.preview.system(draft: editor.draft) == p.o.system())
    editor.draft.cleanup = false
    precondition(editor.preview.system(draft: editor.draft) == base)
    var changed = preset
    changed.name += " Edited"
    precondition(p.o.presets.store(changed))
    precondition(p.o.system().contains(TranscriptOrigin.automatic.instruction))
    changed.text = "Keep {sourceCode} labels. Include two versions in {target}."
    precondition(p.o.presets.store(changed))
    let enabled = Preferences(defaults: defaults).o
    precondition(enabled.system().contains(TranscriptOrigin.automatic.instruction))
    precondition(enabled.system(.reviewed).contains(TranscriptOrigin.reviewed.instruction))
    precondition(!enabled.system().contains("Gue gue"))
    changed.cleanup = false
    precondition(p.o.presets.store(changed))
    let saved = Preferences(defaults: defaults).o
    precondition(
      saved.system() == saved.fill(changed.text) && saved.system(.reviewed) == saved.system())
    p.o.presets.restoreCurrent()
    precondition(p.o.system().contains(TranscriptOrigin.automatic.instruction))
  }
  var custom = Options()
  custom.presets.add("My copy", text: custom.prompt, language: "Japanese", input: "Indonesian")
  precondition(custom.system() == custom.fill(custom.prompt))
  precondition(custom.system(.reviewed) == custom.system())

  let verified = "Jangan, jangan ganti Veyra jadi Vera. Jam 9 malam."
  for review in [false, true] {
    for raw in [verified, "Jangan ganti Vera."] {
      let attempt = RecordingSession(Options())
      precondition(attempt.beginProcessing())
      attempt.transcribed(raw)
      if review { attempt.correctTranscript(verified) }
      let input = attempt.prepareTranslation()!
      precondition(input.origin == (review ? .reviewed : .automatic))
      precondition(input.text == (review ? verified : raw))
      attempt.correctTranscript("Late edit")
      precondition(attempt.transcript?.original == raw && attempt.transcript?.current == input.text)
      precondition(attempt.prepareTranslation() == nil)
      var calls = 0
      let result = try await Translation.translate(
        input.text, attempt.options, origin: input.origin,
        local: { text, options, system in
          calls += 1
          let body = Ollama.body(text, options, system: system)
          let messages = body["messages"] as! [[String: String]]
          precondition(
            messages == [
              ["role": "system", "content": options.system(input.origin)],
              ["role": "user", "content": "ID: " + input.text + "\nJA:"],
            ])
          precondition(body["stream"] as? Bool == false && body["think"] as? Bool == false)
          return Phrase(source: text, output: "訳", language: options.target)
        }, send: { _ in fatalError("Unexpected remote request") })
      attempt.translated(result, raw: result.output)
      precondition(calls == 1 && attempt.claimResult()?.0.source == input.text)
    }
  }
  var cloud = Options()
  cloud.provider = .cloudflare
  cloud.fallbackEnabled = true
  let expected = cloud.system(.reviewed)
  var localCalls = 0
  _ = try await Translation.translate(
    verified, cloud, origin: .reviewed, keychain: store, canFallback: { _ in true },
    local: { text, options, system in
      localCalls += 1
      precondition(text == verified && system == expected && options.provider == .ollama)
      return Phrase(source: text, output: "訳", language: options.target)
    },
    send: { request in
      let json = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
      let messages = json["messages"] as! [[String: String]]
      precondition(
        messages.first?["content"] == expected
          && messages.last?["content"] == cloud.message(verified))
      throw URLError(.timedOut)
    })
  precondition(localCalls == 1)
  print(
    "Passed automatic and reviewed prompts, one submission, editor drafts, personal overrides and reviewed fallback"
  )
}

private func checkInterfaceCatalogs() {
  func load(_ language: String, _ name: String) -> [String: String] {
    let url = resources.appendingPathComponent("\(language).lproj/\(name).strings")
    let data = try! Data(contentsOf: url)
    return try! PropertyListSerialization.propertyList(from: data, format: nil) as! [String: String]
  }
  for name in ["Localizable", "InfoPlist"] {
    let english = load("en", name)
    let indonesian = load("id", name)
    precondition(!english.isEmpty && english.keys == indonesian.keys)
    for (key, value) in english {
      let translated = indonesian[key]!
      precondition(!translated.isEmpty)
      for marker in ["%@", "%.4g", "%.1f", "{target}"] {
        precondition(value.components(separatedBy: marker).count == translated.components(separatedBy: marker).count)
      }
    }
  }
}
