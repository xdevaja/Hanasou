import AppKit
import SwiftUI

@MainActor func checkHistory(controller: Controller) async {
  let suite = "com.devaja.hanasou.history.test." + UUID().uuidString
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  let generalVersion = NSPasteboard.general.changeCount
  let p = Preferences(defaults: defaults)
  precondition(!p.o.autoCopy)
  let output = "こんにちは"
  let disabled = ResultDelivery(options: p.o)
  ResultDelivery.copy("untouched", to: board)
  p.o.autoCopy = true
  precondition(!disabled.deliver(output, current: p.o, board: board))
  precondition(board.string(forType: .string) == "untouched")
  let pending = ResultDelivery(options: p.o)
  precondition(pending.deliver(output, current: p.o, board: board))
  precondition(board.string(forType: .string) == output)
  p.o.autoCopy = false
  precondition(!pending.deliver("disabled", current: p.o, board: board))
  precondition(board.string(forType: .string) == output)
  for copy in [false, true] {
    var legacy =
      try! JSONSerialization.jsonObject(with: JSONEncoder().encode(p.o)) as! [String: Any]
    legacy["copyResults"] = copy
    legacy["pasteResults"] = true
    legacy["autoFitWidth"] = false
    defaults.set(try! JSONSerialization.data(withJSONObject: legacy), forKey: "options.v3")
    let migrated = Options.load(from: defaults)
    precondition(migrated.autoCopy == copy && migrated.typingShortcut == p.o.typingShortcut)
    let saved =
      try! JSONSerialization.jsonObject(with: JSONEncoder().encode(migrated)) as! [String: Any]
    precondition(saved["pasteResults"] == nil && saved["autoFitWidth"] == nil)
  }
  p.o.autoCopy = false
  let now = Date()
  let prior = Calendar.current.date(byAdding: .day, value: -1, to: now)!
  let old = Phrase(
    date: prior, source: "Sampai besok.", output: "See you tomorrow.", language: "English")
  var japanese = Phrase(date: now, source: "Halo", output: output, language: "Japanese")
  japanese.presetName = "Japanese Casual"
  japanese.inputLanguage = "Indonesian"
  precondition(
    old.historyTitle == "English" && japanese.historyTitle == "Japanese Casual · ID → JA")
  p.o.save = true
  p.remember(old)
  p.remember(japanese)
  let reload = Preferences(defaults: defaults)
  let days = HistoryDay.groups(reload.history, search: "")
  precondition(days.count == 2 && days[0].title == "Today" && days[1].title == "Yesterday")
  for search in ["HALO", "こんにちは", "koNNichiWa", "Casual", "  ID → JA  "] {
    let result = HistoryDay.groups(reload.history, search: search)
    precondition(result.count == 1 && result[0].entries.map(\.id) == [japanese.id])
  }
  precondition(HistoryDay.groups(reload.history, search: "absent").isEmpty)
  var sample = Phrase(
    source: "Apa kabar?", output: "How are you?", language: "English",
    presetName: "English Informal", inputLanguage: "Indonesian")
  sample.typed = true
  p.remember(sample)
  let view = NSHostingView(rootView: SettingsView(p: p))
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
    styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  controller.installSettingsToolbar(on: window)
  window.contentView = view
  window.alphaValue = 0
  window.orderBack(nil)
  var previewUpdates = 0
  p.previewOverlay = { [weak p] message in
    guard case .phrase(let sample) = message else { preconditionFailure() }
    p?.previewLanguage = sample.language
    previewUpdates += 1
  }
  p.endOverlayPreview = { [weak p] in p?.previewLanguage = nil }
  let simulated = await checkReleaseUpdates(defaults, controller: controller)
  let entries = p.history
  for (page, fixture) in [
    (Page.general, "general"), (.speech, "speech"), (.general, "updates"),
    (.translation, "translation"), (.shortcuts, "shortcuts"), (.appearance, "appearance"), (.history, "history"), (.history, "empty"),
  ] {
    if fixture == "general" { precondition(!p.collection.developerMode && !p.collection.enabled) }
    if fixture == "updates" {
      p.updates = simulated
      p.collection.setDeveloperMode(true)
      precondition(p.collection.permit == nil && Preferences(defaults: defaults).collection.developerMode)
    }
    if page == .shortcuts { p.collection.setDeveloperMode(false) }
    if fixture == "empty" { p.history = [] }
    p.page = page
    window.toolbar?.selectedItemIdentifier = page.toolbarID
    for width in [540, 640] {
      window.appearance = NSAppearance(named: width == 540 ? .aqua : .darkAqua)
      window.setContentSize(NSSize(width: width, height: width == 540 ? 455 : 560))
      try? await Task.sleep(nanoseconds: 130_000_000)
      view.layoutSubtreeIfNeeded()
      precondition(view.bounds.width == CGFloat(width))
      precondition(
        window.toolbar?.visibleItems?.map(\.itemIdentifier) == Page.allCases.map(\.toolbarID),
        "All six toolbar items should be visible at width \(width)")
      func snapshot(_ name: String) {
        guard let directory = ProcessInfo.processInfo.environment["HANASOU_HISTORY_PREVIEW"],
          let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        let file = URL(fileURLWithPath: directory).appendingPathComponent(
          "\(name)-\(width).png")
        try! image.representation(using: .png, properties: [:])!.write(to: file)
      }
      if width == 540 {
        InterfaceStrings.shared.language = .indonesian
        controller.installSettingsToolbar(on: window)
        try? await Task.sleep(nanoseconds: 150_000_000)
        view.layoutSubtreeIfNeeded()
        precondition(window.toolbar?.items.first?.label == "Umum")
        precondition(window.toolbar?.visibleItems?.count == Page.allCases.count)
        snapshot(fixture + "-id")
        InterfaceStrings.shared.language = .english
        controller.installSettingsToolbar(on: window)
        try? await Task.sleep(nanoseconds: 100_000_000)
      }
      if page == .translation {
        let saved = p.o
        var gem = ProviderProfile(.gemini)
        var groq = ProviderProfile(.groq)
        gem.configured = true
        groq.configured = true
        groq.model = "openai/gpt-oss-20b"
        p.o.profiles = [gem, groq]
        p.o.cloudConfigured = true
        p.o.select(gem)
        p.o.backupIDs = [groq.id, TranslationProvider.cloudflare.rawValue]
        p.health.record(.connected, for: p.o.modelKey)
        p.health.record(.limited, for: p.o.backupProviders[0].modelKey)
        p.translationPage = .provider
        InterfaceStrings.shared.language = width == 540 ? .indonesian : .english
        try? await Task.sleep(nanoseconds: 180_000_000)
        snapshot("fallback")
        if let directory = ProcessInfo.processInfo.environment["HANASOU_HISTORY_PREVIEW"] {
          let sample = CatalogSource.profile(gem, "fictional")
          let browser = ModelBrowser(source: sample, health: p.health, modelID: .constant(gem.model),
            loadModels: { _ in
              [gem.model, GeminiModels.alternative, "gemini-future-text"].map {
                ListedModel(id: $0, name: GeminiModels.title($0), rates: [:])
              }
            })
          let host = NSHostingView(rootView: browser)
          let dialog = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
            styleMask: .borderless, backing: .buffered, defer: false)
          dialog.isReleasedWhenClosed = false
          dialog.contentView = host
          dialog.alphaValue = 0
          dialog.orderBack(nil)
          try? await Task.sleep(nanoseconds: 180_000_000)
          if let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: image)
            let file = URL(fileURLWithPath: directory).appendingPathComponent("models-\(width).png")
            try! image.representation(using: .png, properties: [:])!.write(to: file)
          }
          dialog.close()
        }
        InterfaceStrings.shared.language = .english
        p.o = saved
        p.translationPage = .output
        try? await Task.sleep(nanoseconds: 120_000_000)
      }
      if page == .speech {
        await checkMicrophoneStates(p, snapshot: snapshot)
        if #available(macOS 26, *) {
          let saved = p.o
          p.speechPage = .engine
          p.o.engine = .apple
          p.appleState = .ready
          try? await Task.sleep(nanoseconds: 150_000_000)
          snapshot("apple-engine")
          p.o = saved
          p.speechPage = .input
        }
      } else {
        snapshot(fixture)
      }
    }
    if page == .appearance {
      let settings = OverlaySettings(p: p)
      let original = p.o
      for language in languages {
        p.o.target = language
        let options = p.o
        settings.togglePreview()
        precondition(p.previewLanguage == language && p.o == options)
        settings.togglePreview()
        precondition(!p.showingPreview)
      }
      p.o = original
      settings.togglePreview()
      let initial = previewUpdates
      p.o.showResultTranscript.toggle()
      try? await Task.sleep(nanoseconds: 150_000_000)
      precondition(previewUpdates > initial)
      let before = previewUpdates
      p.o.duration = 10
      try? await Task.sleep(nanoseconds: 150_000_000)
      precondition(previewUpdates > before && p.previewLanguage == original.target)
      p.o.presets.select(PromptPreset.formal.id)
      try? await Task.sleep(nanoseconds: 150_000_000)
      precondition(p.previewLanguage == "English")
      settings.togglePreview()
      precondition(!p.showingPreview)
      p.o = original
      print("Passed single preview action, all output languages and live preset changes")
    }
  }
  await checkHistoryTabs(p, window: window)
  if let directory = ProcessInfo.processInfo.environment["HANASOU_HISTORY_PREVIEW"] {
    // Never load a saved key while rendering the setup sheet.
    let preview = NSHostingView(rootView: ProviderEditor(p: p, draft: ProviderProfile(.gemini)))
    window.contentView = preview
    window.setContentSize(preview.fittingSize)
    try? await Task.sleep(nanoseconds: 150_000_000)
    preview.layoutSubtreeIfNeeded()
    let image = preview.bitmapImageRepForCachingDisplay(in: preview.bounds)!
    preview.cacheDisplay(in: preview.bounds, to: image)
    let file = URL(fileURLWithPath: directory).appendingPathComponent("gemini.png")
    try! image.representation(using: .png, properties: [:])!.write(to: file)
  }
  window.close()
  p.history = entries
  p.deletePhrase(japanese.id)
  precondition(Preferences(defaults: defaults).history.map(\.id) == [sample.id, old.id])
  p.o.save = false
  precondition(Preferences(defaults: defaults).history.isEmpty && p.history.count == 2)
  p.clear()
  precondition(p.history.isEmpty && NSPasteboard.general.changeCount == generalVersion)
  print(
    "Passed six-tab toolbar, General, Shortcuts, live Appearance preview and empty/populated History sizing, search, grouping, legacy entries, deletion, storage, private clipboard and legacy copy preferences"
  )
}

// Render isolated input states without starting capture or requesting microphone access.
@MainActor private func checkMicrophoneStates(
  _ p: Preferences, snapshot: (String) -> Void
) async {
  let lab = p.lab
  let auth = p.auth
  let available = lab.available
  precondition(lab.test == nil && !lab.testing)
  func check(_ state: MicrophoneTestState, _ name: String) async {
    try? await Task.sleep(nanoseconds: 100_000_000)
    precondition(MicrophoneTestState(p) == state)
    snapshot(name)
  }
  p.auth = .authorized
  lab.available = true
  await check(.idle, "speech")
  lab.testing = true
  lab.recording = true
  p.working = true
  lab.seconds = 4
  lab.level = 0.625
  await check(.recording, "listening")
  lab.recording = false
  await check(.transcribing, "transcribing")
  lab.testing = false
  p.working = false
  lab.level = 0
  lab.seconds = 0
  lab.raw = "Halo, apakah suara saya terdengar jelas?"
  await check(.idle, "transcript")
  lab.raw = ""
  lab.detail = "Check your selected microphone and try again."
  await check(.idle, "mic-error")
  lab.detail = ""
  p.auth = .denied
  await check(.permission, "mic-permission")
  p.auth = .authorized
  p.o.mic = "missing-test-device"
  await check(.disconnected, "mic-disconnected")
  p.o.mic = ""
  lab.available = false
  await check(.unavailable, "mic-unavailable")
  p.loadingModel = defaultSpeechModel
  await check(.loading, "mic-loading")
  p.loadingModel = nil
  p.auth = auth
  lab.available = available
}

// Only target windows created by the isolated checks. No global pointer or keyboard events.
@MainActor func clickInCheckWindow(_ window: NSWindow, x: CGFloat, fromTop: CGFloat) {
  let point = NSPoint(x: x, y: window.contentView!.bounds.height - fromTop)
  for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
    let event = NSEvent.mouseEvent(
      with: type, location: point, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    NSApp.postEvent(event, atStart: false)
  }
}

@MainActor private func checkHistoryTabs(_ p: Preferences, window: NSWindow) async {
  let store = p.collection.store
  precondition(
    p.defaults !== UserDefaults.standard
      && store.directory.deletingLastPathComponent().standardizedFileURL.path
        == FileManager.default.temporaryDirectory.path
  )
  defer { try? FileManager.default.removeItem(at: store.directory) }
  await p.collection.settle()
  p.history = (0..<32).map {
    Phrase(source: "Example \($0)", output: "Testing", language: "English")
  }
  for phrase in p.history {
    let row = Example.make(
      phrase, options: p.o, localDigest: "fixture", raw: "Testing",
      system: "fixture", match: .unknown, verified: true, origin: .typed)
    try! store.save(row, inserting: true)
  }
  p.collection.setEnabled(true)
  await p.collection.settle()
  let view = window.contentView!
  func lists(_ root: NSView) -> [NSScrollView] {
    if let scroll = root as? NSScrollView, (scroll.documentView?.frame.height ?? 0) > 900 {
      return [scroll]
    }
    return root.subviews.flatMap { lists($0) }
  }
  func pause() async {
    try? await Task.sleep(nanoseconds: 240_000_000)
    view.layoutSubtreeIfNeeded()
  }
  func select(_ saved: Bool) async {
    clickInCheckWindow(window, x: view.bounds.midX + (saved ? 60 : -60), fromTop: 26)
    await pause()
  }
  window.makeKeyAndOrderFront(nil)
  await pause()
  guard let recent = lists(view).first else { preconditionFailure("Missing Recent list") }
  recent.contentView.scroll(to: NSPoint(x: 0, y: 750))
  await pause()
  let recentY = recent.contentView.bounds.minY
  precondition(recentY > 0)
  await select(true)
  guard let saved = lists(view).first(where: { $0 !== recent }) else {
    preconditionFailure("Missing Training Examples list")
  }
  saved.contentView.scroll(to: NSPoint(x: 0, y: 470))
  await pause()
  let savedY = saved.contentView.bounds.minY
  precondition(savedY > 0)
  for _ in 0..<2 {
    await select(false)
    precondition(recent.window === window && abs(recent.contentView.bounds.minY - recentY) < 1)
    await select(true)
    precondition(saved.window === window && abs(saved.contentView.bounds.minY - savedY) < 1)
  }
  await select(false)
  var edited = p.history[9]
  edited.output = "Edited"
  p.updateHistory(edited)
  await pause()
  precondition(abs(recent.contentView.bounds.minY - recentY) < 1)
  p.remember(Phrase(source: "New", output: "New", language: "English"))
  await pause()
  precondition(recent.contentView.bounds.minY > 0)
  let before = p.history
  let grant = p.collection.permit
  p.collection.setDeveloperMode(false)
  await p.collection.settle()
  await pause()
  precondition(!p.collection.enabled && !p.collection.allowed(grant) && p.collection.hasData)
  precondition(!Preferences(defaults: p.defaults).collection.developerMode)
  precondition(lists(view).count == 1 && p.history.map(\.id) == before.map(\.id))
  p.collection.setDeveloperMode(true)
  await pause()
  await select(true)
  precondition(lists(view).count == 2 && p.collection.permit == nil)
  print("Passed Developer Mode visibility, opt-in, revocation and saved example retention")
  print("Passed independent History positions, repeated tab switches, editing and new arrivals")
}
