import SwiftUI

struct HealthBadge: View {
  let health: ProviderHealth
  let key: ModelKey

  private func relative(_ date: Date, to now: Date) -> String {
    if now.timeIntervalSince(date) < 60 { return ui("Just now") }
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .short
    formatter.locale = InterfaceStrings.shared.locale
    return formatter.localizedString(for: date, relativeTo: now)
  }

  var body: some View {
    TimelineView(.periodic(from: .now, by: 15)) { tick in
      HStack(spacing: 6) {
        health.state(key, at: tick.date).badge
        if let date = health.date(key) {
          Text(relative(date, to: tick.date)).font(.caption).foregroundStyle(.secondary)
            .help(date.formatted())
        }
      }
    }
  }
}

struct FallbackSettings: View {
  @ObservedObject var p: Preferences
  @EditorState private var adding: String?
  private var routes: [Options] { p.o.backupProviders }
  private var choices: [Options] {
    p.o.configuredClouds.filter { !p.o.backupIDs.contains($0.providerID) }
  }
  private func move(_ from: Int, _ to: Int) {
    var ids = routes.map(\.providerID)
    guard ids.indices.contains(from), ids.indices.contains(to) else { return }
    ids.insert(ids.remove(at: from), at: to)
    p.o.backupIDs = ids
  }

  var body: some View {
    Section(ui("Cloud fallback")) {
      if !routes.isEmpty {
        Toggle(ui("Enable cloud fallback"), isOn: $p.o.cloudFallbackEnabled)
        ForEach(Array(routes.enumerated()), id: \.element.providerID) { index, route in
          HStack {
            Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
              Text(verbatim: route.providerName).lineLimit(1)
              Text(verbatim: route.translationModelTitle).font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            routeStatus(route)
            Button { move(index, index - 1) } label: { Image(systemName: "chevron.up") }
              .disabled(index == 0).help(ui("Move up"))
            Button { move(index, index + 1) } label: { Image(systemName: "chevron.down") }
              .disabled(index + 1 == routes.count).help(ui("Move down"))
            Button { p.o.backupIDs.removeAll { $0 == route.providerID } } label: {
              Image(systemName: "minus.circle")
            }.help(ui("Remove fallback"))
          }
          .buttonStyle(.borderless)
          .contentShape(Rectangle())
          .draggable(route.providerID)
          .dropDestination(for: String.self) { ids, _ in
            guard !p.working, let from = routes.firstIndex(where: { $0.providerID == ids.first })
            else { return false }
            move(from, index)
            return true
          }
        }
      }
      HStack {
        if choices.isEmpty && routes.isEmpty {
          Text(ui("Configure another cloud provider to add a fallback.")).foregroundStyle(.secondary)
        } else {
          Menu(ui("Add fallback…")) {
            ForEach(choices, id: \.providerID) { option in
              Button(option.translationLabel) { adding = option.providerID }
            }
          }.fixedSize().disabled(choices.isEmpty)
          Spacer()
          Text(ui("Tried in order before Ollama.")).font(.callout).foregroundStyle(.secondary)
        }
      }
    }
    .disabled(p.working)
    .alert(ui("Add cloud fallback?"), isPresented: Binding(
      get: { adding != nil }, set: { if !$0 { adding = nil } }
    ), presenting: choices.first { $0.providerID == adding }) { option in
      Button(ui("Add fallback")) {
        let first = routes.isEmpty
        p.o.backupIDs.append(option.providerID)
        if first { p.o.cloudFallbackEnabled = true }
      }
      Button(ui("Cancel"), role: .cancel) {}
    } message: { option in
      Text(ui("If %@ fails, %@ may also receive your text and prompt. Its rates and privacy terms apply.", p.o.providerName, option.translationLabel))
    }
  }

  private func routeStatus(_ option: Options) -> some View {
    TimelineView(.periodic(from: .now, by: 15)) { tick in
      p.health.state(option.modelKey, at: tick.date).badge
    }
  }
}
