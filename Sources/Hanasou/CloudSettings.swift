import SwiftUI

private typealias FieldState<Value> = SwiftUI.State<Value>

struct CloudSettings: View {
  @ObservedObject var p: Preferences
  private var store: CloudKeychain { p.providerStore }
  @FieldState private var credentials = CloudCredentials()
  @FieldState private var model = CloudModel.recommended
  @FieldState private var saved = false
  @FieldState private var reveal = false
  @FieldState private var removing = false
  @FieldState private var busy = false
  @FieldState private var error = ""
  @FieldState private var testTask: Task<Void, Never>?

  private var pair: CloudCredentials {
    CloudCredentials(
      account: credentials.account.trimmingCharacters(in: .whitespacesAndNewlines),
      token: credentials.token.trimmingCharacters(in: .whitespacesAndNewlines))
  }
  private func resetTest() {
    error = ""
  }
  @FieldState private var originalPair: CloudCredentials?
  @FieldState private var pending = ProviderHealth()
  private var sameCredentials: Bool { originalPair == pair }
  private var source: CatalogSource { .cloud(pair) }
  private var selectedID: String { model.rawValue }
  private var health: ProviderHealth { sameCredentials ? p.health : pending }
  private func test() {
    let candidate = source
    let id = selectedID
    let book = health
    resetTest()
    busy = true
    testTask = Task { @MainActor in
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
  private func save() {
    do {
      try store.save(pair)
      var options = p.o
      options.cloudModel = model
      options.cloudConfigured = true
      options.provider = .cloudflare
      if !sameCredentials {
        options.revokeBackups(options.providerID)
        p.health.replace(options.providerID, with: pending)
      }
      p.o = options
      p.sheet = nil
    } catch { self.error = error.localizedDescription }
  }
  private func remove() {
    do {
      var options = p.o
      try options.forgetCloudflare(in: store)
      p.o = options
      p.sheet = nil
    } catch { self.error = error.localizedDescription }
  }
  var body: some View {
    ProviderSheet(
      title: Sheet.cloud.rawValue,
      guide: "https://developers.cloudflare.com/workers-ai/get-started/rest-api/", height: 384
    ) {
      sections
    }
  }

  @ViewBuilder private var sections: some View {
    Section {
      TextField(
        ui("Account ID (required)"), text: $credentials.account,
        prompt: Text(ui("32 hexadecimal characters")))
      HStack {
        if reveal {
          TextField(ui("API token (required)"), text: $credentials.token)
        } else {
          SecureField(ui("API token (required)"), text: $credentials.token)
        }
        Button {
          reveal.toggle()
        } label: {
          Image(systemName: reveal ? "eye.slash" : "eye")
        }
        .buttonStyle(.plain).accessibilityLabel(reveal ? ui("Hide token") : ui("Show token"))
      }
      let id = Binding(
        get: { model.rawValue },
        set: { model = CloudModel(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines)) })
      TextField(ui("Model ID"), text: id)
      HStack {
        CloudAccess.classify(model.rawValue).badge
        Spacer()
        Link(ui("Pricing ↗"), destination: CloudAccess.pricing)
      }
      HStack {
        ModelButton(source: source, health: health, selection: id).disabled(!pair.valid)
        Spacer()
        Menu(ui("Suggested Models")) {
          ForEach(CloudModel.allCases, id: \.self) { item in
            let suffix = item == .recommended ? ui(" (Recommended)") : ""
            Button(item.title + suffix + " · " + ui(CloudAccess.classify(item.rawValue).rawValue)) {
              model = item
            }
          }
        }.fixedSize()
      }
    }.disabled(busy)
    Section {
      HStack {
        Button(ui("Test Connection")) { test() }.disabled(busy || !pair.valid || !model.valid)
          .help(ProviderHelp.test)
        if busy { ProgressView().controlSize(.small) }
        if !busy && pair.valid && model.valid {
          health.state(source.key(selectedID)).badge
        }
      }
      if !error.isEmpty {
        Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        if saved {
          Button(ui("Forget Account ID & Token…"), role: .destructive) { removing = true }.disabled(busy)
            .help(ui("Remove the account ID and token saved in Hanasou!"))
            .alert(ui("Forget your Cloudflare account ID and token?"), isPresented: $removing) {
              Button(ui("Forget Both"), role: .destructive) { remove() }
              Button(ui("Cancel"), role: .cancel) {}
            } message: {
              Text(
                ui("You’ll need to enter both again to use Cloudflare in Hanasou!")
              )
            }
        }
        Spacer()
        Button(ui("Cancel")) {
          testTask?.cancel()
          p.sheet = nil
        }.keyboardShortcut(.cancelAction)
        Button(ui("Save & Use")) { save() }.buttonStyle(.borderedProminent).disabled(
          !pair.valid || !model.valid || busy)
      }
    }
    .onAppear {
      model = p.o.cloudModel
      do {
        if let existing = try store.load() {
          originalPair = existing
          credentials = existing
          saved = true
        } else if p.o.savedCloudModel == nil {
          // An existing account with no explicit model keeps its legacy Qwen selection.
          model = .recommended
        }
      } catch { self.error = error.localizedDescription }
    }
    .onChange(of: credentials) { _, _ in pending = ProviderHealth(); resetTest() }
    .onChange(of: model) { _, _ in resetTest() }
    .onChange(of: health.date(source.key(selectedID))) { _, _ in
      if health.state(source.key(selectedID)) == .connected { error = "" }
    }
    .onDisappear {
      testTask?.cancel()
      originalPair = nil
      credentials = CloudCredentials()
      reveal = false
    }
  }
}
