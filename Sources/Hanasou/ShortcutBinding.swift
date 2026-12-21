import AppKit
import Carbon.HIToolbox
import Combine

enum ShortcutAction: String, CaseIterable, Identifiable {
  case typing, hold, handsFree, recall
  var id: String { rawValue }
  var title: String {
    switch self {
    case .recall: return ui("Show last translation")
    case .typing: return ui("Open typing popup")
    case .hold: return ui("Push to talk")
    case .handsFree: return ui("Hands-free recording")
    }
  }
  var hint: String {
    switch self {
    case .recall: return ui("Show or hide the latest translation.")
    case .typing: return ui("Show or hide the typing popup.")
    case .hold: return ui("Hold to speak, release to finish.")
    case .handsFree: return ui("Press once to start, again to finish.")
    }
  }
}

// Pure modifiers are side-specific. Carbon key combinations use either side.
struct ShortcutBinding: Codable, Equatable {
  let sides: UInt64
  let modifiers: UInt32
  let keyCode: UInt16?
  let name: String
  static let off = ShortcutBinding(sides: 0, modifiers: 0, keyCode: nil, name: "")
  static let keys: [(bit: UInt64, flag: UInt32, title: String)] = [
    (1, UInt32(controlKey), "Left Control"), (0x2000, UInt32(controlKey), "Right Control"),
    (32, UInt32(optionKey), "Left Option"), (64, UInt32(optionKey), "Right Option"),
    (2, UInt32(shiftKey), "Left Shift"), (4, UInt32(shiftKey), "Right Shift"),
    (8, UInt32(cmdKey), "Left Command"), (16, UInt32(cmdKey), "Right Command"),
  ]
  static let sideMask = keys.reduce(UInt64(0)) { $0 | $1.bit }
  static func modifier(_ sides: UInt64) -> Self {
    let selected = keys.filter { sides & $0.bit != 0 }
    return Self(
      sides: sides, modifiers: selected.reduce(0) { $0 | $1.flag },
      keyCode: nil, name: selected.map(\.title).joined(separator: " + "))
  }
  static func legacy(_ key: TypingShortcut) -> Self {
    key == .disabled
      ? .off : Self(sides: 0, modifiers: key.modifiers, keyCode: UInt16(kVK_Space), name: "Space")
  }
  var enabled: Bool { sides != 0 || keyCode != nil }
  var title: String {
    guard keyCode != nil else {
      return name.components(separatedBy: " + ").map { ui($0) }.joined(separator: " + ")
    }
    let glyphs = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
    return glyphs.filter { modifiers & UInt32($0.0) != 0 }.map { $0.1 }.joined() + " " + ui(name)
  }
  static func combination(_ event: NSEvent) -> Self? {
    let flags = event.modifierFlags
    var mask: UInt32 = 0
    if flags.contains(.command) { mask |= UInt32(cmdKey) }
    if flags.contains(.control) { mask |= UInt32(controlKey) }
    if flags.contains(.option) { mask |= UInt32(optionKey) }
    if flags.contains(.shift) { mask |= UInt32(shiftKey) }
    guard mask != 0, mask != UInt32(shiftKey) else { return nil }
    let label: String
    switch Int(event.keyCode) {
    case kVK_Space: label = "Space"
    case kVK_Return: label = "Return"
    case kVK_LeftArrow: label = "←"
    case kVK_RightArrow: label = "→"
    case kVK_UpArrow: label = "↑"
    case kVK_DownArrow: label = "↓"
    default:
      guard let char = event.characters(byApplyingModifiers: []), char.count == 1,
        char.unicodeScalars.allSatisfy({ $0.value >= 33 && $0.value < 0xf700 })
      else { return nil }
      label = char.uppercased()
    }
    return Self(sides: 0, modifiers: mask, keyCode: event.keyCode, name: label)
  }
  func overlaps(_ other: Self) -> Bool {
    enabled && other.enabled && keyCode == other.keyCode && modifiers == other.modifiers
      && sides == other.sides
  }
  func pressed(in flags: UInt64) -> Bool { sides != 0 && flags & sides == sides }
}

extension Options {
  func binding(_ action: ShortcutAction) -> ShortcutBinding {
    if let binding = bindings?[action.rawValue] { return binding }
    switch action {
    case .typing: return .legacy(typingShortcut)
    case .hold: return .modifier(mask)
    case .handsFree: return .off
    case .recall:
      return ShortcutBinding(sides: 0, modifiers: UInt32(optionKey), keyCode: UInt16(kVK_ANSI_R), name: "R")
    }
  }
  mutating func setBinding(_ binding: ShortcutBinding, for action: ShortcutAction) {
    if bindings == nil { bindings = [:] }
    bindings?[action.rawValue] = binding
  }
  var voiceHint: String {
    if binding(.hold).enabled { return ui("Hold ") + binding(.hold).title + ui(" to speak") }
    if binding(.handsFree).enabled { return ui("Press ") + binding(.handsFree).title + ui(" to speak") }
    return ui("Click the microphone in the typing popup")
  }
  func conflict(_ binding: ShortcutBinding, for action: ShortcutAction) -> ShortcutAction? {
    ShortcutAction.allCases.first { $0 != action && binding.overlaps(self.binding($0)) }
  }
}

enum ShortcutCommand: Equatable {
  case type, recall, startHold, startHandsFree, stopHandsFree

  static func resolve(
    _ action: ShortcutAction, holding: Bool, recording: Bool,
    handsFree: Bool, blocked: Bool
  ) -> Self? {
    guard !blocked else { return nil }
    if recording { return action == .handsFree && handsFree ? .stopHandsFree : nil }
    guard !holding else { return nil }
    switch action {
    case .recall: return .recall
    case .typing: return .type
    case .hold: return .startHold
    case .handsFree: return .startHandsFree
    }
  }
}

extension Controller {
  @MainActor func installShortcuts() {
    shortcutUpdates = p.$o.map { options in ShortcutAction.allCases.map { options.binding($0) } }
      .removeDuplicates().combineLatest(p.$recordingShortcut.removeDuplicates())
      .receive(on: DispatchQueue.main).sink { [weak self] bindings, editing in
        guard let self else { return }
        for key in hotKeys.values { key.invalidate() }
        down = true
        guard !editing else { return }
        var conflicts = Set<ShortcutAction>()
        for (index, action) in ShortcutAction.allCases.enumerated() {
          let binding = bindings[index]
          guard binding.keyCode != nil else { continue }
          let key = hotKeys[action] ?? DraftHotKey(signature: 0x484E_5355 + UInt32(index))
          key.pressed = { [weak self] in self?.triggerShortcut(action) }
          key.released = { [weak self] in
            guard let self, action == .hold, cap != nil, !handsFreeRecording else { return }
            finish(at: VoiceTiming.now, trigger: "release")
          }
          hotKeys[action] = key
          if !key.register(binding) { conflicts.insert(action) }
        }
        p.shortcutConflicts = conflicts
      }
  }

  @MainActor func triggerShortcut(_ action: ShortcutAction) {
    let flags = CGEventSource.flagsState(.combinedSessionState).rawValue
    guard
      let command = ShortcutCommand.resolve(
        action,
        holding: p.o.binding(.hold).pressed(in: flags), recording: cap != nil,
        handsFree: handsFreeRecording, blocked: p.recordingShortcut || statusMenuOpen)
    else { return }
    switch command {
    case .recall: recallTranslation(toggle: true)
    case .type: toggleDraft(showVoiceResult: false)
    case .startHold: startVoice(handsFree: false)
    case .startHandsFree: startVoice(handsFree: true)
    case .stopHandsFree: finish(at: VoiceTiming.now, trigger: "hands-free")
    }
  }
}
