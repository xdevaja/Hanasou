import AppKit

let workflowSuite = "com.devaja.hanasou.overlay.test." + UUID().uuidString

extension Controller {
  @MainActor func checkLiveWorkflow() {
    let initialFocus = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let initialClipboard = NSPasteboard.general.changeCount
    installOverlayWorkflow()
    precondition(p.lab.installed.isEmpty)
    loadInitialModel()
    precondition(!ready && !p.switching && menuStatus == "Speech model required")
    checkDraftWorkflow()
    checkVoicePopup()
    let rows = statusMenu.items
    let developerIndex = rows.firstIndex { $0.title == "Developer Mode" }!
    let developer = rows[developerIndex]
    precondition(developer.isHidden && !p.collection.developerMode)
    // Reproduce a forwarded right click that drops Option even while the key is down.
    prepareDeveloperItem(modifiers: [], held: [.option])
    precondition(!developer.isHidden && developer.state == .off)
    statusMenu.performActionForItem(at: developerIndex)
    precondition(p.collection.developerMode && !p.collection.enabled)
    prepareDeveloperItem(modifiers: [], held: [])
    precondition(developer.isHidden)
    prepareDeveloperItem(modifiers: [.option, .control], held: [])
    precondition(!developer.isHidden && developer.state == .on)
    statusMenu.performActionForItem(at: developerIndex)
    prepareDeveloperItem(modifiers: [.control], held: [.control])
    precondition(developer.isHidden && !p.collection.developerMode)
    precondition(rows.filter { !$0.isHidden }.suffix(2).map(\.title) == ["Settings…", "Quit"])
    ready = true
    p.auth = .authorized
    p.library.connection = .connected
    p.library.items = [LocalModel(name: defaultModel, size: 1, digest: "test")]
    p.o.source = "Indonesian"
    updateStatusMenu()
    precondition(menuStatus == "Ready" && item.button?.image === Self.idleIcon)
    let provider = rows[0]
    precondition(provider.title.contains("Qwen3 4B Instruct") && rows[1].isSeparatorItem)
    precondition(item.button?.accessibilityHelp()?.contains("Hold Right Option") == true)
    precondition(item.button?.accessibilityHelp()?.contains("Indonesian → Japanese") == true)
    let labels = rows.filter { $0.representedObject is String }
    precondition(labels.map(\.title) == p.o.presets.all.map { $0.name + " · " + $0.shortRoute })
    for row in labels {
      let label = row.attributedTitle!
      precondition(label.string == row.title)
      precondition(label.attribute(.foregroundColor, at: label.length - 1, effectiveRange: nil) != nil)
    }
    let initial = p.o
    p.o.presets.add("Cleanup", text: "Correct {source}", language: "English", input: "English")
    let cleanup = p.o.presets.selected
    p.o.presets.add("Detect", text: "Translate", language: "Japanese", input: "Auto-detect")
    p.o.presets.select(PromptPreset.casual.id)
    p.o.source = "Indonesian"
    opts = p.o
    session.stage = .transcribing
    menuNeedsUpdate(statusMenu)
    let presets = statusMenu
    precondition(presets.items.allSatisfy { $0.submenu == nil })
    precondition(presets.items.compactMap { $0.representedObject as? String } == p.o.presets.all.map(\.id))
    precondition(presets.items.first { $0.title.hasPrefix("Japanese Casual") }?.state == .on)
    let index = presets.items.firstIndex { $0.title.hasPrefix("Cleanup") }!
    precondition(presets.items[index].title.contains("EN → EN"))
    presets.performActionForItem(at: index)
    precondition(p.o.presets.selected == cleanup && p.o.source == "English" && p.o.target == "English")
    precondition(p.o.system() == "Correct English" && p.o.provider == initial.provider)
    precondition(opts.source == "Indonesian" && opts.target == "Japanese" && opts.prompt == initial.prompt)
    precondition(Preferences(defaults: p.defaults).o == p.o)
    session.stage = .idle
    presets.performActionForItem(at: presets.items.firstIndex { $0.title.hasPrefix("Detect") }!)
    precondition(p.o.source == "Auto-detect" && p.o.target == "Japanese")
    let formal = presets.items.firstIndex { $0.title.hasPrefix("English Formal") }!
    precondition(presets.items[formal].title.contains("ID → EN"))
    presets.performActionForItem(at: formal)
    precondition(p.o.source == "Indonesian" && p.o.target == "English" && p.o.presets.current == .formal)
    p.o = initial
    opts = initial
    p.auth = .authorized
    print("Passed menu preset actions, language links, same-language cleanup and in-flight isolation")
    p.o.provider = .cloudflare
    p.o.cloudConfigured = false
    precondition(menuStatus == "Account ID and token required")
    p.o.cloudConfigured = true
    p.o.fallbackEnabled = true
    p.cloudPause.record(.limited)
    updateStatusMenu()
    precondition(menuStatus == "Using Ollama fallback" && provider.title.contains("Ollama fallback"))
    p.library.items = []
    updateStatusMenu()
    precondition(menuStatus == "Speech ready" && provider.title.contains("Cloudflare"))
    p.library.items = [LocalModel(name: defaultModel, size: 1, digest: "test")]
    p.o.fallbackEnabled = false
    precondition(p.cloudPause.active() == nil)
    updateStatusMenu()
    precondition(menuStatus == "Speech ready" && provider.title.contains("Cloudflare"))
    p.auth = .denied
    updateStatusMenu()
    precondition(item.button?.accessibilityLabel()?.contains("Microphone access needed") == true)
    precondition(provider.title.contains("Cloudflare") && !provider.title.contains("Microphone"))
    p.auth = .authorized
    p.o = Options()
    p.loadingModel = defaultSpeechModel
    precondition(MicrophoneTestState(p) == .loading)
    p.loadingModel = nil
    precondition(MicrophoneTestState(p) == .unavailable)
    p.lab.available = true
    p.auth = .denied
    precondition(MicrophoneTestState(p) == .permission)
    p.auth = .authorized
    p.o.mic = "mock"
    p.mics = []
    precondition(MicrophoneTestState(p) == .disconnected)
    p.mics = [Mic(id: "mock", name: "Test", device: 1)]
    precondition(MicrophoneTestState(p) == .idle && p.o.mic == "mock")
    p.o.mic = ""
    p.lab.testing = true
    precondition(MicrophoneTestState(p) == .transcribing)
    p.lab.recording = true
    precondition(MicrophoneTestState(p) == .recording)
    updateStatusMenu()
    precondition(menuStatus == "Testing microphone…" && item.button?.title == "🔴")
    p.working = true
    p.lab.level = 0.8
    p.lab.seconds = 4
    // Closing Settings during a microphone test must release push-to-talk.
    tickTest()
    precondition(p.lab.detail.isEmpty && p.lab.level == 0 && p.lab.seconds == 0)
    precondition(!p.lab.recording && !p.lab.testing && !p.working && p.history.isEmpty)
    updateStatusMenu()
    let previewOptions = p.o
    for language in languages {
      let sample = OverlaySample.example(in: language)
      p.previewOverlay?(.phrase(sample))
      precondition(p.previewLanguage == language && p.o == previewOptions && p.history.isEmpty)
      let remaining = hide!.fireDate.timeIntervalSinceNow
      precondition(abs(remaining - previewOptions.displayTime(for: sample)) < 1)
    }
    expireOverlay()
    precondition(p.previewLanguage == nil)
    let example = OverlaySample.long.message(p.o)
    p.previewOverlay?(example)
    precondition(p.showingPreview && panel.ignoresMouseEvents && hide?.isValid == true)
    precondition(panel.reader.canvas?.lines.contains { $0.kind == .roman } == true)
    let firstTimer = hide
    p.o.romaji = false
    p.o.normalize()
    p.o.automaticDuration = false
    p.o.duration = 5
    p.previewOverlay?(example)
    precondition(firstTimer?.isValid == false && (4...5).contains(hide?.fireDate.timeIntervalSinceNow ?? 0))
    precondition(panel.reader.canvas?.lines.allSatisfy { $0.kind == .translation } == true)
    p.endOverlayPreview?()
    precondition(!p.showingPreview && !panel.isVisible && p.history.isEmpty)
    p.o = Options()
    p.previewOverlay?(example)
    expireOverlay()
    precondition(!p.showingPreview && !panel.isVisible)
    var a = Phrase(source: "test", output: "こんにちは", language: "Japanese")
    let b = Phrase(source: "test", output: "ありがとう", language: "Japanese")
    a.voiceStyle = "Friendly Polite"
    a.voiceSeconds = 0.85
    p.remember(a)
    p.previewOverlay?(example)
    result(a)
    precondition(!p.showingPreview && hide != nil)
    expireOverlay()
    recallTranslation(toggle: true)
    precondition(session.current?.id == a.id && liveVisible && panel.ignoresMouseEvents)
    let recalled = hide
    menuNeedsUpdate(statusMenu)
    let show = statusMenu.items.firstIndex { $0.action == #selector(showLastTranslation) }!
    precondition(!statusMenu.items[show].isHidden)
    statusMenu.performActionForItem(at: show)
    precondition(recalled?.isValid == false && hide?.isValid == true && liveVisible)
    recallTranslation(toggle: true)
    precondition(!panel.isVisible && !session.visible && p.history.count == 1)
    var typed = Phrase(source: "Halo", output: "Hello", language: "English")
    typed.typed = true
    p.remember(typed)
    recallTranslation(toggle: true)
    precondition(session.current?.id == typed.id && p.history.count == 2)
    typed.output = "Hi"
    p.updateHistory(typed)
    recallTranslation(toggle: true)
    precondition(session.current?.output == "Hi")
    p.deletePhrase(typed.id)
    toggleDraft(showVoiceResult: false)
    recallTranslation(toggle: true)
    precondition(panel.interactive && !session.visible)
    draftPopup.hide()
    recallTranslation(toggle: true)
    precondition(session.current?.id == a.id)
    session.stage = .listening
    precondition(recallCandidate == nil)
    precondition(item.button?.title == "🔴" && item.button?.accessibilityHelp()?.contains("Release") == true)
    precondition(item.length == NSStatusItem.squareLength && item.button?.toolTip == nil)
    handsFreeRecording = true
    updateStatusMenu()
    precondition(item.length == NSStatusItem.variableLength && item.button?.title == "🔴 Stop")
    precondition(item.button?.toolTip == nil)
    handsFreeRecording = false
    updateStatusMenu()
    precondition(item.length == NSStatusItem.squareLength && item.button?.title == "🔴")
    showSession()
    let capture = Capture()
    capture.pcm = Array(repeating: 0.12, count: 2400)
    cap = capture
    started = Date().addingTimeInterval(-3)
    tickOverlay()
    precondition(panel.reader.liveLevel! > 0 && panel.reader.liveSeconds! >= 3)
    precondition(
      panel.reader.canvas?.activity?.stage == .listening && session.current?.id == a.id)
    precondition(p.o.livePreview)
    liveText = LiveText(confirmed: "Sudah", provisional: "makan?")
    showSession()
    precondition(panel.reader.canvas?.lines.map { $0.content.string } == ["Sudah", "makan?"])
    p.o.livePreview = false
    showSession()
    precondition(!Preferences(defaults: p.defaults).o.livePreview)
    precondition(panel.reader.canvas?.lines.contains { $0.content.string == a.output } == true)
    liveText = LiveText()
    p.o.livePreview = true
    cap = nil
    session.stage = .transcribing
    precondition(item.button?.image !== Self.idleIcon)
    precondition(item.button?.image != nil && item.button?.accessibilityLabel()?.contains("Transcribing") == true)
    showSession()
    precondition(panel.reader.canvas?.activity?.stage == .transcribing)
    session.stage = .translating
    precondition(item.button?.image !== Self.idleIcon)
    precondition(item.button?.image != nil && item.button?.accessibilityLabel()?.contains("Translating") == true)
    showSession()
    precondition(panel.reader.canvas?.activity?.stage == .translating)
    session.stage = .localFallback
    precondition(item.button?.accessibilityLabel()?.contains("Using Ollama") == true && provider.title.contains("Ollama fallback"))
    showSession()
    precondition(panel.reader.canvas?.activity?.stage == .localFallback)
    p.remember(b)
    session.stage = .idle
    precondition(item.button?.image === Self.idleIcon && item.button?.title == "")
    session.select(b, fallback: .limited)
    showSession()
    precondition(
      panel.reader.canvas?.lines.first?.content.string == "Ollama · Provider limit reached")
    result(b)
    precondition(session.fallback == nil)
    precondition(session.current?.id == b.id && p.history.count == 2 && hide != nil)
    p.deletePhrase(a.id)
    precondition(session.current?.id == b.id && p.history.count == 1)
    p.deletePhrase(b.id)
    recallTranslation(toggle: true)
    precondition(!session.visible && p.history.isEmpty && !panel.isVisible)
    print("Passed typed and spoken recall, timeout, menu restart, toggle, edits and deletion")
    p.remember(b)
    result(b)
    // Check expiration after a completed fade-in and an interrupted fade-out.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [self] in
      precondition(panel.isVisible && panel.alphaValue > 0.99)
      expireOverlay()
      result(b)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [self] in
        precondition(panel.isVisible && panel.alphaValue > 0.99)
        expireOverlay()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [self] in
          precondition(!panel.isVisible)
          result(b)
          p.clear()
          precondition(session.current == nil && !panel.isVisible)
          let focused = NSWorkspace.shared.frontmostApplication?.processIdentifier == initialFocus
          let unchanged = NSPasteboard.general.changeCount == initialClipboard
          print(
            "Passed menu status, preview updates, dismissal, synthetic meter, progress, history, fade interruption, expiration and clearing. Same focus",
            focused, "clipboard unchanged", unchanged)
          p.defaults.removePersistentDomain(forName: workflowSuite)
          exit(focused && unchanged ? 0 : 1)
        }
      }
    }
  }
}
