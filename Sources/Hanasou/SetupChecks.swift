import AppKit

extension Controller {
  @MainActor func checkSetup() async throws {
    let d = p.defaults
    precondition(d !== UserDefaults.standard && p.lab.installed.isEmpty)
    defer { d.removePersistentDomain(forName: workflowSuite) }
    let root = CloudKeychain(service: "com.devaja.hanasou.test." + UUID().uuidString)
    p.providerStore = root
    let profile = ProviderProfile(.gemini)
    defer { try? profile.keychain(in: root).remove() }
    let clipboard = NSPasteboard.general.changeCount
    installOverlayWorkflow()
    precondition(SetupProgress.shouldOpen(d))
    d.set(true, forKey: "hasOpenedSettings")
    precondition(!SetupProgress.shouldOpen(d))
    d.removeObject(forKey: "hasOpenedSettings")
    d.set(try JSONEncoder().encode(Options()), forKey: "options.v3")
    precondition(!SetupProgress.shouldOpen(d))
    d.removeObject(forKey: "options.v3")
    openSetup(preview: true)
    let first = setupFlow!
    precondition(first.progress.step == .welcome && first.progress.route == TranslationProvider.groq.rawValue)
    func snapshot(_ name: String) async throws {
      guard let dir = ProcessInfo.processInfo.environment["HANASOU_SETUP_PREVIEW"] else { return }
      try await Task.sleep(nanoseconds: 180_000_000)
      let view = setupWindow!.contentView!
      view.layoutSubtreeIfNeeded()
      setupWindow?.displayIfNeeded()
      precondition(view.bounds.size == NSSize(width: 530, height: 482))
      let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.cacheDisplay(in: view.bounds, to: image)
      let file = URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")
      try image.representation(using: .png, properties: [:])!.write(to: file)
    }
    setupWindow?.appearance = NSAppearance(named: .aqua)
    try await snapshot("welcome")
    let beforeSwitch = p.o
    let prompt = p.o.system()
    let message = p.o.message("Halo")
    precondition(p.interfaceLanguage == .system)
    precondition(InterfaceLanguage.english.resolved(preferred: ["id"]) == .english)
    precondition(InterfaceLanguage.system.resolved(preferred: ["id-ID"]) == .indonesian)
    precondition(InterfaceLanguage.system.resolved(preferred: ["ja-JP"]) == .english)
    p.interfaceLanguage = .indonesian
    precondition(InterfaceLanguage.load(d) == .indonesian && p.o == beforeSwitch)
    precondition(setupWindow?.title == "Atur Hanasou!")
    precondition(statusMenu.items.last?.title == "Keluar")
    precondition(ui("Step %@ of 4", 2) == "Langkah 2 dari 4")
    precondition(PromptPreset.casual.displayName == "Jepang Santai")
    var personal = PromptPreset.casual
    personal.name = "General"
    precondition(personal.displayName == "General")
    precondition(p.o.system() == prompt && p.o.message("Halo") == message)
    precondition(ui("Delete “%@” and select “%@”?", "A%@", "B") == "Hapus “A%@” dan pilih “B”?")
    for language in languages {
      precondition(OverlaySample.example(in: language).language == language)
    }
    try await snapshot("welcome-id")
    p.interfaceLanguage = .english
    precondition(statusMenu.items.last?.title == "Quit" && p.o == beforeSwitch)
    precondition(first.progress.source == "Indonesian" && first.progress.target == "Japanese")
    first.progress.target = "English"
    try await snapshot("english")
    first.selectLanguages()
    precondition(p.o.presets.current == .informal && p.o.provider == .ollama)
    precondition(SetupProgress.shouldOpen(d) && SetupProgress.saved(d)?.step == .translation)
    try await snapshot("setup-groq")
    p.interfaceLanguage = .indonesian
    try await snapshot("setup-groq-id")
    p.interfaceLanguage = .english
    let resumed = Setup(p)
    precondition(resumed.progress == first.progress && resumed.key.isEmpty)
    first.choose(TranslationProvider.gemini.rawValue)
    try await snapshot("alternative")
    try await checkProviderSheets(root)
    first.key = "discarded-fixture"
    setupWindow?.close()
    precondition(setupWindow == nil && !SetupProgress.shouldOpen(d) && first.key.isEmpty)
    openSetup(preview: true)
    let flow = setupFlow!
    setupWindow?.appearance = NSAppearance(named: .darkAqua)
    precondition(flow.progress.step == .translation && flow.gemini && !flow.configured)
    flow.showGemini = true
    for _ in 0..<40 where setupWindow?.attachedSheet == nil {
      try await Task.sleep(nanoseconds: 25_000_000)
    }
    precondition(setupWindow?.attachedSheet != nil)
    flow.key = "fixture-key"
    flow.testGemini(store: root) { _ in throw CloudInterruption.geminiLimit }
    while flow.testing { await Task.yield() }
    precondition(!flow.error.isEmpty && p.o.provider == .ollama)
    let missing = try profile.keychain(in: root).key(for: profile.endpoint)
    precondition(missing == nil)
    precondition(flow.showGemini)
    flow.testGemini(store: root) { _ in fatalError("Submitted canceled request") }
    flow.cancelTest()
    while flow.testing { await Task.yield() }
    precondition(flow.key.isEmpty && !flow.configured)
    flow.key = "fixture-key"
    flow.testGemini(store: root) { request in
      let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
      let messages = body["messages"] as! [[String: String]]
      precondition(body["model"] as? String == GeminiModels.recommended)
      precondition(messages.last?["content"] == "Halo")
      return "こんにちは"
    }
    while flow.testing { await Task.yield() }
    let saved = try profile.keychain(in: root).key(for: profile.endpoint)
    precondition(saved == "fixture-key" && flow.key.isEmpty && flow.progress.step == .voice)
    precondition(p.o.provider == .gemini && !p.o.fallbackEnabled)
    for key in ["options.v3", SetupProgress.key] {
      precondition(!String(decoding: d.data(forKey: key)!, as: UTF8.self).contains("fixture-key"))
    }
    setupWindow?.appearance = NSAppearance(named: .darkAqua)
    precondition(!flow.showGemini)
    try await snapshot("voice")
    setupWindow?.appearance = NSAppearance(named: .aqua)
    p.interfaceLanguage = .indonesian
    try await snapshot("voice-id")
    p.lab.downloading = defaultSpeechModel
    p.lab.bytes = ModelFiles.bytes(defaultSpeechModel) * 42 / 100
    try await snapshot("downloading-id")
    p.lab.bytes = 0
    p.lab.downloading = nil
    p.interfaceLanguage = .english
    if #available(macOS 26, *) {
      let saved = p.o
      p.o.engine = .apple
      p.appleState = .missing
      p.interfaceLanguage = .indonesian
      try await snapshot("voice-apple-id")
      p.interfaceLanguage = .english
      p.o = saved
    }
    precondition(p.lab.downloading == nil && !p.lab.recording)
    let beforeTyping = p.o
    flow.progress.typingOnly = true
    flow.progress.step = .ready
    precondition(SetupProgress.saved(d)?.typingOnly == true)
    p.lab.available = true
    try await snapshot("typing")
    flow.progress.typingOnly = false
    try await snapshot("shortcuts")
    p.interfaceLanguage = .indonesian
    try await snapshot("shortcuts-id")
    p.interfaceLanguage = .english
    p.lab.available = false
    flow.progress.typingOnly = true
    precondition(Setup(p).progress.typingOnly == true)
    flow.finish(true)
    precondition(p.o == beforeTyping && !p.lab.recording && p.lab.downloading == nil)
    precondition(!SetupProgress.shouldOpen(d) && SetupProgress.saved(d) == nil)
    precondition(setupWindow == nil && panel.interactive && p.history.isEmpty)
    draftPopup.hide()
    let original = p.o
    let reopened = Setup(p)
    precondition(reopened.configured && reopened.gemini && reopened.progress.step == .welcome)
    reopened.selectLanguages()
    reopened.useConfigured()
    precondition(p.o == original && reopened.progress.step == .voice)
    reopened.choose(TranslationProvider.ollama.rawValue)
    p.library.connection = .missing
    reopened.useConfigured()
    precondition(p.o == original)
    p.library.connection = .connected
    p.library.items = [LocalModel(name: defaultModel, size: 1, digest: "fixture")]
    reopened.useConfigured()
    precondition(p.o.provider == .ollama)
    var custom = original
    custom.presets.add("Fixture", text: "My prompt", language: "Korean", input: "Spanish")
    let existing = custom.presets.all
    custom.applySetupPair("Auto-detect", "French")
    precondition(custom.target == "French" && custom.source == "Auto-detect")
    precondition(Array(custom.presets.all.dropLast()) == existing)
    custom.applySetupPair("Spanish", "Korean")
    precondition(custom.prompt == "My prompt" && custom.presets.all.count == existing.count + 1)
    precondition(clipboard == NSPasteboard.general.changeCount)
    print("Passed setup launch, upgrade, resume, key isolation, cancellation, provider selection, presets and popup")
  }
}

extension Controller {
  @MainActor private func checkProviderSheets(_ store: CloudKeychain) async throws {
    let original = p.o
    let parent = setupWindow!
    let gemini = ProviderProfile(.gemini)
    try gemini.keychain(in: store).saveKey("fixture", for: gemini.endpoint)
    try store.save(CloudCredentials(account: String(repeating: "a", count: 32), token: "fixture"))
    defer {
      try? store.remove()
      try? gemini.keychain(in: store).remove()
      p.o = original
    }
    p.interfaceLanguage = .indonesian
    defer { p.interfaceLanguage = .english }
    let localizedKey = try gemini.keychain(in: store).key(for: gemini.endpoint)
    precondition(localizedKey == "fixture")
    for kind in [TranslationProvider.gemini, .groq, .openRouter, .cloudflare, .custom] {
      if kind == .cloudflare {
        p.sheet = .cloud
      } else {
        var draft = ProviderProfile(kind)
        if kind == .gemini {
          draft.configured = true
          p.o.profiles = [draft]
        }
        p.edit(draft)
      }
      for _ in 0..<40 where parent.attachedSheet == nil {
        try await Task.sleep(nanoseconds: 25_000_000)
      }
      guard let w = parent.attachedSheet, let view = w.contentView else {
        preconditionFailure("Missing provider sheet")
      }
      precondition(w.isSheet && w.sheetParent === parent)
      try await Task.sleep(nanoseconds: 300_000_000)
      if let directory = ProcessInfo.processInfo.environment["HANASOU_SETUP_PREVIEW"] {
        view.layoutSubtreeIfNeeded()
        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        let file = URL(fileURLWithPath: directory).appendingPathComponent("configure-" + kind.rawValue + ".png")
        try image.representation(using: .png, properties: [:])!.write(to: file)
      }
      if kind == .gemini {
        let escape = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
          windowNumber: w.windowNumber, context: nil, characters: "\u{1b}",
          charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        w.sendEvent(escape)
      } else {
        p.sheet = nil
      }
      for _ in 0..<40 where parent.attachedSheet != nil {
        try await Task.sleep(nanoseconds: 25_000_000)
      }
      precondition(p.sheet == nil && parent.attachedSheet == nil)
    }
    let retained = try gemini.keychain(in: store).key(for: gemini.endpoint)
    precondition(retained == "fixture")
    print("Passed attached provider sheets, Escape, dismissal and retained test credentials")
  }
}
