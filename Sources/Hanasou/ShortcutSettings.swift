import AppKit
import SwiftUI

struct ShortcutSettings: View {
  @ObservedObject var p: Preferences
  @EditorState private var editing: ShortcutAction?

  var body: some View {
    Section {
      ForEach(ShortcutAction.allCases) { action in
        let binding = p.o.binding(action)
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(action.title)
            if p.shortcutConflicts.contains(action) {
              Text(ui("Shortcut unavailable. Choose another.")).foregroundStyle(.orange).font(.callout)
            } else {
              Text(action.hint).font(.callout).foregroundStyle(.secondary)
            }
          }
          Spacer()
          Button(binding.enabled ? binding.title : ui("+ Add")) {
            guard !p.working, !p.lab.testing, !p.lab.recording else { return }
            p.recordingShortcut = true
            editing = action
          }.accessibilityLabel(action.title + ", " + (binding.enabled ? binding.title : ui("Add")))
        }
      }
    } header: {
      Text(ui("Keyboard Shortcuts"))
    } footer: {
      Text(ui("Click a shortcut to change it."))
      if p.o.binding(.hold).sides != 0 {
        Text(ui("Other apps can also hear modifier keys alone. Use a different key for each app."))
      }
    }
    .disabled(p.working || p.lab.testing || p.lab.recording)
    .sheet(item: $editing, onDismiss: { p.recordingShortcut = false }) { action in
      ShortcutRecorder(p: p, action: action)
    }
    .onDisappear { p.recordingShortcut = false }
  }
}

private struct ShortcutRecorder: View {
  @ObservedObject var p: Preferences
  let action: ShortcutAction
  @Environment(\.dismiss) var dismiss
  @EditorState private var choice: ShortcutBinding?
  @EditorState private var warning: String?
  @EditorState private var monitor: Any?
  @EditorState private var activeSides: UInt64 = 0
  @EditorState private var capturedKey = false

  private var conflict: ShortcutAction? {
    choice.flatMap { p.o.conflict($0, for: action) }
  }

  private var instruction: String {
    if let warning { return warning }
    if let conflict { return ui("Already assigned to ") + conflict.title + "." }
    if let choice, choice.enabled {
      let hold = action == .hold ? choice : p.o.binding(.hold)
      let others = action == .hold ? [p.o.binding(.typing), p.o.binding(.handsFree), p.o.binding(.recall)] : [choice]
      if hold.sides != 0,
        others.contains(where: { $0.modifiers & hold.modifiers == hold.modifiers })
      {
        return
          ui("Use the opposite side of the keyboard for combinations that share a push-to-talk modifier.")
      }
    }
    if let choice, choice.sides != 0 { return ui("Other apps can also hear modifier keys alone. Use a different key for each app.") }
    return action == .hold
      ? ui("Hold one or two modifier keys, or press a key with ⌘, ⌥ or ⌃.")
      : ui("Press a key with ⌘, ⌥ or ⌃. You can also include Shift.")
  }

  var body: some View {
    VStack(spacing: 14) {
      Text(action.title).font(.headline)
      Text(choice.map { $0.enabled ? $0.title : ui("Off") } ?? ui("Press shortcut…"))
        .font(.title3.weight(.medium)).frame(maxWidth: .infinity, minHeight: 48)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
      Text(instruction).font(.callout).multilineTextAlignment(.center)
        .foregroundStyle(warning != nil || conflict != nil ? Color.orange : Color.secondary)
        .frame(height: 38)
      HStack {
        Button(ui("Clear")) { choose(.off) }.buttonStyle(.link)
        Button(ui("Restore Default")) { choose(Options().binding(action)) }.buttonStyle(.link)
        Spacer()
        Button(ui("Cancel")) { dismiss() }
        Button(ui("Save")) {
          if let choice {
            guard DraftHotKey.isAvailable(choice) else {
              warning = ui("Shortcut unavailable. Choose another.")
              return
            }
            p.o.setBinding(choice, for: action)
            dismiss()
          }
        }.buttonStyle(.borderedProminent)
          .disabled(choice == nil || conflict != nil || warning != nil || activeSides != 0)
      }
    }.padding(20).frame(width: 418)
      .onAppear {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
          guard NSApp.isActive, event.window?.sheetParent != nil, event.window === NSApp.keyWindow
          else { return event }
          if event.type == .flagsChanged {
            let sides = UInt64(event.modifierFlags.rawValue) & ShortcutBinding.sideMask
            if activeSides == 0 { capturedKey = false }
            if !capturedKey, sides.nonzeroBitCount > activeSides.nonzeroBitCount {
              if action == .hold && sides.nonzeroBitCount <= 2 {
                choose(.modifier(sides))
              } else {
                choice = nil
                warning = action == .hold ? ui("Use up to two modifiers or add a regular key.") : nil
              }
            }
            activeSides = sides
            return event
          }
          if event.isARepeat { return nil }
          if event.keyCode == 53 {
            dismiss()
            return nil
          }
          capturedKey = true
          if let binding = ShortcutBinding.combination(event) {
            choose(binding)
          } else {
            choice = nil
            warning = ui("Include Command, Option or Control with a supported key.")
          }
          return nil
        }
      }
      .onDisappear {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
      }
  }

  private func choose(_ binding: ShortcutBinding) {
    warning = nil
    choice = binding
  }
}
