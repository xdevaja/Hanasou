import AppKit

private final class DraftSurface: NSVisualEffectView {
  override var isFlipped: Bool { true }
}

private final class DraftEditor: NSTextView {
  var submit: (() -> Void)?
  var done: (() -> Void)?

  override func keyDown(with event: NSEvent) {
    if !hasMarkedText() {
      switch event.keyCode {
      case 53:
        done?()
        return
      case 36, 76:
        if event.modifierFlags.contains(.shift) && isEditable {
          insertNewline(nil)
        } else if !event.isARepeat {
          submit?()
        }
        return
      default: break
      }
    }
    super.keyDown(with: event)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
      switch event.charactersIgnoringModifiers {
      case "a": selectAll(nil)
      case "c": copy(nil)
      case "w": done?()
      case "x" where isEditable: cut(nil)
      case "v" where isEditable: pasteAsPlainText(nil)
      case "z" where isEditable: undoManager?.undo()
      default: return super.performKeyEquivalent(with: event)
      }
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}

// Reuse the same text view across openings to keep the draft, selection and undo history.
// A promoted voice result uses a separate read-only view and expires when dismissed.
final class DraftPopup: NSObject, NSTextViewDelegate {
  let panel: Panel
  private let surface = DraftSurface()
  var editorSurface: NSView { surface }
  private let header = NSTextField(labelWithString: "")
  private let hint = NSTextField(labelWithString: "")
  private let placeholder = NSTextField(labelWithString: "")
  private let settings = NSButton()
  private let action = NSButton()
  private let scroll = NSScrollView()
  private let draft = DraftEditor()
  private let resultView = DraftEditor()
  private var observers = [Any]()
  var onAnchorPress: (() -> Void)?
  private var inlineCancel: (() -> Void)?
  private var voicePlacement: OverlayPlacement?
  private let mic = NSButton()
  var onRecord: (@MainActor () -> Void)?
  private let picker = NSPopUpButton(frame: .zero, pullsDown: false)
  private let copyButton = NSButton()
  private let clearButton = NSButton()
  private let separator = NSBox()
  private let translated = NSScrollView()
  private var copiedTimer: Timer?
  private var requestID: UUID?
  var request: Task<Void, Never>?
  var onSubmit: ((String) -> Void)?
  var onPreset: ((String) -> Void)?
  private(set) var displayed: Phrase?
  var displayedID: UUID? { displayed?.id }
  private var pending: Bool { requestID != nil }
  private var hasText: Bool {
    !draft.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
  private var isError = false
  private var configure: (() -> Void)?
  private var choosing = false
  private(set) var resultID: UUID?
  var onSettings: (() -> Void)?
  var editor: NSTextView { resultID == nil ? draft : resultView }

  init(panel: Panel) {
    self.panel = panel
    super.init()
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.level = .statusBar
    panel.animationBehavior = .none
    panel.title = "Hanasou!"
    panel.isRestorable = false
    surface.material = .popover
    surface.blendingMode = .behindWindow
    surface.state = .active
    surface.wantsLayer = true
    let radius: CGFloat = 21
    surface.layer?.cornerRadius = radius
    surface.layer?.cornerCurve = .continuous
    surface.layer?.masksToBounds = true
    // Layer clipping alone leaves the behind-window material square. Give
    // AppKit the same continuous corners for its backdrop and window shadow.
    let cap = ceil(radius * 1.6)
    let side = 2 * cap + 1
    let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
      let shape = CALayer()
      shape.frame = rect
      shape.backgroundColor = CGColor(gray: 1, alpha: 1)
      shape.cornerRadius = radius
      shape.cornerCurve = .continuous
      shape.render(in: NSGraphicsContext.current!.cgContext)
      return true
    }
    mask.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
    mask.resizingMode = .stretch
    surface.maskImage = mask
    header.font = .systemFont(ofSize: 13, weight: .semibold)
    header.lineBreakMode = .byTruncatingMiddle
    hint.font = .systemFont(ofSize: 12)
    hint.textColor = .secondaryLabelColor
    placeholder.font = .systemFont(ofSize: 17)
    placeholder.textColor = .placeholderTextColor
    settings.title = ""
    settings.isBordered = false
    settings.contentTintColor = .secondaryLabelColor
    settings.target = self
    settings.action = #selector(openSettings)
    picker.isBordered = false
    picker.font = .systemFont(ofSize: 13, weight: .semibold)
    picker.target = self
    picker.action = #selector(selectPreset)
    picker.menu?.delegate = self
    separator.boxType = .separator
    clearButton.title = ""
    clearButton.target = self
    clearButton.action = #selector(newInput)
    copyButton.title = ""
    copyButton.target = self
    copyButton.action = #selector(copyOutput)
    mic.title = ""
    mic.target = self
    mic.action = #selector(startRecording)
    for button in [copyButton, clearButton, mic] {
      button.isBordered = false
      button.contentTintColor = .secondaryLabelColor
    }
    action.bezelStyle = .rounded
    action.target = self
    action.action = #selector(finish)
    translated.drawsBackground = false
    translated.hasVerticalScroller = true
    translated.autohidesScrollers = true
    translated.scrollerStyle = .overlay
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.scrollerStyle = .overlay
    for view in [draft, resultView] {
      view.drawsBackground = false
      view.font = .systemFont(ofSize: 17)
      view.textColor = .labelColor
      view.isVerticallyResizable = true
      view.isHorizontallyResizable = false
      view.autoresizingMask = .width
      view.textContainer?.widthTracksTextView = true
      view.textContainer?.lineFragmentPadding = 0
      view.done = { [weak self] in self?.hide() }
    }
    draft.submit = { [weak self] in self?.submit() }
    draft.isRichText = false
    draft.allowsUndo = true
    draft.delegate = self
    draft.isAutomaticQuoteSubstitutionEnabled = false
    draft.isAutomaticDashSubstitutionEnabled = false
    resultView.isEditable = false
    resultView.isSelectable = true
    for view: NSView in [
      header, picker, settings, hint, action, placeholder, scroll, translated, separator,
      copyButton, clearButton, mic,
    ] {
      surface.addSubview(view)
    }
    updateLanguage()
    NotificationCenter.default.addObserver(
      self, selector: #selector(layout),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
  }

  func updateLanguage(_ presets: PromptLibrary? = nil) {
    if let presets, panel.interactive { updatePicker(presets) }
    placeholder.stringValue = ui("Type something to translate…")
    settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: ui("Settings"))
    settings.toolTip = ui("Settings")
    picker.setAccessibilityLabel(ui("Translation preset"))
    clearButton.image = NSImage(
      systemSymbolName: "plus", accessibilityDescription: ui("New translation"))
    clearButton.toolTip = ui("New translation")
    copyButton.toolTip = ui("Copy translation")
    mic.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: ui("Start recording"))
    mic.toolTip = ui("Start recording. Click Stop in the menu bar to finish.")
    draft.setAccessibilityLabel(ui("Translation draft"))
    resultView.setAccessibilityLabel(ui("Translation"))
    layout()
  }

  @MainActor @objc private func startRecording() {
    guard !pending, resultID == nil, !draft.hasMarkedText() else { return }
    hide()
    onRecord?()
  }

  private func updatePicker(_ presets: PromptLibrary) {
    picker.removeAllItems()
    for preset in presets.all {
      let item = NSMenuItem(
        title: preset.displayName + " · " + preset.shortRoute, action: nil, keyEquivalent: "")
      item.representedObject = preset.id
      picker.menu?.addItem(item)
    }
    picker.selectItem(at: presets.all.firstIndex(where: { $0.id == presets.selected }) ?? 0)
  }

  func open(
    button: NSStatusBarButton, presets: PromptLibrary, result: Phrase?, options: Options,
    placement: OverlayPlacement? = nil, fallback: CloudInterruption? = nil
  ) {
    voicePlacement = placement
    panel.anchorButton = button
    updatePicker(presets)
    if let result {
      resultID = result.id
      header.stringValue = result.presetName ?? ui(result.language)
      header.toolTip = header.stringValue
      showOutput(result, options: options, copied: false)
    }
    presentEditor()
    if let fallback { message(result?.fallbackLabel ?? ("Ollama · " + ui(fallback.rawValue))) }
    watchOutside()
  }

  func showReview(
    _ view: NSView, size: NSSize, placement: OverlayPlacement?, cancel: @escaping () -> Void
  ) {
    voicePlacement = placement
    inlineCancel = cancel
    panel.beginEditing(view)
    panel.setFrame(frame(size), display: true)
    panel.makeKeyAndOrderFront(nil)
    view.layoutSubtreeIfNeeded()
    watchOutside()
  }

  // Status item events can arrive through a separate menu-bar window.
  func outsidePress(at point: NSPoint, repeatedPrimaryPress: Bool = false) {
    guard !choosing else { return }
    if let button = panel.anchorButton, let window = button.window,
      window.convertToScreen(button.convert(button.bounds, to: nil)).contains(point)
    {
      if repeatedPrimaryPress { onAnchorPress?() }
      return
    }
    hide()
  }

  private func watchOutside() {
    // AppKit may deliver the initiating global mouse-down after didBegin.
    let opened = ProcessInfo.processInfo.systemUptime
    if let outside = NSEvent.addGlobalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown],
      handler: { [weak self] event in
        self?.outsidePress(
          at: NSEvent.mouseLocation,
          repeatedPrimaryPress: event.type == .leftMouseDown && event.timestamp > opened
            && !event.modifierFlags.contains(.control))
      })
    {
      observers.append(outside)
    }
    if let local = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown],
      handler: { [weak self] event in
        if let self, !self.choosing, event.window !== self.panel,
          event.window !== self.panel.anchorButton?.window,
          event.window?.parent !== self.panel, event.window?.level != .popUpMenu
        {
          self.outsidePress(
            at: event.window?.convertPoint(toScreen: event.locationInWindow)
              ?? NSEvent.mouseLocation)
        }
        return event
      })
    {
      observers.append(local)
    }
  }

  private func presentEditor() {
    message(resultID == nil ? "" : ui("Voice translation"))
    translated.documentView = nil
    panel.beginEditing(surface)
    scroll.documentView = editor
    layout()
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(editor)
    editor.scrollRangeToVisible(editor.selectedRange())
  }

  @objc private func openSettings() {
    hide()
    onSettings?()
  }

  @objc func finish() {
    if resultID != nil {
      resultID = nil
      voicePlacement = nil
      discardOutput()
      presentEditor()
    } else if pending {
      cancel()
      layout()
      panel.makeFirstResponder(draft)
    } else {
      submit()
    }
  }

  func submit() {
    guard panel.interactive, panel.isVisible, displayed == nil, !pending, hasText,
      !draft.hasMarkedText()
    else {
      return
    }
    if let configure {
      configure()
    } else {
      onSubmit?(draft.string)
    }
  }

  @objc func selectPreset() {
    guard !pending, let id = picker.selectedItem?.representedObject as? String else { return }
    discardOutput()
    onPreset?(id)
    layout()
    panel.makeFirstResponder(draft)
  }

  @objc func newInput() {
    guard !pending, resultID == nil else { return }
    discardOutput()
    draft.string = ""
    draft.undoManager?.removeAllActions()
    layout()
    panel.makeFirstResponder(draft)
  }

  func beginRequest() -> UUID? {
    guard panel.interactive, panel.isVisible, !pending, resultID == nil else { return nil }
    discardOutput()
    let id = UUID()
    requestID = id
    draft.isEditable = false
    message(ui("Translating…"))
    layout()
    return id
  }

  func owns(_ id: UUID) -> Bool { requestID == id && panel.isVisible }

  func fallingBack(_ id: UUID, provider: String? = nil) {
    if owns(id) { message(provider.map { ui("Trying %@…", $0) } ?? ui("Using Ollama fallback…")) }
  }

  private func endRequest() {
    requestID = nil
    request = nil
    draft.isEditable = true
  }

  private func cancel() {
    request?.cancel()
    endRequest()
    message("")
  }

  private func message(_ text: String, error: Bool = false) {
    configure = nil
    isError = error
    hint.stringValue = text
    hint.toolTip = text.isEmpty ? nil : text
    hint.textColor = error ? .systemRed : .secondaryLabelColor
  }

  func clearConfigurationHint() {
    guard configure != nil else { return }
    message("")
    layout()
  }

  func needsConfiguration(_ reason: String, action: @escaping () -> Void) {
    endRequest()
    message(reason)
    configure = action
    hint.textColor = .systemOrange
    layout()
    panel.makeFirstResponder(draft)
  }

  func fail(_ reason: String) {
    endRequest()
    message(reason, error: true)
    layout()
    panel.makeFirstResponder(draft)
  }

  func complete(_ phrase: Phrase, options: Options, copied: Bool, fallback: Bool) {
    endRequest()
    message(phrase.fallbackLabel ?? (fallback ? ui("Ollama fallback") : ""))
    translated.documentView = resultView
    showOutput(phrase, options: options, copied: copied)
    layout()
    panel.makeFirstResponder(draft)
    resultView.scrollToBeginningOfDocument(nil)
  }

  private func showOutput(_ phrase: Phrase, options: Options, copied: Bool) {
    displayed = phrase
    var style = options.popupStyle(compact: voicePlacement == nil)
    style.overlayDesign.source = resultID != nil
    // Render the same reading lines at full size. Long interactive results scroll.
    style.placement.height = 100_000
    let canvas = OverlayCanvas(
      .phrase(phrase), options: style,
      limit: NSSize(width: resultWidth + 2 * style.placement.margin, height: 110_000))
    let text = NSMutableAttributedString()
    var bottom: CGFloat = 0
    for line in canvas.lines {
      let content = NSMutableAttributedString(attributedString: line.content)
      let range = NSRange(location: 0, length: content.length)
      let paragraph =
        (content.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?
        .mutableCopy() as? NSMutableParagraphStyle
      if text.length > 0 {
        text.append(NSAttributedString(string: "\n"))
        paragraph?.paragraphSpacingBefore = max(0, line.rect.minY - bottom)
      }
      if let paragraph { content.addAttribute(.paragraphStyle, value: paragraph, range: range) }
      let primary =
        line.kind == .roman
        ? options.priority == .roman
        : line.kind == .translation
          && (phrase.language != "Japanese" || !options.romaji || options.priority == .japanese)
      content.addAttribute(
        .foregroundColor,
        value: primary ? NSColor.labelColor : NSColor.labelColor.withAlphaComponent(0.76),
        range: range)
      text.append(content)
      bottom = line.rect.maxY
    }
    resultView.textStorage?.setAttributedString(text)
    resultView.setSelectedRange(NSRange(location: 0, length: 0))
    markCopied(copied)
  }

  @objc private func copyOutput() { copyTranslation(to: .general) }

  func copyTranslation(to board: NSPasteboard) {
    guard let displayed else { return }
    markCopied(ResultDelivery.copy(displayed.output, to: board))
  }

  private func markCopied(_ copied: Bool) {
    copiedTimer?.invalidate()
    copyButton.image = NSImage(
      systemSymbolName: copied ? "checkmark" : "doc.on.doc",
      accessibilityDescription: copied ? ui("Copied") : ui("Copy translation"))
    if copied {
      copiedTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
        self?.markCopied(false)
      }
    }
  }

  private func discardOutput() {
    copiedTimer?.invalidate()
    displayed = nil
    resultView.string = ""
    message("")
  }

  func hide() {
    guard panel.interactive || !observers.isEmpty else { return }
    for monitor in observers { NSEvent.removeMonitor(monitor) }
    observers.removeAll()
    let close = inlineCancel
    inlineCancel = nil
    voicePlacement = nil
    panel.endEditing()
    if let close {
      close()
      return
    }
    cancel()
    if displayed != nil && resultID == nil {
      draft.string = ""
      draft.undoManager?.removeAllActions()
    }
    resultID = nil
    discardOutput()
  }

  func textDidChange(_ notification: Notification) {
    discardOutput()
    layout()
  }

  private var resultWidth: CGFloat {
    guard let place = voicePlacement, resultID != nil else { return 426 }
    return min(place.width, place.bounds(place.area).width)
  }

  private func size(_ editor: NSTextView, in box: NSScrollView, top: CGFloat, limit: CGFloat) {
    box.frame = NSRect(x: 20, y: top, width: resultWidth - 40, height: 46)
    editor.setFrameSize(NSSize(width: box.contentSize.width, height: 46))
    guard let manager = editor.layoutManager, let container = editor.textContainer else { return }
    manager.ensureLayout(for: container)
    let used = max(
      46, ceil(max(manager.usedRect(for: container).maxY, manager.extraLineFragmentRect.maxY)) + 4)
    box.frame.size.height = min(limit, used)
    editor.frame.size.height = used
  }

  private func frame(_ size: NSSize) -> NSRect {
    guard let place = voicePlacement else { return panel.menuFrame(size) }
    return NSRect(origin: place.origin(size: size, in: place.area), size: size)
  }

  @objc private func layout() {
    guard panel.interactive else { return }
    if inlineCancel != nil {
      panel.setFrame(frame(panel.frame.size), display: true)
      return
    }
    let voice = resultID != nil
    let width = resultWidth
    let output = displayed != nil
    header.isHidden = !voice
    header.frame = NSRect(x: 18, y: 16, width: width - 74, height: 20)
    picker.isHidden = voice
    picker.isEnabled = !pending
    picker.toolTip = picker.titleOfSelectedItem
    picker.sizeToFit()
    picker.frame = NSRect(x: 12, y: 10, width: min(324, picker.frame.width + 6), height: 30)
    clearButton.isHidden = voice || draft.string.isEmpty || pending
    clearButton.frame = NSRect(x: 344, y: 9, width: 32, height: 32)
    settings.frame = NSRect(x: width - 48, y: 9, width: 34, height: 32)
    placeholder.frame = NSRect(x: 18, y: 48, width: 380, height: 26)
    placeholder.isHidden = voice || !draft.string.isEmpty
    size(editor, in: scroll, top: 48, limit: voice ? 270 : 144)
    var bottom = scroll.frame.maxY + 8
    translated.isHidden = voice || !output
    separator.isHidden = translated.isHidden
    if !translated.isHidden {
      separator.frame = NSRect(x: 20, y: bottom, width: 386, height: 1)
      size(resultView, in: translated, top: bottom + 14, limit: 210)
      bottom = translated.frame.maxY + 6
    }
    action.title =
      voice
      ? (draft.string.isEmpty ? ui("New draft") : ui("Return to draft"))
      : pending ? ui("Cancel") : configure != nil ? ui("Configure…") : isError ? ui("Retry") : ui("Translate")
    action.isHidden = output && !voice
    action.isEnabled = voice || pending || hasText
    action.sizeToFit()
    action.frame.origin = NSPoint(x: width - action.frame.width - 14, y: bottom)
    mic.isHidden = voice || output || pending || configure != nil
    mic.frame = NSRect(x: action.frame.minX - 34, y: bottom, width: 30, height: 27)
    copyButton.isHidden = !output
    copyButton.frame = NSRect(
      x: voice ? action.frame.minX - 34 : width - 48, y: bottom, width: 30, height: 27)
    let maxHint =
      (output ? copyButton.frame.minX : mic.isHidden ? action.frame.minX : mic.frame.minX) - 24
    let multiline = isError || configure != nil
    hint.maximumNumberOfLines = multiline ? 3 : 1
    hint.lineBreakMode = multiline ? .byWordWrapping : .byTruncatingTail
    let hintHeight =
      multiline
      ? min(
        50,
        ceil(hint.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: maxHint, height: 100)).height)
      ) : 20
    hint.frame = NSRect(x: 18, y: bottom + 6, width: maxHint, height: hintHeight)
    let height = bottom + max(action.frame.height, hintHeight + 6) + 12
    let target = frame(NSSize(width: width, height: height))
    if panel.frame != target {
      panel.setFrame(target, display: true)
      panel.invalidateShadow()
    }
  }
}

extension DraftPopup: NSMenuDelegate {
  func menuWillOpen(_ menu: NSMenu) { choosing = true }
  func menuDidClose(_ menu: NSMenu) { choosing = false }
}
