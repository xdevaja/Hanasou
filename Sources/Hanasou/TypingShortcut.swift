import AppKit
import Carbon.HIToolbox

enum TypingShortcut: String, CaseIterable {
  case optionSpace = "⌥ Space"
  case commandShiftSpace = "⇧⌘ Space"
  case controlOptionSpace = "⌃⌥ Space"
  case disabled = "Off"

  var modifiers: UInt32 {
    switch self {
    case .optionSpace: return UInt32(optionKey)
    case .commandShiftSpace: return UInt32(cmdKey | shiftKey)
    case .controlOptionSpace: return UInt32(controlKey | optionKey)
    case .disabled: return 0
    }
  }
}

// Only register the chosen chord. No global monitoring of characters or keystrokes.
final class DraftHotKey {
  private var key: EventHotKeyRef?
  private var handler: EventHandlerRef?
  private let signature: UInt32
  init(signature: UInt32 = 0x484E_5355) { self.signature = signature }
  private(set) var held = false
  var released: (() -> Void)?
  private var generation: UInt32 = 0
  var pressed: (() -> Void)?

  func register(_ shortcut: TypingShortcut) -> Bool {
    register(.legacy(shortcut))
  }

  func register(_ shortcut: ShortcutBinding) -> Bool {
    invalidate()
    guard let code = shortcut.keyCode else { return true }
    generation &+= 1
    var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
    }
    let target = GetApplicationEventTarget()
    let status = InstallEventHandler(
      target,
      { _, event, context in
        guard let event, let context else { return OSStatus(eventNotHandledErr) }
        let owner = Unmanaged<DraftHotKey>.fromOpaque(context).takeUnretainedValue()
        var id = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            == noErr,
          id.signature == owner.signature, id.id == owner.generation
        else {
          return OSStatus(eventNotHandledErr)
        }
        let down = GetEventKind(event) == kEventHotKeyPressed
        guard down != owner.held else { return noErr }
        owner.held = down
        if down { owner.pressed?() } else { owner.released?() }
        return noErr
      }, 2, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
    guard status == noErr,
      RegisterEventHotKey(
        UInt32(code), shortcut.modifiers,
        EventHotKeyID(signature: signature, id: generation), target, 0, &key) == noErr
    else {
      invalidate()
      return false
    }
    return true
  }

  func invalidate() {
    if let key { UnregisterEventHotKey(key) }
    if let handler { RemoveEventHandler(handler) }
    key = nil
    handler = nil
    held = false
  }

  deinit { invalidate() }
}
