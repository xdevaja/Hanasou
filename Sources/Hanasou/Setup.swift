import SwiftUI

// Only navigation and language choices belong here. Never persist a draft key.
struct SetupProgress: Codable, Equatable {
  enum Step: Int, Codable, CaseIterable { case welcome, translation, voice, ready }
  var step = Step.welcome
  var source: String
  var target: String
  var route: String
  var typingOnly: Bool?
  var resume = true
  static let key = "setup.progress.v1"

  static func saved(_ defaults: UserDefaults) -> Self? {
    guard let data = defaults.data(forKey: key) else { return nil }
    return try? JSONDecoder().decode(Self.self, from: data)
  }

  static func shouldOpen(_ defaults: UserDefaults) -> Bool {
    if let progress = saved(defaults) { return progress.resume }
    return !defaults.bool(forKey: "hasOpenedSettings")
      && !defaults.bool(forKey: "preferences.v1") && defaults.data(forKey: "options.v3") == nil
  }

  func save(_ defaults: UserDefaults) {
    defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
  }
}

extension Options {
  mutating func applySetupPair(_ source: String, _ target: String) {
    guard self.source != source || self.target != target else { return }
    var library = presets
    if let match = library.all.first(where: { $0.source == source && $0.target == target }) {
      library.select(match.id)
    } else {
      let name = library.uniqueName(source + " → " + target)
      let prompt = source == target
        ? "Polish the input in {target}. Keep its meaning and tone. Return only the revised text."
        : PromptPreset.informal.text
      library.store(PromptPreset(
        id: UUID().uuidString, name: name, text: prompt, language: target,
        inputLanguage: source, cleanupEnabled: true))
    }
    presets = library
  }
}

@MainActor final class Setup: ObservableObject {
  let p: Preferences
  @Published var progress: SetupProgress {
    didSet { progress.save(p.defaults) }
  }
  @Published var showGemini = false
  @Published var key = ""
  @Published var error = ""
  @Published var testing = false
  private var test: Task<Void, Never>?
  private var finished = false
  var close: (Bool) -> Void = { _ in }

  init(_ preferences: Preferences) {
    p = preferences
    let defaults = preferences.defaults
    let options = preferences.o
    let fresh = SetupProgress.shouldOpen(defaults)
    var state = SetupProgress.saved(defaults) ?? SetupProgress(
      source: options.source, target: options.target,
      route: fresh ? TranslationProvider.groq.rawValue : options.providerID)
    if !state.resume {
      // Changes made in Settings after skipping take precedence.
      state.source = options.source
      state.target = options.target
      if options.provider != .ollama || state.step == .voice || state.step == .ready {
        state.route = options.providerID
      }
    }
    if state.route != "add" && TranslationProvider(rawValue: state.route) == nil
      && !(options.profiles ?? []).contains(where: { $0.id == state.route }) {
      state.route = options.providerID
    }
    state.resume = true
    progress = state
    state.save(defaults)
  }

  var local: Bool { progress.route == TranslationProvider.ollama.rawValue }
  var gemini: Bool { progress.route == TranslationProvider.gemini.rawValue }
  var selectedProfile: ProviderProfile? {
    p.o.profiles?.first { $0.id == progress.route && $0.configured }
  }
  var configured: Bool {
    if local { return p.library.connection == .connected && p.library.has(p.o.model) }
    if progress.route == TranslationProvider.cloudflare.rawValue {
      return p.o.cloudConfigured ?? (p.o.savedCloudModel != nil)
    }
    return selectedProfile != nil
  }
  func choose(_ id: String) {
    error = ""
    key = ""
    progress.route = id
  }
  func selectLanguages() {
    if p.o.source != progress.source || p.o.target != progress.target {
      p.o.applySetupPair(progress.source, progress.target)
    }
    progress.step = .translation
  }
  func useConfigured() {
    guard configured else { return }
    p.chooseProvider(progress.route)
    progress.step = .voice
  }
  func testGemini(
    store: CloudKeychain = .shared,
    send: @escaping (URLRequest) async throws -> String = WorkersAI.send
  ) {
    guard !finished, !testing, gemini, !configured else { return }
    let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
    let profile = p.o.profiles?.first { $0.kind == .gemini } ?? ProviderProfile(.gemini)
    testing = true
    error = ""
    test = Task {
      defer { testing = false }
      do {
        let request = try profile.request(
          key: token, system: "Translate Indonesian to Japanese. Return only the Japanese translation.",
          input: "Halo")
        try Task.checkCancellation()
        _ = try await send(request)
        try Task.checkCancellation()
        var options = p.o
        try options.store(profile, key: token, in: store)
        options.revokeBackups(profile.id)
        p.health.replace(profile.id)
        p.o = options
        p.health.record(.connected, for: options.modelKey)
        key = ""
        showGemini = false
        progress.step = .voice
      } catch {
        if !Task.isCancelled { self.error = error.localizedDescription }
      }
    }
  }
  func cancelTest() {
    test?.cancel()
    key = ""
  }
  func finish(_ start: Bool) {
    guard !finished else { return }
    finished = true
    cancelTest()
    p.defaults.set(true, forKey: "hasOpenedSettings")
    if start {
      p.defaults.removeObject(forKey: SetupProgress.key)
    } else {
      progress.resume = false
    }
    close(start)
  }
}

extension Controller {
  @MainActor func openSetup(preview: Bool = false) {
    if let setupWindow {
      NSApp.activate(ignoringOtherApps: true)
      setupWindow.makeKeyAndOrderFront(nil)
      return
    }
    guard !p.working, !p.lab.testing, !p.lab.recording, p.sheet == nil,
      !p.promptEditorOpen, !p.recordingShortcut, !panel.interactive else { return }
    if let settings = window {
      settings.close()
      NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: settings)
      NotificationCenter.default.removeObserver(self, name: NSWindow.didMiniaturizeNotification, object: settings)
      settings.contentView = nil
      window = nil
    }
    let flow = Setup(p)
    setupFlow = flow
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 530, height: 482),
      styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    setupWindow = w
    w.title = ui("Set Up Hanasou!")
    w.titlebarAppearsTransparent = true
    w.titleVisibility = .hidden
    w.isReleasedWhenClosed = false
    w.contentView = NSHostingView(rootView: SetupView(flow: flow, p: p, lab: p.lab, lib: p.library))
    flow.close = { [weak self, weak w] start in
      guard let self else { return }
      let shouldClose = self.setupWindow != nil
      self.setupWindow = nil
      self.setupFlow = nil
      if shouldClose { w?.close() }
      if start { self.toggleDraft(showVoiceResult: false) }
    }
    w.delegate = self
    w.center()
    if preview {
      w.alphaValue = 0
      w.orderBack(nil)
      return
    }
    NSApp.activate(ignoringOtherApps: true)
    w.makeKeyAndOrderFront(nil)
  }
}

extension Controller: NSWindowDelegate {
  func windowWillClose(_ notification: Notification) {
    guard let w = notification.object as? NSWindow, w === setupWindow else { return }
    setupWindow = nil
    setupFlow?.finish(false)
    setupFlow = nil
  }
}
