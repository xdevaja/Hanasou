import SwiftUI

struct ModelBrowser: View {
  let source: CatalogSource
  let health: ProviderHealth
  @Binding var modelID: String
  var loadModels: (CatalogSource) async throws -> [ListedModel] = { try await $0.load() }
  @Environment(\.dismiss) private var dismiss
  @EditorState private var query = ""
  @EditorState private var manual = ""
  @EditorState private var manualMode = false
  @EditorState private var freeOnly = false
  @EditorState private var loading = true
  @EditorState private var error = ""
  @EditorState private var refresh = 0
  @EditorState private var models = [ListedModel]()
  @EditorState private var initialized = false
  @EditorState private var testing: String?
  @EditorState private var testTask: Task<Void, Never>?
  @EditorState private var testError = ""
  private func test(_ id: String) {
    guard testing == nil else { return }
    testing = id
    testError = ""
    let key = source.key(id)
    testTask = Task { @MainActor in
      defer { testing = nil }
      do {
        try await source.test(id)
        health.record(.connected, for: key)
      } catch {
        guard !Task.isCancelled else { return }
        health.record(.failure(error), for: key)
        testError = error.localizedDescription
      }
    }
  }
  private func testButton(_ id: String) -> some View {
    HStack {
      if testing == id { ProgressView().controlSize(.small) }
      else {
        TimelineView(.periodic(from: .now, by: 15)) { tick in
          health.state(source.key(id), at: tick.date).badge
        }
      }
      Button(ui("Test Model")) { test(id) }
        .disabled(testing != nil || id.isEmpty || id.contains(where: { $0.isWhitespace }))
        .help(ProviderHelp.test)
    }
  }
  var prices: Bool {
    models.contains { $0.rates["prompt"] != nil && $0.rates["completion"] != nil }
  }
  var cloud: Bool { source.kind == .cloudflare }
  var usesFreeTier: Bool { cloud || source.kind == .gemini || source.kind == .groq }
  var canFilter: Bool { usesFreeTier || (source.kind == .openRouter && prices) }
  var visible: [ListedModel] {
    models.filter { $0.matches(query, onlyFree: freeOnly && canFilter, provider: source.kind) }
  }
  var cleanID: String { manual.trimmingCharacters(in: .whitespacesAndNewlines) }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(ui("Select Model")).font(.title2.bold())
        Spacer()
        Button(ui("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
      }
      Text(ui("Testing sends a sample greeting and may use paid quota.")).font(.callout).foregroundStyle(.secondary)
      if !testError.isEmpty {
        Text(testError).font(.callout).foregroundStyle(.red).lineLimit(2).help(testError)
      }
      if manualMode {
        TextField(ui("Model ID"), text: $manual).textFieldStyle(.roundedBorder).disabled(testing != nil)
        Text(ui("Check availability and pricing with the provider before use.")).foregroundStyle(
          .secondary)
        HStack {
          Button(ui("Back to List")) { manualMode = false }.disabled(testing != nil)
          Spacer()
          testButton(cleanID)
          Button(ui("Use Model")) {
            modelID = cleanID
            dismiss()
          }.buttonStyle(.borderedProminent)
            .disabled(testing != nil || cleanID.isEmpty || cleanID.contains(where: { $0.isWhitespace }))
        }
        Spacer()
      } else {
        HStack {
          TextField(ui("Search by model name or ID"), text: $query).textFieldStyle(.roundedBorder)
          if canFilter {
            Toggle(usesFreeTier ? ui("Free-tier eligible only") : ui("Free models only"), isOn: $freeOnly)
          }
        }
        if !error.isEmpty {
          Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
        if !loading && error.isEmpty && !modelID.isEmpty
          && !models.contains(where: { $0.id == modelID })
        {
          Text(ui("Current ID isn’t listed. Your selection is unchanged.")).foregroundStyle(.orange)
        }
        let results = visible
        List(results) { item in
          HStack {
            Button {
              modelID = item.id
              dismiss()
            } label: {
              HStack {
                VStack(alignment: .leading, spacing: 3) {
                  Text(item.name).fontWeight(.medium).lineLimit(1)
                  if item.id != item.name {
                    Text(item.id).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                  }
                  if item.id == source.kind.suggestion, let note = source.kind.recommendationNote {
                    Label(note, systemImage: "star.fill").font(.caption).foregroundStyle(.tint)
                  }
                  if usesFreeTier { source.kind.access(for: item.id).badge }
                  if item.id.lowercased().contains("preview") {
                    Text(ui("Preview")).font(.caption).foregroundStyle(.secondary)
                  }
                  if prices && (!cloud || !item.free) {
                    Text(item.price).font(.caption).foregroundStyle(
                      !cloud && item.free ? Color.green : Color.secondary)
                  }
                }
                Spacer()
                if item.id == modelID {
                  Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                }
              }.padding(.vertical, 4).contentShape(Rectangle())
            }.buttonStyle(.plain).help(item.id).disabled(testing != nil)
            testButton(item.id).buttonStyle(.borderless)
          }
        }.overlay {
          if loading {
            ProgressView(ui("Loading models…"))
          } else if results.isEmpty {
            Text(
              freeOnly && canFilter
                ? ui("No matches. Turn off the filter to see all models.") : ui("No matching models")
            )
            .foregroundStyle(.secondary)
          }
        }
        if cloud {
          Text(CloudAccess.explanation).font(.callout).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
          Link(
            ui("Check Cloudflare pricing ↗ · Eligibility reviewed Dec 21, 2026"),
            destination: CloudAccess.pricing
          ).font(.caption)
        } else {
          Text(source.pricingNote).font(.callout).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
        }
        HStack {
          Button(ui("Refresh Models")) { refresh += 1 }.disabled(loading)
          Text(results.count == 1 ? "1 model" : ui("%@ models", results.count)).foregroundStyle(
            .secondary)
          Spacer()
          Button(ui("Enter Model ID…")) {
            manual = modelID
            manualMode = true
          }.disabled(testing != nil)
        }
      }
    }.padding(20).frame(width: 590, height: 510)
      .onDisappear { testTask?.cancel() }
      .task(id: refresh) {
        loading = true
        error = ""
        do {
          let items = try await loadModels(source)
          try Task.checkCancellation()
          models = items
          if !initialized {
            freeOnly = items.contains(where: {
              $0.matches("", onlyFree: true, provider: source.kind)
            })
            initialized = true
          }
        } catch {
          if !Task.isCancelled {
            self.error = error.localizedDescription
            models = []
          }
        }
        if !Task.isCancelled { loading = false }
      }
  }
}

struct ModelButton: View {
  let source: CatalogSource
  let health: ProviderHealth
  @Binding var selection: String
  @EditorState private var showing = false
  var body: some View {
    Button(source.kind == .gemini ? ui("Browse Other Models…") : ui("Browse Models…")) { showing = true }
      .sheet(isPresented: $showing) { ModelBrowser(source: source, health: health, modelID: $selection) }
      .help(ui("Fetch model metadata from the provider without sending a translation"))
  }
}

struct OpenRouterQuota: View {
  @ObservedObject var p: Preferences
  @EditorState private var quota = ""
  @EditorState private var checking = false
  @EditorState private var quotaTask: Task<Void, Never>?
  var body: some View {
    Section(ui("OpenRouter quota")) {
      if p.o.provider == .openRouter, let profile = p.o.activeProfile {
        HStack {
          Text(quota.isEmpty ? ui("Free model quota") : quota).foregroundStyle(.secondary)
          Spacer()
          Button(checking ? ui("Checking…") : ui("Check Quota")) {
            checking = true
            quotaTask = Task { @MainActor in
              defer { checking = false }
              do {
                let n = try await Usage.openRouterQuota(profile)
                if !Task.isCancelled { quota = ui("Free requests left today · %@", n) }
              } catch { if !Task.isCancelled { quota = error.localizedDescription } }
            }
          }.disabled(checking)
        }
      }
    }
    .onDisappear { quotaTask?.cancel() }
  }
}
