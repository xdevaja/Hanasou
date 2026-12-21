import AppKit
import SwiftUI

enum PresetAction { case edit, new, duplicate }

@MainActor final class PromptWindow: NSObject, NSWindowDelegate, ObservableObject {
  let p: Preferences
  @Published var draft: PromptPreset {
    didSet { window?.isDocumentEdited = dirty }
  }
  private(set) var window: NSWindow?
  private var original: PromptPreset
  private var creating = false
  var dirty: Bool { draft != original || creating && !draft.text.isEmpty }
  var valid: Bool { p.o.presets.accepts(draft) }
  var preview: Options {
    var options = p.o
    options.source = draft.source
    options.target = draft.target
    options.prompt = draft.text
    return options
  }
  var japaneseWarning: Bool {
    draft.target != "Japanese"
      && (draft.factory?.target == "Japanese"
        || draft.text.contains("です・ます") || draft.text.contains("タメ口"))
  }

  init(p: Preferences) {
    self.p = p
    original = p.o.presets.current
    draft = original
  }
  func prepare(_ action: PresetAction) {
    let active = p.o.presets.current
    creating = action != .edit
    switch action {
    case .edit: original = active
    case .new, .duplicate:
      let duplicate = action == .duplicate
      original = PromptPreset(
        id: UUID().uuidString,
        name: duplicate ? p.o.presets.uniqueName(active.name + " Copy") : "",
        text: duplicate ? active.text : "", language: active.target, inputLanguage: active.source,
        cleanupEnabled: duplicate ? active.cleanup : false)
    }
    draft = original
  }
  func updateLanguage() {
    window?.title = creating ? ui("New Preset") : ui("Edit Preset")
  }
  func open(_ action: PresetAction = .edit) {
    if let window {
      window.makeKeyAndOrderFront(nil)
      if action == .edit && draft.id == p.o.presets.selected { return }
      let requested = p.o.presets.selected
      guard confirmClose() else { return }
      window.close()
      p.o.presets.select(requested)
    }
    prepare(action)
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 630, height: 540),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    w.title = action == .edit ? ui("Edit Preset") : ui("New Preset")
    w.isReleasedWhenClosed = false
    w.delegate = self
    let host = NSHostingView(rootView: PromptWindowView(p: p, session: self))
    host.sizingOptions = []
    w.contentView = host
    w.contentMinSize = NSSize(width: 500, height: 430)
    w.setContentSize(NSSize(width: 630, height: 540))
    w.center()
    if !CommandLine.arguments.contains("--check-provider") {
      w.setFrameAutosaveName("HanasouPromptEditor")
    }
    if let visible = (w.screen ?? NSScreen.main)?.visibleFrame {
      var frame = w.frame
      frame.size.width = min(frame.width, visible.width)
      frame.size.height = min(frame.height, visible.height)
      frame.origin.x = max(visible.minX, min(frame.minX, visible.maxX - frame.width))
      frame.origin.y = max(visible.minY, min(frame.minY, visible.maxY - frame.height))
      w.setFrame(frame, display: false)
    }
    window = w
    p.promptEditorOpen = true
    w.makeKeyAndOrderFront(nil)
  }

  @discardableResult
  func save() -> Bool {
    var library = p.o.presets
    guard library.store(draft) else { return false }
    p.o.presets = library
    prepare(.edit)
    return true
  }
  func saveAndClose() {
    if save() { window?.close() }
  }
  func confirmClose() -> Bool {
    guard dirty else { return true }
    window?.makeKeyAndOrderFront(nil)
    let alert = NSAlert()
    alert.messageText = ui("Save changes to this preset?")
    alert.informativeText =
      valid ? ui("Saving activates this preset.") : ui("Enter a unique name and a prompt to save.")
    alert.addButton(withTitle: ui("Save")).isEnabled = valid
    alert.addButton(withTitle: ui("Discard")).hasDestructiveAction = true
    alert.addButton(withTitle: ui("Cancel")).keyEquivalent = "\u{1b}"
    switch alert.runModal() {
    case .alertFirstButtonReturn: return save()
    case .alertSecondButtonReturn: return true
    default: return false
    }
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool { confirmClose() }
  func windowWillClose(_ notification: Notification) {
    p.promptEditorOpen = false
    window = nil
    prepare(.edit)
  }
}

private struct PromptWindowView: View {
  @ObservedObject var p: Preferences
  @ObservedObject var session: PromptWindow
  @EditorState private var preview = false
  @EditorState private var reviewed = false
  private var options: Options { session.preview }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(ui("Name"))
        TextField(ui("Preset name"), text: $session.draft.name).textFieldStyle(.roundedBorder)
      }
      if !session.draft.name.isEmpty
        && !p.o.presets.available(session.draft.name, excluding: session.draft.id)
        && !p.o.presets.all.contains(where: {
          $0.id == session.draft.id && $0.name == session.draft.name
        })
      {
        Text(ui("Choose a unique preset name.")).font(.callout).foregroundStyle(.secondary)
      }
      HStack(spacing: 12) {
        Picker(ui("Input language"), selection: $session.draft.source) {
          ForEach(["Auto-detect"] + languages, id: \.self) { Text(ui($0)).tag($0) }
        }.labelsHidden().frame(maxWidth: .infinity).help(ui("Input language"))
        Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityHidden(true)
        Picker(ui("Output language"), selection: $session.draft.target) {
          ForEach(languages, id: \.self) { Text(ui($0)).tag($0) }
        }.labelsHidden().frame(maxWidth: .infinity).help(ui("Output language"))
      }
      Toggle(ui("Clean up speech recognition errors"), isOn: $session.draft.cleanup)
      if session.japaneseWarning {
        Label(
          ui("Check the Japanese instructions and examples for this output language."),
          systemImage: "exclamationmark.triangle"
        )
        .font(.callout).foregroundStyle(.secondary).lineLimit(2)
      }
      HStack {
        Text("Prompt").fontWeight(.medium)
        Spacer()
        Button(ui("Preview")) { preview.toggle() }.keyboardShortcut("p", modifiers: [.command, .shift])
          .disabled(session.draft.text.isEmpty)
          .popover(isPresented: $preview, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
              Picker(ui("Transcript"), selection: $reviewed) {
                Text(ui("Automatic transcript")).tag(false)
                Text(ui("Reviewed")).tag(true)
              }.pickerStyle(.segmented).labelsHidden()
              ScrollView {
                Text(
                  verbatim: options.system(reviewed ? .reviewed : .automatic, draft: session.draft)
                ).textSelection(.enabled)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }.frame(height: 300)
            }.padding().frame(width: 430)
          }
      }
      PromptEditor(text: $session.draft.text, options: options, label: "Prompt") {
        Button(ui("Save"), action: session.saveAndClose)
          .keyboardShortcut("s").buttonStyle(.borderedProminent)
          .disabled(!session.dirty || !session.valid)
      }
    }.padding(20).tint(SettingsView.accent)
  }
}
