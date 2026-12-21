import SwiftUI

typealias EditorState<Value> = SwiftUI.State<Value>

struct ProviderEditor: View {
  @ObservedObject var p: Preferences
  @EditorState var draft: ProviderProfile
  private var store: CloudKeychain { p.providerStore }
  @EditorState private var template = ProviderTemplate.custom
  @EditorState private var secret = ""
  @EditorState private var show = false
  @EditorState private var loaded = false
  @EditorState private var busy = false
  @EditorState private var task: Task<Void, Never>?
  @EditorState private var error = ""
  @EditorState private var removing = false
  @EditorState private var deleting = false
  @EditorState private var keyCleared = false
  @EditorState private var hadKey = false

  var custom: Bool { draft.kind == .custom }
  var existing: Bool { p.o.profiles?.contains(where: { $0.id == draft.id }) == true }
  var key: String { secret.trimmingCharacters(in: .whitespacesAndNewlines) }
  var problem: String? { draft.clean.issue(key, among: p.o.profiles ?? []) }
  var link: String? {
    draft.kind.keyPage
      ?? ProviderTemplate.allCases.first(where: { $0.base == draft.clean.endpoint })?.keyPage
  }
  func clearKey() {
    if !secret.isEmpty { keyCleared = true }
    secret = ""
    show = false
  }
  func reset() {
    error = ""
  }
  @EditorState private var originalKey: String?
  @EditorState private var pending = ProviderHealth()
  private var sameCredentials: Bool {
    originalKey == key && p.o.profiles?.first(where: { $0.id == draft.id })?.endpoint == draft.clean.endpoint
  }
  private var source: CatalogSource { .profile(draft.clean, key) }
  private var selectedID: String { draft.clean.model }
  private var health: ProviderHealth { sameCredentials ? p.health : pending }
  private func test() {
    let candidate = source
    let id = selectedID
    let book = health
    reset()
    busy = true
    task = Task { @MainActor in
      defer { busy = false }
      do {
        try await candidate.test(id)
        book.record(.connected, for: candidate.key(id))
      } catch {
        guard !Task.isCancelled else { return }
        book.record(.failure(error), for: candidate.key(id))
        self.error = error.localizedDescription
      }
    }
  }
  func save() {
    do {
      var options = p.o
      try options.store(draft, key: key, in: store)
      if !sameCredentials {
        options.revokeBackups(options.providerID)
        p.health.replace(options.providerID, with: pending)
      }
      p.o = options
      p.sheet = nil
    } catch { self.error = error.localizedDescription }
  }
  func remove(_ delete: Bool) {
    do {
      var options = p.o
      try options.remove(draft, delete: delete, in: store)
      p.health.replace(draft.id)
      p.o = options
      p.sheet = nil
    } catch { self.error = error.localizedDescription }
  }

  @ViewBuilder var fields: some View {
    if custom {
      Picker(
        ui("Template"),
        selection: Binding(
          get: { template },
          set: { next in
            clearKey()
            template = next
            draft.apply(next)
          })
      ) {
        ForEach(ProviderTemplate.allCases, id: \.self) { Text(ui($0.rawValue)).tag($0) }
      }
      TextField(ui("Name"), text: $draft.name)
      TextField(
        ui("Base URL"),
        text: Binding(
          get: { draft.base },
          set: { value in
            if draft.base != value {
              clearKey()
              template = .custom
            }
            draft.base = value
          }), prompt: Text("https://example.com/v1"))
      if draft.clean.isLocal {
        Text(
          ui("127.0.0.1 and localhost point to this Mac. The port after the colon must match the running server. Start the server and load a chat model.")
        ).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        ServerIndicator(profile: draft.clean)
      }
      if keyCleared && key.isEmpty {
        Text(ui("Endpoint changed. Re-enter the key if required.")).foregroundStyle(.orange)
      }
    }
    HStack {
      let title =
        draft.clean.needsKey
        ? ui("API key (required)")
        : draft.clean.isLocal ? ui("API key (optional)") : ui("API key (if required)")
      if show { TextField(title, text: $secret) } else { SecureField(title, text: $secret) }
      Button {
        show.toggle()
      } label: {
        Image(systemName: show ? "eye.slash" : "eye")
      }
      .buttonStyle(.plain).accessibilityLabel(show ? ui("Hide key") : ui("Show key"))
      if let link, let url = URL(string: link) { Link(ui("Get API Key ↗"), destination: url) }
    }
    if draft.kind == .gemini {
      Picker("Model", selection: $draft.model) {
        Text(GeminiModels.title(GeminiModels.recommended) + ui(" (Recommended)"))
          .tag(GeminiModels.recommended)
        Text(GeminiModels.title(GeminiModels.alternative)).tag(GeminiModels.alternative)
        if draft.model != GeminiModels.recommended && draft.model != GeminiModels.alternative {
          Divider()
          Text(verbatim: draft.model).lineLimit(1).truncationMode(.middle).tag(draft.model)
        }
      }
      ModelButton(source: source, health: health, selection: $draft.model).disabled(key.isEmpty)
    } else {
      TextField(
        ui("Model ID"), text: $draft.model, prompt: Text(draft.kind.suggestion ?? ui("Enter the model ID")))
      HStack {
        ModelButton(source: source, health: health, selection: $draft.model)
          .disabled(
            draft.clean.url == nil
              || (key.isEmpty && draft.clean.needsKey && draft.kind != .openRouter))
        Spacer()
        if let suggestion = draft.kind.suggestion {
          Button(ui("Use ") + suggestion) { draft.model = suggestion }.disabled(draft.model == suggestion)
        }
      }
    }
  }

  var body: some View {
    ProviderSheet(title: p.editingProvider?.editorTitle ?? draft.editorTitle,
                  guide: draft.clean.setup, height: custom ? 510 : 342) {
      sections
    }
  }

  @ViewBuilder private var sections: some View {
    Section {
      if custom, let host = draft.clean.url?.host {
        Text((draft.clean.isLocal ? ui("Local · ") : "Cloud · ") + host)
          .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
      }
      fields
    }.disabled(busy)
    Section {
      HStack {
        Button(ui("Test Connection")) { test() }.disabled(busy || problem != nil)
          .help(ProviderHelp.test)
        if busy { ProgressView().controlSize(.small) }
        if let problem {
          Text(problem).font(.callout).foregroundStyle(
            .secondary
          ).fixedSize(horizontal: false, vertical: true)
        } else if !busy {
          health.state(source.key(selectedID)).badge
        }
      }
      if !error.isEmpty {
        Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
      }
      if existing && (hadKey || custom) {
        HStack {
          if hadKey {
            let saved = p.o.profiles?.first { $0.id == draft.id } ?? draft
            Button(ui("Forget API Key…"), role: .destructive) { removing = true }
              .help(ui("Remove the API key saved in Hanasou!"))
              .alert(ui("Forget your ") + saved.name + ui(" API key?"), isPresented: $removing) {
                Button(ui("Forget Key"), role: .destructive) { remove(false) }
                Button(ui("Cancel"), role: .cancel) {}
              } message: {
                Text(saved.needsKey
                  ? ui("You’ll need to enter it again to use ") + saved.name + ui(" in Hanasou!")
                  : ui("Confirm your settings to use ") + saved.name + ui(" again in Hanasou!"))
              }
          }
          if custom {
            Button(ui("Delete Provider…"), role: .destructive) { deleting = true }
              .alert(ui("Delete this provider and its saved key?"), isPresented: $deleting) {
                Button(ui("Delete"), role: .destructive) { remove(true) }
                Button(ui("Cancel"), role: .cancel) {}
              } message: {
                Text(
                  ui("If active, Hanasou! will switch to Ollama. This does not revoke the key at the provider.")
                )
              }
          }
        }.disabled(busy)
      }
      HStack {
        Spacer()
        Button(ui("Cancel")) {
          task?.cancel()
          p.sheet = nil
        }.keyboardShortcut(.cancelAction)
        Button(ui("Save & Use")) { save() }.buttonStyle(.borderedProminent).disabled(
          problem != nil || busy)
      }
    }
    .onAppear {
      guard !loaded else { return }
      loaded = true
      if custom {
        template = ProviderTemplate.allCases.first(where: { $0.base == draft.base }) ?? .custom
      }
      if draft.configured {
        do {
          secret = try draft.keychain(in: store).key(for: draft.endpoint) ?? ""
          originalKey = secret
          hadKey = !secret.isEmpty
        } catch {
          self.error = error.localizedDescription
          hadKey = true
        }
      }
    }
    .onChange(of: draft) { _, _ in reset() }
    .onChange(of: secret) { _, _ in pending = ProviderHealth(); reset() }
    .onChange(of: health.date(source.key(selectedID))) { _, _ in
      if health.state(source.key(selectedID)) == .connected { error = "" }
    }
    .onDisappear {
      task?.cancel()
      originalKey = nil
      secret = ""
      show = false
    }
  }
}
