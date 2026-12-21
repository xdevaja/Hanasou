import AVFoundation
import AppKit
import Combine
import SwiftUI
import WhisperKit

final class Controller: NSObject, NSApplicationDelegate, NSMenuDelegate {
  let panel = Panel(
    contentRect: NSRect(x: 0, y: 0, width: 660, height: 196),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  let tr = Translator()
  let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  let p = Preferences(
    defaults: CommandLine.arguments.contains(where: { $0.hasPrefix("--check") })
      ? UserDefaults(suiteName: workflowSuite)! : .standard)
  var window: NSWindow?
  var setupWindow: NSWindow?
  var setupFlow: Setup?
  @MainActor lazy var promptEditor = PromptWindow(p: p)
  @MainActor lazy var review = ReviewWindow()
  var cap: Capture?
  var handsFreeRecording = false
  var down = false, ready = false
  var started = Date()
  var hide: Timer?
  var opts = Options()
  var recording: RecordingSession?
  var voiceTask: Task<Void, Never>?
  var speechRuns = 0
  var stream: LiveSpeech?
  var appleStream: AppleStream?
  var applePreparation: Task<Void, Never>?
  var liveText = LiveText()
  var translationSource = ""
  func display(
    _ s: String, _ sub: String = "", _ tag: String = "", _ hint: String = "", _ duration: Double = 5
  ) {
    present(
      .status(
        s, sub, tag.isEmpty ? p.o.route : tag,
        hint.isEmpty ? p.o.voiceHint : hint), duration: duration)
  }
  var liveVisible = false
  var lastMeter = 0.0
  var menuUpdates: AnyCancellable?
  var releaseUpdates: AnyCancellable?
  let statusMenu = NSMenu()
  lazy var draftPopup = DraftPopup(panel: panel)
  var hotKeys = [ShortcutAction: DraftHotKey]()
  var shortcutUpdates: AnyCancellable?
  var statusMenuOpen = false
  var session = OverlaySession() {
    didSet {
      if session.stage != oldValue.stage { updateStatusMenu() }
    }
  }
  func present(
    _ message: OverlayMessage, duration: Double, previewLanguage: String? = nil, timing: VoiceTiming? = nil
  ) {
    guard !panel.interactive else { return }
    hide?.invalidate()
    liveVisible = false
    p.previewLanguage = previewLanguage
    panel.present(message, p.o, timing: timing)
    if duration > 0 {
      let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
        self?.expireOverlay()
      }
      hide = timer
      RunLoop.main.add(timer, forMode: .common)
    }
  }
  func result(_ q: Phrase) {
    session.select(q)
    showSession()
  }
  @objc func settings() {
    if let setupWindow {
      NSApp.activate(ignoringOtherApps: true)
      setupWindow.makeKeyAndOrderFront(nil)
      return
    }
    draftPopup.hide()
    if session.stage == .idle {
      session.hide()
      dismiss()
    }
    if window == nil {
      let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
        styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
        defer: false)
      w.title = ui("Hanasou! Settings")
      w.isReleasedWhenClosed = false
      installSettingsToolbar(on: w)
      w.contentView = NSHostingView(rootView: SettingsView(p: p))
      w.contentMinSize = NSSize(width: 540, height: 455)
      w.setFrame(NSRect(x: 0, y: 0, width: 640, height: 560), display: false)
      w.center()
      if p.defaults === UserDefaults.standard {
        w.setFrameAutosaveName("HanasouSettings")
      }
      for name in [NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification] {
        NotificationCenter.default.addObserver(
          self, selector: #selector(closePreview), name: name, object: w)
      }
      window = w
    }
    if p.defaults !== UserDefaults.standard {
      window?.alphaValue = 0
      window?.orderBack(nil)
      return
    }
    p.refresh()
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    settings()
    return true
  }
  @MainActor func menus() {
    installStatusMenu()
    installMainMenu()
  }

  @MainActor private func refreshLanguage() {
    window?.title = ui("Hanasou! Settings")
    setupWindow?.title = ui("Set Up Hanasou!")
    if let window { installSettingsToolbar(on: window) }
    if p.promptEditorOpen { promptEditor.updateLanguage() }
    draftPopup.updateLanguage(p.o.presets)
    rebuildStatusItems()
    installMainMenu()
  }

  @MainActor private func installMainMenu() {
    let bar = NSMenu()
    let main = bar.addItem(withTitle: "Hanasou!", action: nil, keyEquivalent: "")
    let sub = NSMenu()
    sub.addItem(
      withTitle: ui("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    sub.addItem(withTitle: ui("Quit"), action: #selector(stop), keyEquivalent: "q").target = self
    main.submenu = sub
    let edit = bar.addItem(withTitle: ui("Edit"), action: nil, keyEquivalent: "")
    let menu = NSMenu(title: ui("Edit"))
    for (name, key) in [
      ("Undo", "z"), ("Redo", "Z"), ("Cut", "x"), ("Copy", "c"), ("Paste", "v"),
      ("Select All", "a"),
    ] {
      menu.addItem(
        withTitle: ui(name),
        action: NSSelectorFromString(name == "Select All" ? "selectAll:" : name.lowercased() + ":"),
        keyEquivalent: key)
    }
    edit.submenu = menu
    NSApp.mainMenu = bar
  }
  @MainActor private func editResult(_ phrase: Phrase, training: Example? = nil) {
    let collection = p.collection
    guard !p.working, !collection.deleting else { return }
    p.working = true
    Task { @MainActor in
      defer { p.working = false }
      let grant = collection.permit
      let existing: Example?
      if let training {
        guard (try? await collection.saved(phrase.id)) == training else { return }
        existing = training
      } else {
        existing = await collection.existing(phrase.id, grant: grant)
      }
      let clip = phrase.typed == true || !collection.developerMode ? nil : try? await collection.audio(phrase.id)
      let draft = ReviewDraft(
        training == nil ? .history : .training, phrase,
        labelSpeech: existing != nil && clip != nil, labelTranslation: existing?.translation != nil,
        clip: clip, advanced: training)
      if let existing, existing.transcript == phrase.source {
        draft.match = existing.match
        draft.verified =
          existing.translation?.text == phrase.output
          && existing.translation?.label == .verified
      }
      guard let edit = try? await review.ask(draft) else { return }
      if var row = draft.advanced {
        row.revise(from: phrase, to: edit, match: draft.match, verified: draft.verified)
        await collection.editSaved(row)
      } else if p.history.contains(where: { $0.id == edit.id }) {
        p.updateHistory(edit)
        if var row = existing {
          row.revise(from: phrase, to: edit, match: draft.match, verified: draft.verified)
          await collection.update(row, grant: grant)
        }
      }
    }
  }

  @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
    p.languageChanged = { [weak self] choice in
      InterfaceStrings.shared.language = choice
      self?.refreshLanguage()
    }
    panel.setup()
    panel.anchorButton = item.button
    menus()
    configureSpeech()
    p.changeEngine = { [weak self] in self?.changeEngine($0) }
    p.prepareApple = { [weak self] in self?.prepareApple(install: $0) }
    let collection = p.collection
    p.historyChanged = { [weak collection] ids, persist in
      MainActor.assumeIsolated { collection?.sync(ids, persist: persist) }
    }
    collection.sync(Set(p.history.map(\.id)), persist: p.o.save)
    p.reviewHistory = { [weak self] phrase in self?.editResult(phrase) }
    p.reviewExample = { [weak self] row in
      var phrase = Phrase(
        source: row.transcript, output: row.translation?.text ?? "",
        language: row.outputLanguage, originalSource: row.original,
        originalOutput: row.translation?.displayed, inputLanguage: row.inputLanguage)
      phrase.id = row.id
      phrase.typed = row.typed
      self?.editResult(phrase, training: row)
    }
    p.openSetup = { [weak self] in self?.openSetup() }
    p.openPromptEditor = { [weak self] action in self?.promptEditor.open(action) }
    p.previewOverlay = { [weak self] message in
      guard let self, !p.working else { return }
      guard case .phrase(let phrase) = message else { return }
      present(message, duration: p.o.displayTime(for: phrase), previewLanguage: phrase.language)
    }
    p.endOverlayPreview = { [weak self] in self?.closePreview() }
    p.switchModel = { [weak self] name in self?.load(name) }
    let args = CommandLine.arguments
    if args.contains("--check-apple-speech") {
      guard #available(macOS 26, *) else { exit(2) }
      Task { @MainActor in
        do {
          try await checkAppleSpeech(install: args.contains("--install-apple-speech"))
          exit(0)
        } catch {
          print("Apple Speech check failed", error)
          exit(1)
        }
      }
      return
    }
    if args.contains("--check-baseline") || args.contains("--check-stream")
      || args.contains("--check-integrated")
    {
      Task { @MainActor in
        do {
          if args.contains("--check-integrated") {
            try await checkIntegrated()
          } else if args.contains("--check-stream") {
            try await checkStreaming()
          } else {
            try await checkBaseline()
          }
          exit(0)
        } catch {
          print("Speech check failed", error)
          exit(1)
        }
      }
      return
    }
    if args.contains("--check-setup") {
      Task { @MainActor in
        do {
          try await checkSetup()
          exit(0)
        } catch {
          print("Setup check failed", error.localizedDescription)
          exit(1)
        }
      }
      return
    }
    if args.contains("--check-typed") {
      Task { @MainActor in
        do {
          try await checkTyped(live: args.contains("--live-local"))
          exit(0)
        } catch {
          print("Typed translation check failed", error)
          exit(1)
        }
      }
      return
    }
    if args.contains("--check-tuning") {
      Task { @MainActor in
        do {
          try await checkTuning()
          exit(0)
        } catch {
          print("Tuning failed", error)
          exit(1)
        }
      }
      return
    }
    if args.contains("--check-dataset") {
      Task { @MainActor in
        do {
          try await checkDataset()
          exit(0)
        } catch {
          print("Dataset checks failed", error)
          exit(1)
        }
      }
      return
    }
    if args.contains("--check-review") || args.contains("--check-collection") {
      Task { @MainActor in
        do {
          try await checkReview(collecting: args.contains("--check-collection"))
          exit(0)
        } catch {
          print("Review checks failed", error)
          exit(1)
        }
      }
      return
    }
    if args.contains("--check-history") {
      Task { @MainActor in
        await checkHistory(controller: self)
        exit(0)
      }
      return
    }
    if args.contains("--check-workflow") {
      checkLiveWorkflow()
      return
    }
    if args.contains("--check-overlay") {
      checkOverlayPanel()
      return
    }
    if args.contains("--benchmark-all") {
      Task { @MainActor in
        do {
          for name in variants.reversed() where Translator.installed(name) {
            try await tr.load(name)
            let (timing, text) = try await tr.benchmark()
            print(name, timing.summary, text)
            fflush(stdout)
            p.lab.save(timing, name: name)
            tr.kit = nil
          }
          UserDefaults.standard.synchronize()
          exit(0)
        } catch {
          print(error.localizedDescription)
          exit(1)
        }
      }
      return
    }
    if args.contains("--check-provider") {
      Task {
        do {
          try await checkProviderRouting(liveLocal: args.contains("--live-local"))
          exit(0)
        } catch {
          print(error.localizedDescription)
          exit(1)
        }
      }
      return
    }
    if args.contains("--check-translation") {
      Task { @MainActor in
        do {
          var o = Options()
          for preset in PromptPreset.builtIns {
            o.presets.select(preset.id)
            let q = try await Translation.translate(args.last!, o)
            print(preset.name, q.output, q.roman)
          }
          exit(0)
        } catch {
          print(error.localizedDescription)
          exit(1)
        }
      }
      return
    }
    if args.contains("--check") {
      check(args.last!)
      return
    }
    installOverlayWorkflow()
    installShortcuts()
    p.updates.schedule()
    let onboarding = SetupProgress.shouldOpen(p.defaults)
    if !onboarding && p.o.usesOllama { Task { @MainActor in await p.library.startup() } }
    if args.contains("--general") { p.page = .general }
    if args.contains("--speech") { p.page = .speech }
    if args.contains("--translation") { p.page = .translation }
    if args.contains("--appearance") { p.page = .appearance }
    if args.contains("--history") { p.page = .history }
    if !Set(args).isDisjoint(with: [
        "--settings", "--general", "--speech", "--translation", "--appearance", "--history",
      ])
    {
      settings()
      p.defaults.set(true, forKey: "hasOpenedSettings")
    } else if onboarding {
      openSetup()
    }
    loadInitialModel()
    let timer = Timer(
      timeInterval: 0.025, target: self, selector: #selector(poll), userInfo: nil, repeats: true)
    RunLoop.main.add(timer, forMode: .common)
  }
  func loadInitialModel() {
    if p.o.engine == .apple { prepareApple(); return }
    guard let name = ([p.o.whisper] + variants).first(where: p.lab.installed.contains) else {
      p.speechLabel = { ui("Speech model required") }
      return
    }
    load(name, initial: true)
  }
  func load(_ name: String, initial: Bool = false) {
    guard p.o.engine == .whisper, (!ready || !p.working), !p.switching, Translator.installed(name) else { return }
    p.loadingModel = name
    p.lab.failedModel = nil
    p.speechLabel = { ui("Loading ") + name + "…" }
    Task { @MainActor in
      let loadStart = VoiceTiming.now
      defer {
        if ready && p.lab.failedModel == nil {
          speechRuns = 0
          VoiceTiming.report(
            initial ? "startup" : "switch",
            [
              "load": VoiceTiming.now - loadStart, "sinceMain": VoiceTiming.now - appStart,
            ])
        }
        p.loadingModel = nil
        p.lab.available = ready
      }
      do {
        try await tr.load(name)
        ready = true
        p.o.whisper = name

        p.speechLabel = { name + ui(" is ready") }
      } catch {
        if initial && name != defaultSpeechModel && Translator.installed(defaultSpeechModel) {
          do {
            try await tr.load(defaultSpeechModel)
            p.o.whisper = defaultSpeechModel

            ready = true
          } catch {}
        }
        p.speechLabel = { [ready, current = p.o.whisper] in
          ready
            ? ui("Could not load ") + name + ui(". Using ") + current + "."
            : ui("Model unavailable. Try reloading.")
        }
        p.lab.failedModel = name
        display(ui("Speech model unavailable"), p.speech)
      }
    }
  }
  func check(_ path: String) {
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let count = NSPasteboard.general.changeCount
    Task { @MainActor in
      do {
        // Reuse only speech preferences. The check always uses local Ollama and test presets.
        var o = Options()
        o.source = "Auto-detect"
        if CommandLine.arguments.contains("--current-speech") {
          guard let data = UserDefaults.standard.data(forKey: "options.v3") else {
            throw Failure.message("No saved speech settings.")
          }
          let saved = try JSONDecoder().decode(Options.self, from: data)
          o.whisper = saved.whisper
          o.source = saved.source
        }
        print("WhisperKit", o.whisper, "·", o.source, "→", o.target, "·", o.translationLabel)
        try await tr.load(o.whisper)
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        guard file.length > 0, let frames = AVAudioFrameCount(exactly: file.length),
          let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames)
        else { throw Failure.message("Invalid audio length.") }
        try file.read(into: buf)
        let q = try await tr.process(samples16(buf), o)
        guard !q.roman.isEmpty else { throw Failure.message("Missing casual romaji.") }
        if CommandLine.arguments.contains("--both-presets") {
          var polite = o
          polite.presets.select(PromptPreset.polite.id)
          polite.source = o.source
          let other = try await Translation.translate(q.source, polite)
          guard !other.roman.isEmpty else { throw Failure.message("Missing polite romaji.") }
          print("Polite", other.output, other.roman)
        }
        result(q)
        print(o.presets.current.name, q.source, q.output, q.roman)
        try await Task.sleep(nanoseconds: 600_000_000)
        let focused = front == NSWorkspace.shared.frontmostApplication?.processIdentifier
        let unchanged = count == NSPasteboard.general.changeCount
        let passed =
          panel.isVisible && !panel.isKeyWindow && panel.ignoresMouseEvents
          && focused && unchanged && p.history.isEmpty
        print(
          "visible", panel.isVisible, "key", panel.isKeyWindow, "same focus", focused,
          "clipboard unchanged", unchanged, "history empty", p.history.isEmpty)
        exit(passed ? 0 : 1)
      } catch {
        print(error)
        exit(1)
      }
    }
  }
  @objc func closePreview() {
    guard p.showingPreview else { return }
    dismiss()
    if session.visible { showSession() }
  }
  @objc func dismiss() {
    guard !panel.interactive else { return }
    hide?.invalidate()
    p.previewLanguage = nil
    liveVisible = false
    panel.orderOut(nil)
  }
  @MainActor func applicationShouldTerminate(_ sender: NSApplication)
    -> NSApplication.TerminateReply
  {
    if p.promptEditorOpen && !promptEditor.confirmClose() { return .terminateCancel }
    setupFlow?.cancelTest()
    setupWindow?.delegate = nil
    Task { @MainActor in
      await p.collection.settle()
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
  @objc func stop() { NSApp.terminate(nil) }
  func applicationWillTerminate(_ notification: Notification) {
    for key in hotKeys.values { key.invalidate() }
    draftPopup.hide()
    p.library.cancel()
    p.lab.current?.cancel()
    applePreparation?.cancel()
    appleStream?.cancel()
    stream?.cancel()
    recording?.cancel()
    review.cancel()
    voiceTask?.cancel()
    cap?.engine.stop()
  }
  @MainActor @objc func poll() {
    let binding = (cap == nil ? p.o : opts).binding(.hold)
    let flags = CGEventSource.flagsState(.combinedSessionState).rawValue
    let held = binding.keyCode == nil ? binding.pressed(in: flags) : hotKeys[.hold]?.held == true
    let detected = VoiceTiming.now
    if p.lab.recording {
      down = held
      tickTest()
      return
    }
    tickOverlay()
    if cap != nil && shouldFinish(held: held, elapsed: Date().timeIntervalSince(started)) {
      finish(at: detected, trigger: held || handsFreeRecording ? "timeout" : "release")
    } else if let cap, let appleStream, !appleStream.paused {
      appleStream.feed(cap.unread(after: appleStream.consumed))
    } else if let cap, let stream, !stream.failed {
      let chunk = cap.unread(after: stream.pcm.consumed)
      if !chunk.isEmpty {
        stream.feed(chunk) { [weak self, weak stream] text in
          guard let self, let stream, self.stream === stream, self.session.stage == .listening,
            self.liveText != text
          else { return }
          self.liveText = text
          if self.p.o.livePreview {
            if !text.empty { self.session.hide() }
            self.showSession()
          }
        }
      }
    }
    defer { down = held }
    guard binding.keyCode == nil, held && !down, flags & ShortcutBinding.sideMask == binding.sides,
      !p.recordingShortcut, !p.working && p.sheet == nil,
      !panel.interactive, !statusMenuOpen
    else { return }
    startVoice(handsFree: false)
  }

  func shouldFinish(held: Bool, elapsed: TimeInterval) -> Bool {
    (!held && !handsFreeRecording) || elapsed >= Double(opts.length)
  }

  @MainActor func startVoice(handsFree: Bool) {
    guard setupWindow == nil, !p.recordingShortcut, !p.working, !p.lab.testing, !p.lab.recording, p.sheet == nil, cap == nil,
      !panel.interactive, !p.promptEditorOpen
    else { return }
    if let message = p.o.reconnectTitle {
      guard NSApp.modalWindow == nil else { return }
      let alert = NSAlert()
      alert.alertStyle = .informational
      alert.messageText = message
      alert.icon = NSImage(systemSymbolName: "key.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(paletteColors: [.systemOrange]))
      alert.addButton(withTitle: ui("Later"))
      alert.addButton(withTitle: ui("Configure…"))
      NSApp.activate(ignoringOtherApps: true)
      if alert.runModal() == .alertSecondButtonReturn {
        reconnectProvider(returnToDraft: false)
      }
      return
    }
    if !ready && p.o.engine == .apple {
      display(p.speech, ui("Settings → Speech → Engine"))
      return
    }
    if !ready && !p.switching && p.lab.installed.isEmpty {
      if p.lab.downloading != nil {
        display(ui("Downloading speech model…"))
        return
      }
      guard NSApp.modalWindow == nil else { return }
      let alert = NSAlert()
      alert.messageText = ui("Speech model required")
      alert.informativeText = ui("Download a speech model to use voice translation.")
      alert.addButton(withTitle: ui("Later"))
      alert.addButton(withTitle: ui("Speech Engine"))
      NSApp.activate(ignoringOtherApps: true)
      if alert.runModal() == .alertSecondButtonReturn {
        p.page = .speech
        p.speechPage = .engine
        settings()
        window?.toolbar?.selectedItemIdentifier = Page.speech.toolbarID
      }
      return
    }
    guard ready && !p.switching else {
      display(p.speech)
      return
    }
    if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.onetap.transcribe")
      .isEmpty
    {
      display(ui("Shortcut conflict"), ui("Quit One Tap Transcribe first."))
      return
    }
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .notDetermined:
      p.working = true
      Task { @MainActor in
        let ok = await AVCaptureDevice.requestAccess(for: .audio)
        self.p.working = false
        self.p.refresh()
        self.display(
          ok
            ? (handsFree
              ? ui("Ready — click the microphone again")
              : ui("Ready — ") + self.p.o.voiceHint)
            : ui("Enable Microphone in System Settings"))
      }
      return
    case .authorized: break
    default:
      display(ui("Microphone access needed"), ui("Privacy & Security → Microphone → Hanasou!"))
      return
    }
    p.collection.replayID = nil
    opts = p.o
    let attempt = RecordingSession(opts, grant: p.collection.permit)
    do {
      let c = Capture()
      try c.start(opts.mic)
      cap = c
      handsFreeRecording = handsFree
      session.hide()
      panel.reader.levels.removeAll()
      started = Date()
      p.working = true
      recording = attempt
      liveText = LiveText()
      if #available(macOS 26, *), opts.engine == .apple {
        appleStream = AppleStream(source: opts.source, rate: c.rate) { [weak self, weak attempt] text in
          guard let self, let attempt, self.recording === attempt, self.session.stage == .listening else { return }
          self.liveText = text
          if self.p.o.livePreview { self.showSession() }
        }
      } else {
        stream = LiveSpeech(kit: tr.kit, options: opts, rate: c.rate)
      }
      session.stage = .listening
      showSession()
    } catch {
      display(ui("Check your microphone"), ui("Select a microphone in Settings → Speech → Input."))
    }
  }
  @MainActor func finish(at detected: Double, trigger: String) {
    guard let c = cap, let attempt = recording, attempt.beginProcessing() else { return }
    cap = nil
    handsFreeRecording = false
    let apple = appleStream
    appleStream = nil
    let live = stream
    stream = nil
    let timing = VoiceTiming(trigger, start: detected)
    let start = VoiceTiming.now
    let audio = c.finish(timing: timing)
    timing.seconds["captureFinish"] = VoiceTiming.now - start
    session.stage = .transcribing
    showSession()
    voiceTask = Task { @MainActor in
      defer {
        liveText = LiveText()
        recording = nil
        voiceTask = nil
        p.working = false
      }
      do {
        try await processVoice(audio, attempt, timing, live: live, apple: apple)
      } catch {
        attempt.cancel()
        if Task.isCancelled || error is CancellationError {
          session.stage = .idle
          session.hide()
          dismiss()
          return
        }
        if session.stage == .transcribing && p.o.engine == .apple && p.o.source == attempt.options.source {
          prepareApple()
        }
        session.stage = .idle
        session.hide()
        display(ui("Try again"), error.localizedDescription)
      }
    }
  }

  @MainActor func processVoice(
    _ audio: [Float], _ attempt: RecordingSession, _ timing: VoiceTiming, live: LiveSpeech? = nil,
    apple: AppleStream? = nil
  )
    async throws
  {
    let start = VoiceTiming.now
    let opts = attempt.options
    speechRuns += 1
    let source: String
    if let apple {
      source = try await apple.finish(audio)
      timing.seconds["finalize_apple"] = VoiceTiming.now - start
    } else if let live {
      source = try await live.finish(audio) { try await self.tr.transcribe($0, opts) }
      timing.seconds["finalize_" + live.route] = VoiceTiming.now - start
    } else {
      source = try await tr.transcribe(audio, opts)
      timing.seconds[speechRuns == 1 ? "firstWhisper" : "repeatWhisper"] = VoiceTiming.now - start
    }
    try Task.checkCancellation()
    attempt.transcribed(source)
    try await translateFinal(attempt, timing, audio: audio)
  }

  @MainActor func askForReview(_ draft: ReviewDraft, timing: VoiceTiming, options: Options)
    async throws -> Phrase
  {
    session.stage = .reviewing
    session.hide()
    dismiss()
    let start = VoiceTiming.now
    defer { timing.seconds["review", default: 0] += VoiceTiming.now - start }
    let result = try await review.ask(draft, in: draftPopup, placement: options.voicePlacement)
    try Task.checkCancellation()
    return result
  }

  @MainActor func translateFinal(
    _ attempt: RecordingSession, _ timing: VoiceTiming, audio: [Float],
    board: NSPasteboard = .general,
    keychain: CloudKeychain = .shared,
    canFallback: Translation.FallbackProbe = LocalAPI.probe.canTranslate,
    remote: (URLRequest) async throws -> WorkersAI.Completion = WorkersAI.complete,
    local: Translation.LocalRequest = Ollama.measured
  ) async throws {
    let options = attempt.options
    guard let transcript = attempt.transcript else { throw CancellationError() }
    var draft = Phrase(
      source: transcript.current, output: "", language: options.target,
      presetName: options.presets.current.name, inputLanguage: options.source)
    let collection = p.collection
    if options.reviewTranscript {
      let editor = ReviewDraft(
        .transcript, draft, audio: audio)
      draft = try await askForReview(editor, timing: timing, options: options)
      attempt.correctTranscript(draft.source)
    }
    guard let input = attempt.prepareTranslation() else { throw CancellationError() }
    translationSource = input.text
    defer { translationSource = "" }
    session.stage = .translating
    showSession()
    var fallback: CloudInterruption?
    let sent = VoiceTiming.now
    let receipt = try await Translation.request(
      input.text, options, origin: input.origin, keychain: keychain, pause: nil, timing: timing,
      health: p.health, onCloud: { _ in self.session.stage = .translating },
      canFallback: canFallback,
      onFallback: { issue in
        fallback = issue
        self.session.stage = .localFallback
        self.showSession()
      },
      local: local, remote: remote)
    timing.seconds["translation"] = VoiceTiming.now - sent
    try Task.checkCancellation()
    attempt.translated(receipt.phrase, raw: receipt.raw ?? receipt.phrase.output)
    fallback = receipt.phrase.fallbackReason ?? fallback
    try Task.checkCancellation()
    guard let (claimed, request) = attempt.claimResult() else { throw CancellationError() }
    var q = claimed
    q.servedBy = receipt.phrase.servedBy
    q.fallbackFrom = receipt.phrase.fallbackFrom
    q.fallbackReason = receipt.phrase.fallbackReason
    q.speechEngine = options.engine
    q.voiceSeconds = VoiceTiming.now - timing.start
    p.remember(q)
    session.stage = .idle
    request.deliver(q.output, current: p.o, board: board)
    if options.reviewTranscript, let button = item.button {
      dismiss()
      session.hide()
      draftPopup.open(
        button: button, presets: p.o.presets, result: q, options: p.o,
        placement: options.voicePlacement, fallback: fallback)
      panel.displayIfNeeded()
      timing.presented(alpha: panel.alphaValue, didDraw: true)
    } else {
      session.select(q, fallback: fallback)
      showSession(timing: timing)
    }
    if let grant = attempt.grant, collection.allowed(grant) {
      let example = receipt.example(q, options: options)
      await collection.collect(example, grant: grant, samples: audio)
    }
  }
}
let appStart = VoiceTiming.now
if CommandLine.arguments.contains("--self-test") {
  checkSettings()
  exit(0)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if !CommandLine.arguments.contains(where: { $0.hasPrefix("--check") }) {
  if DiskImageInstall.isDiskImage(Bundle.main.bundleURL) {
    InterfaceStrings.shared.language = .system
    let installer = InstallDelegate()
    app.delegate = installer
    withExtendedLifetime(installer) { app.run() }
    exit(0)
  }
  InterfaceStrings.shared.language = .load(.standard)
}
let controller = Controller()
app.delegate = controller
app.run()
