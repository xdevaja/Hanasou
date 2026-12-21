import SwiftUI

struct InlineTranscript: View {
  @ObservedObject var draft: ReviewDraft
  let submit: () -> Void
  let cancel: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(verbatim: draft.phrase.historyTitle).fontWeight(.semibold).lineLimit(1)
        Spacer()
        if draft.source != draft.phrase.source {
          Button(ui("Restore Original")) { draft.source = draft.phrase.source }.buttonStyle(.link)
        }
      }
      EditableTextView(
        text: $draft.source, insertion: draft.first, label: ui("Transcript"), submit: submit,
        cancel: cancel
      )
      .frame(maxHeight: .infinity)
      .clipShape(RoundedRectangle(cornerRadius: 9))
      HStack {
        Button(action: draft.togglePlayback) {
          Label(
            draft.playing ? "Stop" : ui("Replay"),
            systemImage: draft.playing ? "stop.fill" : "play.fill")
        }.buttonStyle(.borderless)
        Text(
          draft.playbackFailed
            ? ui("Playback failed") : String(format: ui("%.1f s"), Double(draft.audio.count) / 16000)
        )
        .monospacedDigit().foregroundStyle(.secondary)
        Spacer()
        Button(ui("Cancel"), action: cancel).keyboardShortcut(.cancelAction)
        Button(ui("Translate"), action: submit).keyboardShortcut(.defaultAction)
          .buttonStyle(.borderedProminent).disabled(!draft.valid)
      }
    }.padding(18).background(.regularMaterial)
  }
}
