import AppKit
import Carbon.HIToolbox

extension Controller {
  @MainActor func checkDraftWorkflow() {
    precondition(item.menu == nil && item.button?.action == #selector(statusClick))
    precondition(item.button?.target === self)
    precondition(p.o.typingShortcut == .optionSpace)
    p.o.typingShortcut = .disabled
    precondition(Options.load(from: p.defaults).typingShortcut == .disabled)
    p.o.typingShortcut = .optionSpace
    checkBindings()
    checkDraftRegistration()
    let previous = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let clipboard = NSPasteboard.general.changeCount
    let draft = draftPopup
    let view = draft.editorSurface
    let mask = (view as! NSVisualEffectView).maskImage!
    precondition(mask.resizingMode == .stretch && mask.capInsets.top >= 21)
    let pixels = NSBitmapImageRep(data: mask.tiffRepresentation!)!
    precondition(pixels.colorAt(x: 0, y: 0)!.alphaComponent == 0)
    precondition(pixels.colorAt(x: pixels.pixelsWide / 2, y: pixels.pixelsHigh / 2)!.alphaComponent == 1)
    func snapshot(_ name: String) {
      guard let folder = ProcessInfo.processInfo.environment["HANASOU_POPUP_PREVIEW"] else {
        return
      }
      draft.panel.displayIfNeeded()
      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.cacheDisplay(in: view.bounds, to: rep)
      try! rep.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
    func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
      let event = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
        windowNumber: draft.panel.windowNumber, context: nil, characters: "\r",
        charactersIgnoringModifiers: "\r",
        isARepeat: false, keyCode: code)!
      draft.editor.keyDown(with: event)
    }
    p.working = true
    toggleDraft()
    precondition(!draft.panel.isVisible)
    p.working = false
    session.stage = .listening
    toggleDraft()
    precondition(!draft.panel.isVisible)
    session.stage = .idle
    if #available(macOS 27.0, *) {
      precondition(item.expandedInterfaceDelegate === self)
    }
    let idleLength = NSStatusItem.squareLength
    precondition(item.length == idleLength && item.button?.toolTip == nil)
    precondition(item.button?.image === Self.idleIcon && Self.idleIcon.isTemplate)
    statusClick(item.button!)
    precondition(item.button?.image != nil && item.button?.image !== Self.idleIcon)
    precondition(item.button?.title == "" && item.length == idleLength)
    precondition(draft.panel.isVisible && !draft.panel.ignoresMouseEvents)
    precondition(draft.panel.firstResponder === draft.editor && draft.editor.isEditable)
    snapshot("empty")
    // Replay the outside mouse-down before the menu bar mouse-up action.
    let button = item.button!
    precondition(button.showsFallbackHighlight == true)
    let rect = button.window!.convertToScreen(button.convert(button.bounds, to: nil))
    let center = NSPoint(x: rect.midX, y: rect.midY)
    let finishSession = draft.onAnchorPress
    var repeats = 0
    draft.onAnchorPress = { repeats += 1 }
    draft.outsidePress(at: center)
    precondition(panel.interactive && repeats == 0)
    draft.outsidePress(at: center, repeatedPrimaryPress: true)
    precondition(repeats == 1)
    draft.onAnchorPress = finishSession
    statusClick(button)
    precondition(!panel.interactive && !panel.isVisible && button.showsFallbackHighlight == false)
    precondition(button.title.isEmpty && button.image === Self.idleIcon && item.length == idleLength)
    statusClick(button)
    draft.outsidePress(at: NSPoint(x: rect.minX - 100, y: rect.minY - 100))
    precondition(!panel.isVisible && button.showsFallbackHighlight == false)
    statusClick(button)
    print("Passed status press, release, reopen and outside dismissal")
    draft.editor.insertText("Halo", replacementRange: NSRange(location: 0, length: 0))
    p.interfaceLanguage = .indonesian
    precondition(button.toolTip == nil)
    precondition(draft.editor.string == "Halo" && button.accessibilityHelp()?.contains("Klik untuk menutup") == true)
    snapshot("draft-id")
    p.interfaceLanguage = .english
    precondition(draft.editor.string == "Halo" && panel.interactive)
    key(36, .shift)
    precondition(draft.editor.string == "Halo\n")
    key(53)
    precondition(!draft.panel.isVisible && button.showsFallbackHighlight == false)
    toggleDraft()
    precondition(draft.editor.string == "Halo\n")
    let sample = String(repeating: "Hai, apa kabar?\n", count: 45)
    draft.editor.insertText(sample, replacementRange: NSRange(location: 0, length: 5))
    precondition(
      draft.panel.frame.height < 300 && draft.editor.frame.height > draft.panel.frame.height)
    snapshot("long")
    key(53)
    precondition(!draft.panel.isVisible && button.showsFallbackHighlight == false)
    let phrase = Phrase(
      source: "Halo", output: "こんにちは", language: "Japanese", presetName: "Japanese Casual")
    result(phrase)
    precondition(panel.isVisible && panel.ignoresMouseEvents && !panel.isKeyWindow)
    precondition(button.showsFallbackHighlight == false)
    toggleDraft()
    precondition(panel.interactive && !session.visible && hide?.isValid != true)
    precondition(button.showsFallbackHighlight == true)
    precondition(
      draft.resultID == phrase.id && !draft.editor.isEditable && draft.editor.isSelectable)
    precondition(draft.editor.string.contains(phrase.output))
    snapshot("result")
    toggleDraft(showVoiceResult: false)
    precondition(draft.editor.string == sample && draft.editor.isEditable)
    toggleDraft()
    result(phrase)
    toggleDraft()
    p.forgetOverlay?(phrase.id)
    precondition(!draft.panel.isVisible && draft.resultID == nil)
    result(phrase)
    toggleDraft(showVoiceResult: false)
    precondition(draft.resultID == nil && panel.interactive && button.showsFallbackHighlight == true)
    precondition(draft.editor.string == sample && p.history.isEmpty)
    let record = draft.onRecord
    var starts = 0
    draft.onRecord = { starts += 1 }
    let microphone = view.subviews.compactMap { $0 as? NSButton }.first {
      $0.toolTip?.hasPrefix("Start recording") == true
    }
    microphone?.performClick(nil)
    precondition(starts == 1 && !panel.interactive && !panel.isVisible)
    draft.onRecord = record
    toggleDraft()
    precondition(draft.editor.string == sample)
    draft.hide()
    precondition(NSWorkspace.shared.frontmostApplication?.processIdentifier == previous)
    precondition(NSPasteboard.general.changeCount == clipboard)
    print(
      "Passed popup focus, drafts, keyboard, long text, voice handoff, busy guards, expiry cancellation, deletion and clipboard isolation"
    )
  }
}

private func checkDraftRegistration() {
  let registration = DraftHotKey()
  var count = 0
  var releases = 0
  registration.pressed = { count += 1 }
  registration.released = { releases += 1 }
  guard
    let selected = TypingShortcut.allCases.first(where: {
      $0 != .disabled && registration.register($0)
    })
  else {
    print("All typing chords unavailable, skipped registration test")
    return
  }
  defer { registration.invalidate() }
  precondition(!DraftHotKey.isAvailable(.legacy(selected)))
  precondition(DraftHotKey.isAvailable(.modifier(0x2000)))
  precondition(DraftHotKey.isAvailable(.off))
  func send(_ kind: Int) {
    var event: EventRef?
    precondition(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), 0, 0, &event) == noErr)
    defer { ReleaseEvent(event) }
    var token = EventHotKeyID(
      signature: 0x484E_5355, id: UInt32(TypingShortcut.allCases.firstIndex(of: selected)! + 1))
    precondition(
      SetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        MemoryLayout<EventHotKeyID>.size, &token) == noErr)
    SendEventToEventTarget(event, GetApplicationEventTarget())
  }
  send(kEventHotKeyPressed)
  send(kEventHotKeyPressed)
  send(kEventHotKeyReleased)
  send(kEventHotKeyPressed)
  precondition(count == 2 && releases == 1 && registration.held)
  send(kEventHotKeyReleased)
  send(kEventHotKeyReleased)
  precondition(releases == 2 && !registration.held)
  precondition(registration.register(.disabled))
  precondition(DraftHotKey.isAvailable(.legacy(selected)))
  print("Passed occupied and released shortcut checks and modifier-only bypass")
  send(kEventHotKeyPressed)
  precondition(count == 2)
  print(
    "Passed typing shortcut registration, synthetic press/release, repeat suppression and unregister",
    selected.rawValue)
}

private func checkBindings() {
  let systemChord = ShortcutBinding.legacy(.optionSpace)
  var system: [String: NSNumber] = [
    kHISymbolicHotKeyEnabled as String: true,
    kHISymbolicHotKeyCode as String: NSNumber(value: kVK_Space),
    kHISymbolicHotKeyModifiers as String: NSNumber(value: systemChord.modifiers),
  ]
  precondition(DraftHotKey.isSystemShortcut(systemChord, in: [system]))
  precondition(!DraftHotKey.isSystemShortcut(.legacy(.controlOptionSpace), in: [system]))
  system[kHISymbolicHotKeyEnabled as String] = false
  precondition(!DraftHotKey.isSystemShortcut(systemChord, in: [system]))
  var options = Options()
  for old in TypingShortcut.allCases {
    options.typingShortcut = old
    precondition(options.binding(.typing) == .legacy(old))
  }
  for (i, name) in shortcuts.enumerated() {
    options.shortcut = name
    precondition(
      options.binding(.hold).title == name && options.binding(.hold).pressed(in: masks[i]))
  }
  precondition(!options.binding(.handsFree).enabled)
  let recall = options.binding(.recall)
  precondition(recall.title == "⌥ R" && options.conflict(recall, for: .typing) == .recall)
  var upgrade = Options()
  upgrade.setBinding(recall, for: .typing)
  upgrade.normalize()
  precondition(upgrade.binding(.typing) == recall && !upgrade.binding(.recall).enabled)
  options.setBinding(.off, for: .recall)
  options.normalize()
  precondition(!options.binding(.recall).enabled)
  options.setBinding(Options().binding(.recall), for: .recall)
  let pair = ShortcutBinding.modifier(64 | 0x2000)
  precondition(!pair.pressed(in: 64) && !pair.pressed(in: 0x2000) && pair.pressed(in: 0x2040))
  options.setBinding(pair, for: .hold)
  options.setBinding(.legacy(.commandShiftSpace), for: .typing)
  precondition(options.conflict(.legacy(.commandShiftSpace), for: .handsFree) == .typing)
  func key(_ flags: NSEvent.ModifierFlags) -> ShortcutBinding? {
    let event = NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
      windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ",
      isARepeat: false, keyCode: UInt16(kVK_Space))!
    return ShortcutBinding.combination(event)
  }
  precondition(key([]) == nil && key(.shift) == nil)
  let chord = key([.command, .control])!
  precondition(chord.modifiers == UInt32(cmdKey | controlKey) && chord.keyCode == UInt16(kVK_Space))
  options.setBinding(chord, for: .handsFree)
  options.readingPriority = .roman
  let copy = try! JSONDecoder().decode(Options.self, from: JSONEncoder().encode(options))
  precondition(copy.bindings == options.bindings && copy.priority == .roman)
  options.setBinding(.off, for: .hold)
  precondition(!options.binding(.hold).pressed(in: 0x2040))
  func command(
    _ action: ShortcutAction, recording: Bool = false, handsFree: Bool = false,
    blocked: Bool = false, holding: Bool = false
  ) -> ShortcutCommand? {
    ShortcutCommand.resolve(
      action, holding: holding, recording: recording,
      handsFree: handsFree, blocked: blocked)
  }
  precondition(command(.recall) == .recall && command(.recall, recording: true) == nil)
  precondition(command(.handsFree) == .startHandsFree)
  precondition(command(.handsFree, recording: true, handsFree: true) == .stopHandsFree)
  precondition(command(.handsFree, recording: true) == nil)
  precondition(command(.hold, recording: true, handsFree: true) == nil)
  precondition(command(.hold) == .startHold && command(.typing) == .type)
  for action in ShortcutAction.allCases {
    precondition(command(action, blocked: true) == nil && command(action, holding: true) == nil)
  }
  print(
    "Passed shortcut migration, modifier pairs, chords, conflicts, persistence, hands-free and hold routing"
  )
}
