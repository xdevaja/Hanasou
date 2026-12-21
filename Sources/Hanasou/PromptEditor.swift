import AppKit
import SwiftUI

enum PromptPreview {
  static let tokens = ["{source}", "{target}"]
  static func validate(_ prompt: String, target: String) -> [String] {
    guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return [ui("Empty prompt. Enter text to save your prompt.")]
    }
    let known = tokens + ["{sourceCode}", "{targetCode}"]
    var unknown = [String]()
    for match in prompt.matches(of: #/\{[A-Za-z_][A-Za-z0-9_ -]*\}/#) {
      let token = String(match.output)
      if !known.contains(token) && !unknown.contains(token) {
        if unknown.count == 3 {
          unknown.append("…")
          break
        }
        unknown.append(token.count > 40 ? String(token.prefix(40)) + "…" : token)
      }
    }
    var messages = [String]()
    if !unknown.isEmpty {
      messages.append(
        ui("Unrecognized placeholders stay as written — ") + unknown.joined(separator: ", "))
    }
    if !prompt.contains("{target}") && !prompt.contains("{targetCode}") {
      messages.append(
        ui("Check that your prompt matches ") + ui(target) + ui(". Use {target} to follow the output language.")
      )
    }
    return messages
  }
}

// Retain the editor's selection when focus moves to a placeholder button.
@MainActor final class PromptInsertion {
  weak var editor: NSTextView?
  func insert(_ token: String) {
    guard let editor, editor.isEditable else { return }
    let selection = editor.selectedRange()
    editor.window?.makeFirstResponder(editor)
    editor.insertText(token, replacementRange: selection)
    editor.scrollRangeToVisible(editor.selectedRange())
  }
}

struct EditableTextView: NSViewRepresentable {
  @Binding var text: String
  let insertion: PromptInsertion
  let label: String
  var submit: (() -> Void)?
  var cancel: (() -> Void)?

  final class Coordinator: NSObject, NSTextViewDelegate {
    var text: Binding<String>
    var submit: (() -> Void)?
    var cancel: (() -> Void)?
    func textView(_ textView: NSTextView, doCommandBy command: Selector) -> Bool {
      guard !textView.hasMarkedText() else { return false }
      if command == #selector(NSResponder.cancelOperation(_:)), let cancel {
        cancel()
        return true
      }
      if command == #selector(NSResponder.insertNewline(_:)), let submit {
        if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
          textView.insertNewlineIgnoringFieldEditor(nil)
        } else { submit() }
        return true
      }
      return false
    }
    init(_ text: Binding<String>) { self.text = text }
    func textDidChange(_ notification: Notification) {
      guard let editor = notification.object as? NSTextView else { return }
      text.wrappedValue = editor.string
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator($text) }
  // The document grows inside the scroll view, never in the window layout.
  func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize?
  {
    proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 180))
  }
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    let editor = scroll.documentView as! NSTextView
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = false
    if submit != nil {
      scroll.autohidesScrollers = true
      scroll.scrollerStyle = .overlay
    }
    editor.isVerticallyResizable = true
    editor.isHorizontallyResizable = false
    editor.autoresizingMask = [.width]
    editor.textContainer?.widthTracksTextView = true
    editor.isRichText = false
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.isAutomaticTextReplacementEnabled = false
    editor.isAutomaticSpellingCorrectionEnabled = false
    editor.font = .systemFont(ofSize: submit == nil ? NSFont.systemFontSize : 16)
    editor.textContainerInset = NSSize(width: 5, height: 6)
    editor.allowsUndo = true
    editor.setAccessibilityLabel(label)
    editor.delegate = context.coordinator
    insertion.editor = editor
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let editor = scroll.documentView as? NSTextView else { return }
    context.coordinator.text = $text
    context.coordinator.submit = submit
    context.coordinator.cancel = cancel
    editor.isEditable = context.environment.isEnabled
    if editor.string != text {
      editor.undoManager?.removeAllActions(withTarget: editor)
      editor.string = text
      editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
      editor.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }
  }
}

struct PromptEditor<Action: View>: View {
  @Binding var text: String
  let options: Options
  let label: String
  @ViewBuilder let action: () -> Action
  @EditorState private var insertion = PromptInsertion()
  private func help(_ token: String) -> String {
    var example = options
    example.prompt = token
    let meaning = [
      "{source}": ui("Input language"), "{target}": ui("Output language"),
    ]
    return (meaning[token] ?? token) + "\n" + example.system()
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      EditableTextView(text: $text, insertion: insertion, label: label)
        .frame(minHeight: 140, maxHeight: .infinity).clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.secondary.opacity(0.25)))
      let warnings = PromptPreview.validate(text, target: options.target)
      if !warnings.isEmpty {
        let summary = warnings.joined(separator: " ")
        Label(summary, systemImage: "exclamationmark.triangle")
          .font(.callout).foregroundStyle(.secondary).lineLimit(2).help(summary)
      }
      HStack(spacing: 6) {
        Text(ui("Insert")).font(.callout).foregroundStyle(.secondary)
        ForEach(PromptPreview.tokens, id: \.self) { token in
          Button(token) { insertion.insert(token) }
            .font(.system(.callout, design: .monospaced)).buttonStyle(.bordered)
            .help(help(token)).accessibilityLabel(ui("Insert ") + token)
        }
        Spacer()
        action()
      }
    }
  }
}
