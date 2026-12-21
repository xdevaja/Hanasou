import AVFoundation
import AppKit
import SwiftUI

@MainActor final class ReviewDraft: ObservableObject {
  enum Step: String {
    case transcript = "Review Transcription"
    case training = "Review Example"
    case history = "Review History"
  }
  let step: Step
  let phrase: Phrase
  let audio: [Float]
  let labelSpeech, labelTranslation: Bool
  let clip: Data?
  private var player: AVAudioPlayer?
  @Published var translationExpanded: Bool {
    willSet {
      if !newValue, let editor = second.editor, let window = editor.window,
        window.firstResponder === editor
      {
        window.makeFirstResponder(first.editor)
      }
    }
  }
  let advanced: Example?
  var showsOutput: Bool { step == .history || (step == .training && labelTranslation) }
  @Published var match: SpeechMatch = .unknown
  @Published var verified = false
  let first = PromptInsertion()
  let second = PromptInsertion()
  @Published var source: String {
    didSet {
      match = .unknown
      verified = false
    }
  }
  @Published var output: String {
    didSet {
      verified = false
    }
  }
  @Published var playing = false
  @Published var playbackFailed = false
  private var engine: AVAudioEngine?

  init(
    _ step: Step, _ phrase: Phrase, audio: [Float] = [], labelSpeech: Bool = false,
    labelTranslation: Bool = false, clip: Data? = nil, advanced: Example? = nil
  ) {
    translationExpanded = !labelSpeech || phrase.typed == true
    self.clip = clip
    self.advanced = advanced
    self.labelSpeech = labelSpeech
    self.labelTranslation = labelTranslation
    self.step = step
    self.phrase = phrase
    self.audio = step == .transcript ? audio : []
    source = phrase.source
    output = phrase.output
  }
  var valid: Bool {
    !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && (!showsOutput || !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }
  var stale: Bool {
    step == .history && output == phrase.output
      && source != (phrase.verifiedFor ?? phrase.translationInput ?? phrase.source)
  }
  var translationStatus: ReviewStatus {
    if var row = advanced {
      row.revise(from: phrase, to: result, match: match, verified: verified)
      return row.translationStatus ?? .unreviewed
    }
    if verified {
      return output == (phrase.originalOutput ?? phrase.output) ? .verified : .corrected
    }
    return stale ? .changed : .unreviewed
  }

  var translationCaption: String {
    let status = translationStatus
    if !translationExpanded && (status == .changed || status == .unreviewed) { return ui("Optional") }
    return status.title
  }

  var translationNote: String? {
    guard translationExpanded, translationStatus == .changed else { return nil }
    if !labelTranslation { return ui("The translation may no longer match.") }
    return phrase.typed == true
      ? ui("You edited the original text. The translation may no longer match.")
      : ui("You edited the transcript. The translation may no longer match.")
  }

  var result: Phrase {
    var edited = phrase
    if step == .history {
      if source != phrase.source {
        edited.originalSource = phrase.originalSource ?? phrase.source
        edited.translationInput = phrase.translationInput ?? phrase.source
      }
      if output != phrase.output {
        edited.originalOutput = phrase.originalOutput ?? phrase.output
        edited.verifiedFor = source
      } else if verified {
        edited.verifiedFor = source
      }
    }
    edited.source = source
    edited.output = output
    return edited
  }

  func stop() {
    player?.stop()
    player = nil
    engine?.stop()
    engine = nil
    playing = false
  }

  func replayBuffer() -> AVAudioPCMBuffer? {
    guard !audio.isEmpty,
      let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
      let buffer = AVAudioPCMBuffer(
        pcmFormat: format, frameCapacity: AVAudioFrameCount(audio.count))
    else { return nil }
    buffer.frameLength = buffer.frameCapacity
    audio.withUnsafeBufferPointer {
      buffer.floatChannelData![0].update(from: $0.baseAddress!, count: audio.count)
    }
    return buffer
  }

  func togglePlayback() {
    if playing {
      stop()
      return
    }
    playbackFailed = false
    if let clip {
      guard let voice = try? AVAudioPlayer(data: clip), voice.play() else {
        playbackFailed = true
        return
      }
      player = voice
      playing = true
      Task { [weak self, weak voice] in
        while voice?.isPlaying == true { try? await Task.sleep(nanoseconds: 100_000_000) }
        if self?.player === voice { self?.playing = false }
      }
      return
    }
    guard let buffer = replayBuffer() else {
      playbackFailed = true
      return
    }
    let playback = AVAudioEngine()
    let player = AVAudioPlayerNode()
    playback.attach(player)
    playback.connect(player, to: playback.mainMixerNode, format: buffer.format)
    do {
      try playback.start()
      engine = playback
      playing = true
      player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) {
        [weak self, weak playback] _ in
        Task { @MainActor in
          guard let self, self.engine === playback else { return }
          self.stop()
        }
      }
      player.play()
    } catch {
      stop()
      playbackFailed = true
    }
  }
}

// A nonactivating key panel temporarily accepts typing without activating the
// app or changing focus in another app.
private final class ReviewPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

@MainActor final class ReviewWindow: NSObject, NSWindowDelegate {
  private(set) var draft: ReviewDraft?
  private var pending: CheckedContinuation<Phrase, Error>?
  private weak var inline: DraftPopup?
  private let panel = ReviewPanel(
    contentRect: NSRect(x: 0, y: 0, width: 520, height: 310),
    styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
    backing: .buffered, defer: false)

  func ask(_ item: ReviewDraft, in popup: DraftPopup? = nil, placement: OverlayPlacement? = nil)
    async throws -> Phrase
  {
    guard pending == nil else { throw CancellationError() }
    try Task.checkCancellation()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        pending = continuation
        draft = item
        if let popup {
          inline = popup
          let view = NSHostingView(
            rootView: InlineTranscript(
              draft: item,
              submit: { [weak self] in self?.submit() }, cancel: { [weak self] in self?.cancel() }))
          view.sizingOptions = []
          view.wantsLayer = true
          view.layer?.cornerRadius = 21
          view.layer?.cornerCurve = .continuous
          view.layer?.masksToBounds = true
          popup.showReview(
            view, size: NSSize(width: 426, height: 192),
            placement: placement, cancel: { [weak self] in self?.cancel() })
          if let editor = item.first.editor { popup.panel.makeFirstResponder(editor) }
          return
        }
        panel.delegate = self
        panel.title = item.labelSpeech ? ui("Review Recording") : ui(item.step.rawValue)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let compactHeight: CGFloat = 310
        let expandedHeight: CGFloat = 530
        let view = NSHostingView(
          rootView: ReviewForm(
            draft: item,
            submit: { [weak self] in
              self?.submit()
            }, cancel: { [weak self] in self?.cancel() }
          ) { [weak self] expanded in
            guard let self, self.draft === item, item.labelSpeech,
              let content = self.panel.contentView,
              content.bounds.height == (expanded ? compactHeight : expandedHeight)
            else { return }
            // Preserve the top edge and leave manually resized windows alone.
            var frame = self.panel.frame
            let delta = (expanded ? expandedHeight : compactHeight) - content.bounds.height
            frame.size.height += delta
            frame.origin.y -= delta
            self.panel.setFrame(
              self.panel.constrainFrameRect(frame, to: self.panel.screen), display: true)
          })
        view.sizingOptions = []
        panel.contentView = view
        let height: CGFloat =
          item.step == .transcript ? 270 : item.labelSpeech ? compactHeight : 460
        panel.contentMinSize = NSSize(width: 440, height: min(height, 310))
        panel.setContentSize(NSSize(width: max(520, panel.frame.width), height: height))
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        view.layoutSubtreeIfNeeded()
        let focus = item.first
        if let editor = focus.editor { panel.makeFirstResponder(editor) }
      }
    } onCancel: { [weak self, weak item] in
      Task { @MainActor in
        if self?.draft === item { self?.cancel() }
      }
    }
  }

  func submit() {
    guard let draft, draft.valid else { return }
    resolve(draft.result)
  }
  func cancel() { resolve(nil) }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    cancel()
    return false
  }

  private func resolve(_ result: Phrase?) {
    guard let callback = pending else { return }
    pending = nil
    draft?.stop()
    if let inline {
      self.inline = nil
      inline.hide()
    } else {
      panel.orderOut(nil)
      panel.contentView = nil
    }
    panel.undoManager?.removeAllActions()
    draft = nil
    if let result {
      callback.resume(returning: result)
    } else {
      callback.resume(throwing: CancellationError())
    }
  }
}

private struct ReviewForm: View {
  @ObservedObject var draft: ReviewDraft
  let submit: () -> Void
  let cancel: () -> Void
  let resize: (Bool) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          HStack {
            Text(verbatim: draft.phrase.historyTitle).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if !draft.audio.isEmpty || draft.clip != nil {
              Button(action: draft.togglePlayback) {
                Label(
                  draft.playing ? "Stop" : ui("Replay"),
                  systemImage: draft.playing ? "stop.fill" : "play.fill")
              }.buttonStyle(.borderless)
              let frames =
                draft.clip.map { DatasetClip(Data($0.prefix(42))).frames } ?? draft.audio.count
              Text(String(format: ui("%.1f s"), Double(frames) / 16000)).monospacedDigit()
            }
          }
          if draft.playbackFailed {
            Text(ui("Unable to play audio. Check your sound output.")).foregroundStyle(.secondary)
          }
          field(
            draft.phrase.typed == true ? ui("Typed text") : ui("Transcript"),
            $draft.source,
            draft.phrase.originalSource ?? draft.phrase.source, draft.first
          )
          if draft.labelSpeech {
            Toggle(
              ui("This matches what I said"),
              isOn: Binding(
                get: { draft.match == .verbatim }, set: { draft.match = $0 ? .verbatim : .unknown })
            )
          }
          if draft.showsOutput {
            if draft.labelTranslation {
              Divider()
              VStack(alignment: .leading, spacing: 0) {
                Button {
                  draft.translationExpanded.toggle()
                } label: {
                  HStack {
                    Image(systemName: draft.translationExpanded ? "chevron.down" : "chevron.right")
                      .font(.caption.bold()).frame(width: 12)
                    Text(ui("Translation")).fontWeight(.medium)
                    Spacer()
                    Text(draft.translationCaption).font(.callout).foregroundStyle(.secondary)
                  }.frame(minHeight: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(draft.translationExpanded ? ui("Expanded") : ui("Collapsed"))
                // Keep the editor mounted so closing the section preserves its selection and undo stack.
                translationFields.padding(.top, 8)
                  .frame(height: draft.translationExpanded ? nil : 0, alignment: .top)
                  .clipped()
                  .disabled(!draft.translationExpanded)
                  .allowsHitTesting(draft.translationExpanded)
                  .accessibilityHidden(!draft.translationExpanded)
              }.transaction {
                $0.disablesAnimations = true
                $0.animation = nil
              }
            } else {
              translationFields
            }
          }
        }.padding(2)
      }
      Divider()
      HStack {
        Button(ui("Cancel"), action: cancel).buttonStyle(.borderless).keyboardShortcut(.cancelAction)
        Spacer()
        Button(
          draft.step == .transcript ? ui("Translate") : ui("Save"),
          action: submit
        )
        .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(!draft.valid)
      }
    }.onChange(of: draft.translationExpanded) { _, expanded in resize(expanded) }
      .padding(18).background(Color(nsColor: .windowBackgroundColor)).tint(SettingsView.accent)
  }

  private var translationFields: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let note = draft.translationNote {
        Text(note).font(.callout).foregroundStyle(.secondary)
      }
      field(
        ui("Translation"), $draft.output, draft.phrase.originalOutput ?? draft.phrase.output,
        draft.second)
      if draft.labelTranslation {
        Toggle(ui("This translation is correct"), isOn: $draft.verified)
        Text(ui("Optional. Only confirm if you understand both languages."))
          .font(.callout).foregroundStyle(.secondary)
      }
    }
  }

  private func field(
    _ label: String, _ value: Binding<String>, _ original: String, _ focus: PromptInsertion
  ) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(label).fontWeight(.medium)
        if value.wrappedValue != original {
          Text(ui("Modified")).font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        Button(ui("Restore Original")) { value.wrappedValue = original }
          .buttonStyle(.link).disabled(value.wrappedValue == original)
      }
      EditableTextView(text: value, insertion: focus, label: label, submit: submit, cancel: cancel)
        .frame(height: 86)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.secondary.opacity(0.3)))
    }
  }
}
