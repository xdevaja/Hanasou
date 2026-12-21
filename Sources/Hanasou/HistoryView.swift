import AppKit
import SwiftUI

extension Phrase {
  var historyTitle: String {
    let pair = inputLanguage.map { code($0).uppercased() + " → " + code(language).uppercased() }
    return [presetName, pair ?? ui(language)].compactMap { $0 }.joined(separator: " · ")
  }

  func matchesHistory(_ query: String) -> Bool {
    query.isEmpty || source.localizedStandardContains(query)
      || output.localizedStandardContains(query) || historyTitle.localizedStandardContains(query)
      || (language == "Japanese" && roman.localizedStandardContains(query))
  }
}

struct HistoryDay: Identifiable {
  let id: Date
  let entries: [Phrase]

  var title: String {
    if Calendar.current.isDateInToday(id) { return ui("Today") }
    if Calendar.current.isDateInYesterday(id) { return ui("Yesterday") }
    return id.formatted(.dateTime.day().month(.wide).year().locale(InterfaceStrings.shared.locale))
  }

  static func groups(_ history: [Phrase], search: String) -> [HistoryDay] {
    let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
    let days = Dictionary(grouping: history.filter { $0.matchesHistory(term) }) {
      Calendar.current.startOfDay(for: $0.date)
    }
    return days.map { HistoryDay(id: $0.key, entries: $0.value) }.sorted { $0.id > $1.id }
  }
}

struct HistoryView: View {
  @ObservedObject var p: Preferences
  @ObservedObject private var collection: LocalCollection
  @EditorState private var training = false
  @EditorState private var visitedExamples = false
  init(p: Preferences) {
    self.p = p
    collection = p.collection
  }
  private var showTraining: Bool { collection.developerMode }
  @EditorState private var search = ""
  @EditorState private var confirming = false

  var body: some View {
    VStack(spacing: 0) {
      if showTraining {
        Picker(ui("History"), selection: $training) {
          Text(ui("Recent")).tag(false)
          Text(ui("Training Examples")).tag(true)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 310).padding(.top, 16)
      }
      if !collection.note.isEmpty {
        Text(collection.note).font(.callout).foregroundStyle(.secondary)
      }
      // Keep each native list and its scroll position alive for this History session.
      ZStack {
        recent.historyTab(active: !training)
        if showTraining && (training || visitedExamples) {
          DatasetView(p: p, collection: collection, active: training)
            .historyTab(active: training)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onChange(of: training) { _, selected in
      if selected { visitedExamples = true }
    }
    .onChange(of: showTraining) { _, visible in
      if !visible {
        training = false
        visitedExamples = false
      }
    }
    .onChange(of: p.history.isEmpty) { _, empty in
      if empty { search = "" }
    }
    .background(Color(nsColor: .windowBackgroundColor))
    .alert(ui("Clear all translations?"), isPresented: $confirming) {
      Button(ui("Cancel"), role: .cancel) {}
      Button(ui("Clear All"), role: .destructive) {
        p.clear()
      }
    } message: {
      Text(
        showTraining
          ? ui("Removes all recent translations and temporary recordings, including hidden results. Training examples are kept.")
          : ui("Removes all recent translations, including hidden results.")
      )
    }
  }
  @ViewBuilder private var recent: some View {
    if p.history.isEmpty {
      VStack(spacing: 8) {
        Image(systemName: "clock.arrow.circlepath")
          .font(.system(size: 36)).foregroundStyle(.tertiary).padding(.bottom, 6)
          .accessibilityHidden(true)
        Text(ui("No Translations Yet")).font(.headline)
        Text(ui("%@ or click あ to type.", p.o.voiceHint)).foregroundStyle(.secondary)
      }.multilineTextAlignment(.center).frame(maxHeight: .infinity)
    } else {
      results
    }
  }

  private var results: some View {
    let days = HistoryDay.groups(p.history, search: search)
    return VStack(spacing: 10) {
      HStack {
        HStack(spacing: 5) {
          Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
          TextField(ui("Search history"), text: $search).textFieldStyle(.plain)
          if !search.isEmpty {
            Button {
              search = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(ui("Clear search"))
          }
        }.padding(.horizontal, 8).padding(.vertical, 5)
          .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
        Button(ui("Clear All…")) { confirming = true }
      }
      if days.isEmpty {
        ContentUnavailableView(ui("No matches"), systemImage: "magnifyingglass")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        List {
          ForEach(days) { day in
            Section(day.title) {
              ForEach(day.entries) { phrase in
                HistoryRow(p: p, phrase: phrase, hasClip: showTraining && collection.recordings.contains(phrase.id))
              }
            }
          }
        }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 9))
      }
    }.padding(.horizontal, 20).padding(.vertical, 14)
  }
}

private struct HistoryRow: View {
  @ObservedObject var p: Preferences
  let phrase: Phrase
  let hasClip: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Image(systemName: phrase.typed == true ? "keyboard" : "mic")
          .help(phrase.typed == true ? ui("Typed") : phrase.speechEngine?.rawValue ?? ui("Voice"))
          .accessibilityLabel(phrase.typed == true ? ui("Typed") : ui("Voice"))
        Text(verbatim: phrase.historyTitle).lineLimit(1)
          .help(phrase.servedBy.map { ui("Translated by %@", ui($0.rawValue)) } ?? phrase.historyTitle)
        Spacer()
        Text(phrase.date, style: .time)
        if hasClip { ClipButton(collection: p.collection, id: phrase.id).disabled(p.working) }
        Button(ui("Review…")) { p.reviewHistory?(phrase) }
          .disabled(p.working)
        Button {
          ResultDelivery.copy(phrase.output)
        } label: {
          Image(systemName: "doc.on.doc")
        }
        .help(ui("Copy translation")).accessibilityLabel(ui("Copy translation"))
      }.font(.callout).foregroundStyle(.secondary).buttonStyle(.borderless)
      if let label = phrase.fallbackLabel {
        Text(label).font(.caption).foregroundStyle(.secondary)
      }
      Text(verbatim: phrase.output).font(.system(size: 19, weight: .medium)).textSelection(.enabled)
      if p.o.romaji && phrase.language == "Japanese" {
        Text(verbatim: phrase.roman).font(.system(size: 16)).foregroundStyle(SettingsView.accent)
          .textSelection(.enabled)
      }
      Text(verbatim: phrase.source).font(.callout).foregroundStyle(.secondary).textSelection(
        .enabled)
    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
      .contentShape(Rectangle())
      .contextMenu {
        Button(ui("Copy Translation")) { ResultDelivery.copy(phrase.output) }
        Button(ui("Copy Original")) { ResultDelivery.copy(phrase.source) }
        if phrase.language == "Japanese" {
          Button(ui("Copy Romaji")) { ResultDelivery.copy(phrase.roman) }
        }
        Divider()
        Button(ui("Delete"), role: .destructive) { p.deletePhrase(phrase.id) }
      }
  }
}

extension View {
  fileprivate func historyTab(active: Bool) -> some View {
    opacity(active ? 1 : 0)
      .disabled(!active)
      .allowsHitTesting(active)
      .accessibilityHidden(!active)
  }
}
