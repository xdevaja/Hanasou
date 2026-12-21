import AVFoundation
import SwiftUI

struct ClipButton: View {
  @ObservedObject var collection: LocalCollection
  @Environment(\.isEnabled) private var enabled
  let id: UUID
  @EditorState private var player: AVAudioPlayer?
  @EditorState private var failed = false
  @EditorState private var request: UUID?

  private func stop() {
    request = nil
    if collection.replayID == id { collection.replayID = nil }
    player?.stop()
    player = nil
  }

  var body: some View {
    Button {
      if request != nil {
        stop()
        return
      }
      collection.replayID = id
      let token = UUID()
      request = token
      Task {
        let data = try? await collection.audio(id)
        guard request == token && collection.replayID == id else { return }
        guard let data, let voice = try? AVAudioPlayer(data: data), voice.play() else {
          stop()
          failed = true
          return
        }
        player = voice
        while request == token && voice.isPlaying {
          try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if request == token { stop() }
      }
    } label: {
      Label(
        request == nil ? ui("Play") : "Stop", systemImage: request == nil ? "play.fill" : "stop.fill")
    }
    .buttonStyle(.borderless)
    .onChange(of: collection.replayID) { _, current in if current != id { stop() } }
    .onChange(of: enabled) { _, active in if !active { stop() } }
    .onDisappear { stop() }
    .alert(ui("Couldn’t play this recording."), isPresented: $failed) { Button(ui("OK")) {} }
  }
}

struct DatasetView: View {
  @ObservedObject var p: Preferences
  @ObservedObject var collection: LocalCollection
  var active = true
  @EditorState private var loadedRevision: Int?
  @EditorState private var catalog = DatasetCatalog()
  @EditorState private var query = ""
  @EditorState private var selected: ExampleSheet?
  @EditorState var developer = false
  @EditorState private var filters = ReviewFilters()
  @EditorState private var exporting = false
  @EditorState private var note = ""
  @EditorState private var deletion: Deletion?

  private enum Deletion: Identifiable {
    case recordings, all
    case example(UUID)
    var id: String { title }
    var title: String {
      switch self {
      case .recordings: return ui("Delete all recordings?")
      case .all: return ui("Delete all training examples?")
      case .example: return ui("Delete this training example?")
      }
    }
    var message: String {
      switch self {
      case .recordings: return ui("Removes saved and temporary recordings. All text is kept.")
      case .all:
        return
          ui("Removes all training examples and their recordings. Recent translations stay in History.")
      case .example:
        return
          ui("Removes this training example and its recording. Recent translations stay in History.")
      }
    }
  }

  private var busy: Bool { p.working || collection.deleting || exporting }
  private var visible: [Example] {
    catalog.examples.filter {
      filters.includes($0, clip: catalog.clips[$0.id])
        && $0.matchesDataset(query)
    }
  }

  private func statusPicker(_ task: DatasetKind, selection: Binding<ReviewStatus?>) -> some View {
    Picker(task == .speech ? ui("Speech") : ui("Translation"), selection: selection) {
      Text(ui("All")).tag(ReviewStatus?.none)
      ForEach(ReviewFilters.options(for: task, developer: developer), id: \.self) { status in
        Text(status.title).tag(Optional(status))
      }
    }.fixedSize()
  }

  private func statusLabel(_ task: String, _ status: ReviewStatus) -> some View {
    Label {
      Text(task + " · " + status.title)
    } icon: {
      if status.confirmed {
        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
      } else if status == .invalid {
        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
      } else {
        Image(systemName: status == .excluded ? "minus.circle" : "circle")
      }
    }
  }

  var body: some View {
    VStack(spacing: 10) {
      HStack {
        Text(catalog.summary).font(.callout).foregroundStyle(.secondary).monospacedDigit()
        Spacer()
        Menu {
          Toggle(ui("Developer Tools"), isOn: $developer)
          if developer {
            ForEach(DatasetUse.allCases.filter { $0 != .excluded }, id: \.self) { use in
              Menu(ui("Export ") + use.displayName) {
                Button(ui("Speech and audio…")) { export(.speech, use) }
                Button(ui("Translations…")) { export(.translation, use) }
              }.disabled(catalog.examples.isEmpty)
            }
          }
          Divider()
          Button(ui("Delete Recordings…"), role: .destructive) { deletion = .recordings }
          Button(ui("Delete All Training Examples…"), role: .destructive) { deletion = .all }
            .disabled(catalog.examples.isEmpty)
        } label: {
          Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton).fixedSize().disabled(busy).accessibilityLabel(ui("Manage data"))
      }
      if !catalog.examples.isEmpty {
        let totals = catalog.totals
        let seconds = Int((Double(totals.frames) / 16000).rounded())
        HStack(spacing: 16) {
          VStack(alignment: .leading, spacing: 3) {
            Label(ui("Speech"), systemImage: "waveform").fontWeight(.medium)
            Text(
              ui("%@ verified · %@ corrected · %@m %@s", totals.speech, totals.speechCorrections, seconds / 60, seconds % 60)
            )
          }.frame(maxWidth: .infinity, alignment: .leading)
          Divider().frame(height: 32)
          VStack(alignment: .leading, spacing: 3) {
            Label(ui("Translation"), systemImage: "character.bubble").fontWeight(.medium)
            Text(ui("%@ verified · %@ corrected", totals.translations, totals.translationCorrections))
          }.frame(maxWidth: .infinity, alignment: .leading)
        }.font(.callout).monospacedDigit()
          .help(
            ui("Verified totals include corrections across Training and Testing. Export checks can reduce these counts.")
          )
      }
      HStack {
        TextField(ui("Search examples"), text: $query).textFieldStyle(.roundedBorder)
        statusPicker(.speech, selection: $filters.speech)
        statusPicker(.translation, selection: $filters.translation)
      }
      .onChange(of: developer) { _, enabled in
        if !enabled { filters.clearDeveloperSelections() }
      }
      if developer {
        Text(
          ui("Hanasou! automatically separates examples for training and testing. To choose how an example is used, click Edit Usage before your first export.")
        )
        .font(.callout).foregroundStyle(.secondary)
      }
      if !note.isEmpty { Text(note).font(.callout).textSelection(.enabled) }
      if visible.isEmpty {
        ContentUnavailableView(
          catalog.examples.isEmpty ? ui("No training examples yet") : ui("No matches"), systemImage: "waveform",
          description: Text(
            !catalog.examples.isEmpty ? ui("Try another search or filter.")
              : collection.enabled
                ? ui("In Recent, click Review, confirm the transcript or translation, then click Save.")
                : ui("Turn on Collect training examples in General to review new translations."))
        )
        .frame(maxHeight: .infinity)
      } else {
        List(visible) { row in
          VStack(alignment: .leading, spacing: 6) {
            HStack {
              Image(systemName: row.isTyped ? "keyboard" : "mic").help(
                row.isTyped ? ui("Typed") : ui("Voice"))
              if developer {
                Text(row.allocation?.displayName ?? row.frozenSplit?.displayName ?? ui("Automatic"))
              }
              Text(row.date, style: .date)
              Spacer()
              if catalog.clips[row.id] != nil || collection.recordings.contains(row.id) {
                ClipButton(collection: collection, id: row.id).disabled(busy)
              }
              if developer {
                Button(ui("Edit Usage…")) {
                  selected = ExampleSheet(example: row, mode: .usage)
                }.disabled(busy).buttonStyle(.borderless)
              }
              Button(ui("Review…")) { p.reviewExample?(row) }.disabled(busy).buttonStyle(.borderless)
            }.font(.callout).foregroundStyle(.secondary)
            Text(verbatim: row.transcript).lineLimit(3)
            if let output = row.translation {
              Text(verbatim: output.text).lineLimit(3)
            }
            HStack {
              if let speech = row.speechStatus(catalog.clips[row.id]) {
                statusLabel(ui("Speech"), speech)
              }
              if let translation = row.translationStatus {
                statusLabel(ui("Translation"), translation)
              }
              Spacer()
              Button(ui("Details…")) {
                selected = ExampleSheet(example: row, mode: .details)
              }.disabled(busy)
                .buttonStyle(.borderless)
            }.font(.caption).foregroundStyle(.secondary)
          }.padding(.vertical, 7).contextMenu {
            Button(ui("Delete…"), role: .destructive) { deletion = .example(row.id) }.disabled(busy)
          }
        }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 9))
      }
    }
    .padding(.horizontal, 20).padding(.vertical, 14)
    .task(id: active ? collection.revision : nil) {
      let revision = collection.revision
      guard active, revision != loadedRevision else { return }
      do {
        let snapshot = try await collection.catalog()
        guard !Task.isCancelled else { return }
        catalog = snapshot
        loadedRevision = revision
      } catch { note = ui("Couldn’t read the collection.") }
    }
    .sheet(item: $selected) { sheet in
      ExampleDetails(sheet, collection: collection)
    }
    .alert(item: $deletion) { action in
      Alert(
        title: Text(action.title), message: Text(action.message),
        primaryButton: .destructive(Text(ui("Delete"))) {
          Task {
            switch action {
            case .recordings: await collection.clear(audioOnly: true)
            case .all: await collection.clear(audioOnly: false)
            case .example(let id): await collection.remove(id)
            }
          }
        }, secondaryButton: .cancel())
    }
  }

  private func export(_ kind: DatasetKind, _ use: DatasetUse) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.prompt = ui("Export")
    panel.message =
      ui("Export verified %@ recordings and transcripts to a private folder outside the project. Search filters do not apply.", use.displayName.lowercased())
    let providers = NSPopUpButton()
    providers.addItems(withTitles: TranslationScope.allCases.map { ui($0.rawValue) })
    providers.selectItem(at: 0)
    let corrected = NSButton(checkboxWithTitle: ui("Human-corrected only"), target: nil, action: nil)
    if kind == .translation {
      let controls = NSStackView(views: [providers, corrected])
      controls.spacing = 16
      controls.frame.size = controls.fittingSize
      panel.accessoryView = controls
      panel.isAccessoryViewDisclosed = true
      panel.message =
        ui("Export verified %@ translations and metadata to a private folder. A separate file automatically includes eligible original or previously selected inputs for cleanup review. Include only outputs you have permission to use. Search filters do not apply.", use.displayName.lowercased())
    }
    guard panel.runModal() == .OK, let parent = panel.url else { return }
    let filter = TranslationFilter(
      scope: TranslationScope.allCases[providers.indexOfSelectedItem],
      correctedOnly: corrected.state == .on)
    exporting = true
    note = ""
    Task {
      defer { exporting = false }
      do {
        let summary = try await collection.export(kind, use: use, to: parent, filter: filter)
        note = (summary.written > 0 ? ui("Exported · ") : ui("Nothing exported · ")) + summary.message
      } catch Failure.message(let reason) { note = reason } catch {
        note = ui("Export failed. Check the destination and available space.")
      }
    }
  }
}
