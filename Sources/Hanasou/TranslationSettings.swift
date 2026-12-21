import AppKit
import SwiftUI

let ocean = Color(red: 0.035, green: 0.45, blue: 0.44)
struct TranslationSettings: View {
  @ObservedObject var p: Preferences
  @ObservedObject var lib: OllamaLibrary
  var body: some View {
    switch p.translationPage {
    case .output: output
    case .provider: provider
    }
  }
  @EditorState private var verifiedFallback: LocalModel?
  @EditorState private var deleting: PromptPreset?
  @EditorState private var restoring: PromptPreset?

  @ViewBuilder private var output: some View {
    let library = p.o.presets
    let current = library.current
    Section(ui("Translation Presets")) {
      ForEach(library.all) { preset in
        let active = preset.id == library.selected
        Button {
          p.o.presets.select(preset.id)
        } label: {
          HStack(spacing: 9) {
            Image(systemName: active ? "checkmark.circle.fill" : "circle")
              .foregroundStyle(active ? SettingsView.accent : Color.secondary)
            Text(verbatim: preset.displayName).lineLimit(1).truncationMode(.tail)
              .fontWeight(active ? .medium : .regular)
            if preset.isModifiedDefault {
              Text(ui("Modified")).font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(.secondary.opacity(0.1), in: Capsule()).fixedSize()
            }
            Spacer(minLength: 8)
            Text(preset.route).foregroundStyle(.secondary).fixedSize()
          }.padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain)
          .help(preset.displayName + " · " + preset.route)
          .accessibilityAddTraits(active ? .isSelected : [])
          .simultaneousGesture(
            TapGesture(count: 2).onEnded {
              p.o.presets.select(preset.id)
              p.openPromptEditor?(.edit)
            })
      }
      HStack(spacing: 8) {
        Button {
          p.openPromptEditor?(.new)
        } label: {
          Image(systemName: "plus")
        }
        .accessibilityLabel(ui("New preset")).help(ui("New preset"))
        Button {
          deleting = current
        } label: {
          Image(systemName: "minus")
        }
        .disabled(!library.isCustom || p.promptEditorOpen)
        .accessibilityLabel(ui("Delete preset")).help(ui("Delete personal preset"))
        Button(ui("Duplicate")) { p.openPromptEditor?(.duplicate) }
        Spacer()
        Button(ui("Restore Default")) { restoring = current }
          .disabled(!current.isModifiedDefault || p.promptEditorOpen)
          .help(p.promptEditorOpen
            ? ui("Close the preset editor before restoring.")
            : ui("Restore the original name, languages and prompt of a modified default."))
        Button("Edit…") { p.openPromptEditor?(.edit) }
      }
    }
    .alert(
      ui("Delete preset?"),
      isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
      presenting: deleting
    ) { preset in
      Button(ui("Cancel"), role: .cancel) {}
      Button(ui("Delete"), role: .destructive) {
        if p.o.presets.selected == preset.id { p.o.presets.removeCurrent() }
      }
    } message: { preset in
      Text(ui("Delete “%@” and select “%@”?", preset.displayName, library.all[0].displayName))
    }
    .alert(
      ui("Restore default preset?"),
      isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
      presenting: restoring
    ) { preset in
      Button(ui("Cancel"), role: .cancel) {}
      Button(ui("Restore Default"), role: .destructive) {
        if p.o.presets.selected == preset.id { p.o.presets.restoreCurrent() }
      }
    } message: { preset in
      Text(
        ui("Replace the name, languages and prompt for “%@” with their original values?", preset.displayName))
    }
  }
  private var modelTitle: some View {
    Text(verbatim: p.o.translationModelTitle).lineLimit(1).truncationMode(.middle)
      .help(p.o.translationModelTitle)
  }
  @ViewBuilder private var provider: some View {
    Section(ui("Primary translation")) {
      Picker(ui("Provider"), selection: Binding(get: { p.o.providerID }, set: { p.chooseProvider($0) }))
      {
        ForEach(TranslationProvider.builtIns, id: \.self) { Text(ui($0.rawValue)).tag($0.rawValue) }
        let custom = (p.o.profiles ?? []).filter { $0.kind == .custom }
        if !custom.isEmpty {
          Divider()
          ForEach(custom) { profile in Text(profile.name).tag(profile.id) }
        }
        Divider()
        Text(ui("＋ Add Provider…")).tag("add")
      }.disabled(p.working || lib.busy)
      if p.o.provider == .ollama {
        ollamaControls
      } else {
        HStack {
          Text("Model")
          Spacer()
          modelTitle.foregroundStyle(.secondary)
          Button(ui("Configure…")) {
            p.configureProvider()
          }.disabled(p.working)
        }
        if let profile = p.o.selectedProfile, profile.isLocal {
          Label(ui("Local · ") + profile.endpoint, systemImage: "desktopcomputer").font(.callout)
          if let missing = p.o.missingCredentials {
            missing.badge
          } else {
            ServerIndicator(profile: profile)
          }
        } else {
          HStack {
            Label("Cloud", systemImage: "cloud").font(.callout).foregroundStyle(.secondary)
            Spacer()
            if let missing = p.o.missingCredentials {
              missing.badge
            } else {
              HealthBadge(health: p.health, key: p.o.modelKey)
            }
          }
        }
      }
    }
    .task(id: p.o.providerID + "/" + p.o.model) {
      while !Task.isCancelled {
        if NSApp.isActive && !lib.starting && !lib.scanning {
          await lib.refresh()
          if p.o.provider != .ollama,
            let selected = lib.items.first(where: { $0.name == p.o.model })
          {
            let valid = (try? await LocalAPI.probe.check(selected.name)) != nil
            guard !Task.isCancelled else { return }
            verifiedFallback = valid ? selected : nil
          } else {
            verifiedFallback = nil
          }
        }
        do { try await Task.sleep(nanoseconds: 4_000_000_000) } catch { break }
      }
    }
    if p.o.provider == .openRouter {
      OpenRouterQuota(p: p).id(p.o.providerID)
    }
    if p.o.provider != .ollama {
      if p.o.isCloud { FallbackSettings(p: p) }
      Section(ui("Local fallback")) {
        if let verifiedFallback, verifiedFallback.name == p.o.model,
          lib.connection == .connected, lib.items.contains(verifiedFallback)
        {
          Toggle(ui("Fallback to Ollama"), isOn: $p.o.fallbackEnabled).disabled(p.working)
          if p.o.fallbackEnabled {
            ollamaControls
          }
        } else {
          HStack {
            Text(p.o.fallbackEnabled
              ? ui("Fallback paused until your local model is available.")
              : ui("Use local translation if cloud translation fails."))
              .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(ui("Set Up Ollama…")) { p.sheet = .ollama }.disabled(p.working)
          }
          if p.o.fallbackEnabled {
            Button(ui("Turn Off Fallback")) { p.o.fallbackEnabled = false }.disabled(p.working)
          }
        }
      }
      if p.o.cloudFallbackEnabled || p.o.fallbackEnabled {
        Section {
          Picker(ui("Fallback timeout"), selection: $p.o.fallbackSeconds) {
            ForEach(Options.timeoutChoices, id: \.self) { t in Text(ui("%@ seconds", t)).tag(t) }
          }.disabled(p.working)
        }
      }
    }
  }
  @ViewBuilder private var ollamaControls: some View {
    Picker(p.o.provider == .ollama ? ui("Ollama model") : ui("Fallback model"), selection: $p.o.model) {
      if !lib.has(p.o.model) { Text(LocalModel.title(p.o.model)).tag(p.o.model) }
      ForEach(lib.items) { model in Text(model.title).tag(model.name) }
    }.disabled(p.working || lib.items.isEmpty || lib.removing != nil)
    HStack {
      Circle().fill(lib.has(p.o.model) ? Color.green : .orange).frame(width: 8, height: 8)
      Text(
        lib.connection == .connected && !lib.has(p.o.model)
          ? ui("Select or download a model") : ui("Local · ") + lib.status
      ).foregroundStyle(.secondary)
      Spacer()
      Button(ui("Manage Models…")) { p.sheet = .ollama }
    }
  }
}
struct OllamaManager: View {
  @ObservedObject var p: Preferences
  @ObservedObject var lib: OllamaLibrary
  var body: some View {
    ServerSection(lib: lib)
    if lib.connection == .connected || lib.busy { ModelSections(p: p, lib: lib) }
  }
}
struct ServerSection: View {
  @ObservedObject var lib: OllamaLibrary
  var body: some View {
    Section(ui("Ollama on this Mac")) {
      Link(ui("Ollama setup guide ↗"), destination: URL(string: "https://docs.ollama.com/macos")!)
      HStack {
        if lib.starting || lib.connection == .checking {
          ProgressView().controlSize(.small)
        } else {
          Circle().fill(
            lib.connection == .connected
              ? (lib.items.isEmpty ? Color.orange : Color.green) : Color.orange
          ).frame(width: 9, height: 9)
        }
        Text(lib.status).fontWeight(.medium)
        Spacer()
        Button {
          Task { await lib.refresh() }
        } label: {
          Label(ui("Refresh"), systemImage: "arrow.clockwise")
        }.disabled(lib.starting || lib.scanning)
      }
      if lib.connection == .missing {
        VStack(alignment: .leading, spacing: 8) {
          Text(
            ui("Open the Mac download, drag Ollama into Applications, then open it. Return here to continue.")
          ).fixedSize(horizontal: false, vertical: true)
          Link(
            ui("Download Ollama for Mac ↗"),
            destination: URL(string: "https://ollama.com/download/mac")!)
        }
      }
      if lib.connection == .stopped || lib.connection == .unavailable {
        HStack {
          Text(ui("Open Ollama to start local translation.")).foregroundStyle(.secondary)
          Spacer()
          Button(lib.connection == .stopped ? ui("Launch Ollama") : ui("Open Ollama")) {
            Task { await lib.launch() }
          }.buttonStyle(.borderedProminent).tint(ocean).disabled(lib.starting)
        }
      }
      Toggle(ui("Start Ollama when Hanasou! opens"), isOn: $lib.autoStart)
      if lib.connection != .connected && !lib.problem.isEmpty {
        Text(lib.problem).foregroundStyle(.red)
      }
    }
  }
}
struct ModelSections: View {
  @EditorState private var query = ""
  @ObservedObject var p: Preferences
  @ObservedObject var lib: OllamaLibrary
  var selecting: Bool { p.working || lib.removing != nil }
  var body: some View {
    Section(ui("Local models")) {
      if !lib.has(p.o.model) && lib.connection == .connected {
        Text(
          lib.items.isEmpty
            ? ui("Download the recommended model below or add a local chat model.")
            : ui("Choose a model for translation. Your previous selection isn’t available.")
        ).foregroundStyle(.secondary)
      }
      if !lib.items.isEmpty {
        TextField(ui("Search installed models"), text: $query).textFieldStyle(.roundedBorder)
      }
      ForEach(
        lib.items.filter {
          query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
            || $0.title.localizedCaseInsensitiveContains(query)
        }
      ) { model in
        HStack {
          VStack(alignment: .leading, spacing: 3) {
            Text(model.title).fontWeight(.semibold).textSelection(.enabled)
            Text((model.name == model.title ? "" : model.name + "  ·  ") + model.sizeLabel).font(
              .caption
            ).foregroundStyle(.secondary)
          }
          Spacer()
          if model.name == p.o.model {
            Label(ui("Active"), systemImage: "checkmark.circle.fill").foregroundStyle(.tint)
          } else {
            Button(ui("Use")) {
              p.o.model = model.name
              lib.notice = ""
              lib.problem = ""
            }.disabled(selecting)
            Button {
              lib.pendingDelete = model
            } label: {
              Image(systemName: "trash")
            }.disabled(lib.busy || selecting).help(ui("Delete from Ollama")).accessibilityLabel(
              ui("Delete ") + model.name)
          }
        }.padding(.vertical, 3)
      }
      if lib.items.count == 1 && lib.has(p.o.model) {
        Text(ui("Select another model before removing the active one.")).foregroundStyle(.secondary)
          .font(.callout)
      }
      if let name = lib.downloading {
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text(LocalModel.title(name)).fontWeight(.medium)
            Spacer()
            Button(ui("Cancel")) { lib.cancel() }
          }
          if let fraction = lib.progress.fraction {
            ProgressView(value: fraction)
            Text(
              lib.progress.status.capitalized + "  ·  "
                + ByteCountFormatter.string(fromByteCount: lib.progress.done, countStyle: .decimal)
                + " / "
                + ByteCountFormatter.string(fromByteCount: lib.progress.total, countStyle: .decimal)
                + "  ·  " + String(Int(fraction * 100)) + "%"
            ).font(.callout).monospacedDigit()
          } else {
            HStack {
              ProgressView().controlSize(.small)
              Text(lib.progress.status.capitalized)
            }
          }
        }
      }
      if !lib.problem.isEmpty {
        Text(lib.problem).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
      }
      if !lib.notice.isEmpty { Text(lib.notice).foregroundStyle(.secondary) }
    }.alert(
      ui("Delete from Ollama?"),
      isPresented: Binding(
        get: { lib.pendingDelete != nil }, set: { if !$0 { lib.pendingDelete = nil } }),
      presenting: lib.pendingDelete
    ) { model in
      Button(ui("Delete model"), role: .destructive) {
        Task { await lib.delete(model, active: p.o.model) }
      }
      Button(ui("Cancel"), role: .cancel) {}
    } message: { model in
      Text(
        ui("This removes ") + model.name
          + ui(" from this Mac for every app that uses Ollama. To restore it, download it again."))
    }
    Section(ui("Add a model")) {
      ForEach([defaultModel, LocalModel.light], id: \.self) { name in
        if !lib.has(name) && lib.downloading != name {
          HStack {
            VStack(alignment: .leading, spacing: 3) {
              Text(LocalModel.title(name)).fontWeight(.medium)
              Text(
                name == defaultModel
                  ? ui("Recommended for conversation  ·  ≈ 2.5 GB") : ui("Lighter alternative  ·  ≈ 986 MB")
              ).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button(ui("Download…")) { lib.pendingPull = name }.disabled(lib.busy)
          }
        }
      }
      HStack {
        TextField(ui("Custom model, e.g. qwen3:1.7b"), text: $lib.custom).textFieldStyle(.roundedBorder)
          .accessibilityLabel(ui("Custom Ollama model"))
        Button(ui("Add model…")) {
          if let name = LocalModel.canonical(lib.custom) { lib.pendingPull = name }
        }.disabled(lib.busy || LocalModel.canonical(lib.custom).map { lib.has($0) } ?? true)
      }
      if !lib.custom.isEmpty && LocalModel.canonical(lib.custom) == nil {
        Text(ui("Use a local Ollama name or name:tag. URLs and cloud tags are unsupported."))
          .foregroundStyle(.secondary)
      }
      if let name = LocalModel.canonical(lib.custom), lib.has(name) {
        Text(ui("Already installed. Select it above.")).foregroundStyle(.secondary)
      }
      Text(ui("Downloads need internet. Translations use the local server at 127.0.0.1 on port 11434."))
        .font(.callout).foregroundStyle(.secondary)
    }.alert(
      ui("Download to Ollama?"),
      isPresented: Binding(
        get: { lib.pendingPull != nil }, set: { if !$0 { lib.pendingPull = nil } }),
      presenting: lib.pendingPull
    ) { name in
      Button(ui("Download")) { lib.startPull(name) }
      Button(ui("Cancel"), role: .cancel) {}
    } message: { name in
      Text(
        ui("Ollama will download ") + name + ui(" to this Mac. ")
          + (name == defaultModel
            ? ui("Allow about 2.5 GB.")
            : name == LocalModel.light
              ? ui("Allow about 986 MB.") : ui("Custom models can take several gigabytes.")))
    }
  }
}
