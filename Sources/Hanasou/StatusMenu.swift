import AVFoundation
import AppKit
import Combine

// Keyboard-opened panels and pre-27 systems have no AppKit expansion session.
// NSButton.highlight(true) alone doesn't persist in the rendered menu bar.
private final class StatusHighlight: NSView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func draw(_ dirtyRect: NSRect) {
    NSColor.labelColor.withAlphaComponent(0.12).setFill()
    let radius = bounds.height / 2
    NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
  }
}

extension NSStatusBarButton {
  var showsFallbackHighlight: Bool {
    get { subviews.first(where: { $0 is StatusHighlight })?.isHidden == false }
    set {
      if let mark = subviews.first(where: { $0 is StatusHighlight }) {
        mark.isHidden = !newValue
      } else if newValue {
        let mark = StatusHighlight(frame: bounds)
        mark.autoresizingMask = [.width, .height]
        mark.setAccessibilityElement(false)
        addSubview(mark)
      }
    }
  }
}

@available(macOS 27.0, *)
extension Controller: NSStatusItemExpandedInterfaceDelegate {
  func statusItem(_ statusItem: NSStatusItem, didBegin session: NSStatusItemExpandedInterfaceSession) {
    MainActor.assumeIsolated { activateStatusButton() }
    // Stop, blocked actions and closing a shortcut-opened draft need no session.
    if !panel.interactive && statusItem.expandedInterfaceSession === session { session.cancel() }
  }

  func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) {
    if panel.interactive { draftPopup.hide() }
  }
}

extension Controller {
  private var nativePopupActive: Bool {
    if #available(macOS 27.0, *) { return item.expandedInterfaceSession != nil }
    return false
  }

  private func popupChanged(_ open: Bool) {
    item.button?.showsFallbackHighlight = open && !nativePopupActive
    updateStatusMenu()
    if #available(macOS 27.0, *), !open {
      item.expandedInterfaceSession?.cancel()
    }
  }

  private var menuStage: VoiceStage {
    if p.lab.recording { return .listening }
    if p.lab.testing { return .transcribing }
    return session.stage
  }

  private var usingFallback: Bool {
    if session.stage != .idle { return session.stage == .localFallback }
    return !p.o.cloudFallbackEnabled && p.o.missingCredentials == nil && p.o.provider != .ollama && p.o.fallbackEnabled && p.cloudPause.active() != nil
      && p.library.connection == .connected && p.library.has(p.o.model)
  }

  var menuStatus: String {
    if p.lab.recording { return ui("Testing microphone…") }
    if menuStage != .idle { return menuStage.label + "…" }
    if p.working { return ui("Processing…") }
    if let missing = p.o.missingCredentials { return ui(missing.rawValue) }
    if !ready || p.switching { return p.speech }
    if p.auth != .authorized { return ui("Microphone access needed") }
    if p.sheet != nil { return ui("Close the settings sheet to speak") }
    if p.o.provider == .ollama || usingFallback {
      if p.library.connection != .connected { return p.library.status }
      if !p.library.has(p.o.model) { return ui("Choose a model in Translation → Provider") }
      return usingFallback ? ui("Using Ollama fallback") : ui("Ready")
    }
    if p.providerState == .unavailable { return ui("Last provider request failed") }
    if [.daily, .limited, .invalid, .missingModel].contains(p.providerState), p.health.date(p.o.modelKey) != nil {
      return ui(p.providerState.rawValue)
    }
    return p.providerState == .connected ? ui("Ready") : ui("Speech ready")
  }

  func updateStatusMenu() {
    guard let provider = statusMenu.items.first, let button = item.button else { return }
    let stage = menuStage
    let status = menuStatus
    let options = session.stage == .idle ? p.o : opts
    let route = ui(options.source) + " → " + ui(options.target)
    let shortcut: String
    if p.lab.testing {
      shortcut = ui("Microphone test")
    } else if stage == .listening {
      let toggle = options.binding(.handsFree)
      shortcut =
        handsFreeRecording
        ? (toggle.enabled && !p.shortcutConflicts.contains(.handsFree)
          ? ui("Press ") + toggle.title + ui(" or click Stop") : ui("Click Stop to finish"))
        : ui("Release ") + options.binding(.hold).title
    } else {
      shortcut = options.voiceHint
    }
    let model =
      usingFallback
      ? ui("Ollama fallback · ") + LocalModel.title(options.model)
      : options.providerName + " · " + options.translationModelTitle
    let header = "Hanasou!  ·  " + status
    let typing = p.o.binding(.typing)
    let key =
      !typing.enabled || p.shortcutConflicts.contains(.typing) ? "" : " (" + typing.title + ")"
    let expanded = panel.interactive
    let details = [
      shortcut + "  ·  " + route, model,
      handsFreeRecording
        ? ui("Right-click to cancel recording")
        : (expanded ? ui("Click to close") : ui("Click to type") + key) + ui(" · Right-click for menu"),
    ]
    let title = model.count > 52 ? String(model.prefix(49)) + "…" : model
    if provider.title != title { provider.title = title }
    let hint = title == model ? nil : model
    if provider.toolTip != hint { provider.toolTip = hint }
    let symbol: String?
    switch stage {
    case .idle: symbol = expanded ? "chevron.up" : nil
    case .listening: symbol = nil
    case .reviewing: symbol = "pencil"
    case .transcribing: symbol = "waveform"
    case .translating, .localFallback: symbol = "bubble.left.and.bubble.right"
    }
    let help = details.joined(separator: "\n")
    let label = expanded ? header + ui(" · Close popup") : header
    if button.accessibilityHelp() != help || button.accessibilityLabel() != label {
      button.setAccessibilityHelp(help)
      button.setAccessibilityLabel(label)
      // Only the hands-free Stop label needs more space.
      let length = stage == .listening && handsFreeRecording
        ? NSStatusItem.variableLength : NSStatusItem.squareLength
      if item.length != length { item.length = length }
      if stage == .listening {
        button.image = nil
        button.title = handsFreeRecording ? "🔴 Stop" : "🔴"
      } else {
        button.title = ""
        button.image = symbol.flatMap {
          NSImage(systemSymbolName: $0, accessibilityDescription: status)
        } ?? Self.idleIcon
      }
    }
  }

  @objc private func activatePreset(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String else { return }
    p.o.presets.select(id)
    updateStatusMenu()
  }

  private func populatePresets(_ menu: NSMenu) {
    for row in menu.items where row.action == #selector(activatePreset(_:)) {
      menu.removeItem(row)
    }
    let library = p.o.presets
    guard let separator = menu.items.firstIndex(where: { $0.isSeparatorItem }) else { return }
    let start = separator + 1
    for (offset, preset) in library.all.enumerated() {
      let name = preset.displayName.count > 36 ? String(preset.displayName.prefix(35)) + "…" : preset.displayName
      let label = NSMutableAttributedString(string: name)
      label.append(
        NSAttributedString(
          string: " · " + preset.shortRoute,
          attributes: [.foregroundColor: NSColor.secondaryLabelColor]))
      let row = menu.insertItem(
        withTitle: label.string,
        action: #selector(activatePreset(_:)), keyEquivalent: "", at: start + offset)
      row.attributedTitle = label
      row.toolTip = preset.displayName + " · " + preset.route
      row.setAccessibilityLabel(preset.displayName + ", " + ui(preset.source) + ui(" to ") + ui(preset.target))
      row.representedObject = preset.id
      row.target = self
      row.state = preset.id == library.selected ? .on : .off
    }
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    statusMenu.items.first { $0.action == #selector(discardRecording) }?.isHidden = cap == nil
    menu.items.first { $0.action == #selector(showLastTranslation) }?.isHidden = recallCandidate == nil
    populatePresets(menu)
    let access = AVCaptureDevice.authorizationStatus(for: .audio)
    if p.auth != access { p.auth = access }
    updateStatusMenu()
  }

  func menuWillOpen(_ menu: NSMenu) {
    guard p.o.provider == .ollama || usingFallback else { return }
    Task { @MainActor in
      if !p.library.scanning && !p.library.starting { await p.library.refresh() }
    }
  }

  @MainActor @objc private func viewUpdate() { p.updates.openRelease() }

  @MainActor func observeReleases(_ updates: ReleaseUpdates) {
    guard let row = statusMenu.items.first(where: { $0.action == #selector(viewUpdate) }) else { return }
    releaseUpdates = updates.$available.sink { [weak row] tag in row?.isHidden = tag == nil }
  }

  @MainActor func prepareDeveloperItem(
    modifiers: NSEvent.ModifierFlags, held: NSEvent.ModifierFlags
  ) {
    guard let row = statusMenu.items.first(where: { $0.action == #selector(toggleDeveloperMode) })
    else { return }
    row.isHidden = !modifiers.union(held).contains(.option)
    row.state = p.collection.developerMode ? .on : .off
  }

  @MainActor @objc private func toggleDeveloperMode() {
    let collection = p.collection
    guard !collection.deleting else { return }
    if collection.enabled {
      let alert = NSAlert()
      alert.messageText = ui("Turn off Developer Mode and stop collecting examples?")
      alert.informativeText = LocalCollection.stopMessage
      alert.addButton(withTitle: ui("Cancel"))
      alert.addButton(withTitle: ui("Turn Off")).hasDestructiveAction = true
      guard alert.runModal() == .alertSecondButtonReturn else { return }
    }
    collection.setDeveloperMode(!collection.developerMode)
  }

  @MainActor func rebuildStatusItems() {
    statusMenu.removeAllItems()
    let menu = statusMenu
    menu.delegate = self
    menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
    menu.addItem(.separator())
    menu.addItem(.separator())
    menu.addItem(
      withTitle: ui("Show Last Translation"), action: #selector(showLastTranslation), keyEquivalent: ""
    ).target = self
    let cancel = menu.addItem(
      withTitle: ui("Cancel Recording"), action: #selector(discardRecording), keyEquivalent: "")
    cancel.target = self
    cancel.isHidden = true
    let update = menu.addItem(
      withTitle: ui("Update Available…"), action: #selector(viewUpdate), keyEquivalent: "")
    update.target = self
    observeReleases(p.updates)
    menu.addItem(withTitle: ui("Settings…"), action: #selector(settings), keyEquivalent: ",").target =
      self
    let developer = menu.addItem(
      withTitle: ui("Developer Mode"), action: #selector(toggleDeveloperMode), keyEquivalent: "")
    developer.target = self
    developer.isHidden = true
    menu.addItem(withTitle: ui("Quit"), action: #selector(stop), keyEquivalent: "q").target = self
    populatePresets(menu)
    updateStatusMenu()
  }

  @MainActor func installStatusMenu() {
    rebuildStatusItems()
    item.button?.target = self
    item.button?.action = #selector(statusClick)
    panel.onInteractionChange = { [weak self] open in self?.popupChanged(open) }
    if #available(macOS 27.0, *) {
      item.expandedInterfaceDelegate = self
      item.button?.sendAction(on: .rightMouseUp)
      draftPopup.onAnchorPress = { [weak self] in
        self?.item.expandedInterfaceSession?.cancel()
      }
    } else {
      item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }
    draftPopup.onRecord = { [weak self] in self?.startVoice(handsFree: true) }
    draftPopup.onSubmit = { [weak self] text in self?.submitTyped(text) }
    draftPopup.onPreset = { [weak self] id in self?.p.o.presets.select(id) }
    draftPopup.onSettings = { [weak self] in self?.settings() }
    // Observe state transitions only. Audio levels and download progress change many times a second.
    menuUpdates = Publishers.MergeMany([
      p.objectWillChange.eraseToAnyPublisher(),
      p.lab.$recording.map { _ in () }.eraseToAnyPublisher(),
      p.lab.$testing.map { _ in () }.eraseToAnyPublisher(),
      p.library.$connection.map { _ in () }.eraseToAnyPublisher(),
      p.library.$items.map { _ in () }.eraseToAnyPublisher(),
      p.library.$starting.map { _ in () }.eraseToAnyPublisher(),
    ]).receive(on: DispatchQueue.main).sink { [weak self] in self?.updateStatusMenu() }
  }
}

extension Controller {
  @MainActor @objc func discardRecording() {
    guard let capture = cap else { return }
    cap = nil
    handsFreeRecording = false
    capture.stop()
    appleStream?.cancel()
    appleStream = nil
    stream?.cancel()
    stream = nil
    recording?.cancel()
    recording = nil
    liveText = LiveText()
    p.working = false
    session = OverlaySession()
    dismiss()
  }

  @MainActor @objc func statusClick(_ button: NSStatusBarButton) {
    let event = NSApp.currentEvent
    if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
      draftPopup.hide()
      // The menu bar can forward rightMouseUp without the held Option flag.
      prepareDeveloperItem(modifiers: event?.modifierFlags ?? [], held: NSEvent.modifierFlags)
      statusMenuOpen = true
      defer { statusMenuOpen = false }
      statusMenu.popUp(
        positioning: nil, at: NSPoint(x: 0, y: button.isFlipped ? button.bounds.maxY : 0),
        in: button)
    } else {
      activateStatusButton()
    }
  }

  @MainActor private func activateStatusButton() {
    if handsFreeRecording {
      finish(at: VoiceTiming.now, trigger: "button")
    } else {
      toggleDraft()
    }
  }

  func toggleDraft(showVoiceResult: Bool = true) {
    if let setupWindow {
      NSApp.activate(ignoringOtherApps: true)
      setupWindow.makeKeyAndOrderFront(nil)
      return
    }
    guard !p.recordingShortcut else { return }
    if session.stage == .reviewing {
      if showVoiceResult { draftPopup.hide() }
      return
    }
    if panel.interactive {
      if !showVoiceResult && draftPopup.resultID != nil {
        draftPopup.finish()
      } else {
        draftPopup.hide()
      }
      return
    }
    guard !statusMenuOpen, !p.working, !p.lab.testing, !p.lab.recording,
      p.sheet == nil, !p.promptEditorOpen, session.stage == .idle,
      let button = item.button
    else { return }
    let fallback = session.fallback
    let result = showVoiceResult && liveVisible && panel.isVisible ? session.current : nil
    if session.visible { session.hide() }
    dismiss()
    draftPopup.open(
      button: button, presets: p.o.presets, result: result, options: p.o,
      placement: result == nil ? nil : p.o.voicePlacement, fallback: result == nil ? nil : fallback)
  }
}
