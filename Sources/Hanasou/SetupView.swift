import SwiftUI

struct SetupView: View {
  @ObservedObject var flow: Setup
  @ObservedObject var p: Preferences
  @ObservedObject var lab: SpeechLab
  @ObservedObject var lib: OllamaLibrary
  @EditorState private var verifiedModel: LocalModel?
  private var localReady: Bool {
    guard let verifiedModel else { return false }
    return flow.configured && verifiedModel.name == p.o.model && lib.items.contains(verifiedModel)
  }
  @EditorState private var confirmDownload = false
  private var step: SetupProgress.Step { flow.progress.step }
  @Environment(\.colorScheme) private var scheme
  private var accent: Color {
    scheme == .dark ? Color(red: 0.66, green: 0.64, blue: 1) : Color(red: 0.31, green: 0.28, blue: 0.82)
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 7) {
        ForEach(SetupProgress.Step.allCases, id: \.rawValue) { page in
          Capsule().fill(page == step ? accent : Color.secondary.opacity(0.22))
            .frame(width: page == step ? 20 : 7, height: 7)
        }
      }.accessibilityElement().accessibilityLabel(ui("Step %@ of 4", step.rawValue + 1))
      ViewThatFits(in: .vertical) {
        page.fixedSize(horizontal: false, vertical: true)
        ScrollView { page.padding(.vertical, 8) }
      }.frame(maxHeight: .infinity)
      Divider().padding(.bottom, 15)
      HStack(spacing: 12) {
        if step != .welcome {
          Button(ui("Back")) {
            flow.error = ""
            flow.progress.step = SetupProgress.Step(rawValue: step.rawValue - 1) ?? .welcome
          }.disabled(flow.testing)
        }
        if step != .ready {
          Button(ui("Skip Setup")) { flow.finish(false) }.buttonStyle(.link)
        }
        Spacer()
        actions
      }.controlSize(.large)
    }
    .padding(.horizontal, 32).padding(.vertical, 20)
    .frame(width: 530, height: 482)
    .background(Color(nsColor: .windowBackgroundColor))
    .tint(accent)
    .onChange(of: p.o.profiles) { _, profiles in
      if step == .translation && p.o.provider == .custom && flow.progress.route == "add" {
        flow.choose(p.o.providerID)
      }
      if step == .translation && !flow.local
        && TranslationProvider(rawValue: flow.progress.route) == nil && flow.progress.route != "add"
        && !(profiles ?? []).contains(where: { $0.id == flow.progress.route }) {
        flow.choose("add")
      }
    }
    .sheet(isPresented: $flow.showGemini, onDismiss: { flow.cancelTest(); flow.error = "" }) {
      geminiSetup.interactiveDismissDisabled(flow.testing)
    }
    .modifier(SettingsPresentation(p: p))
    .environment(\.locale, InterfaceStrings.shared.locale)
    .task(id: step == .translation && flow.local ? p.o.model : "") {
      guard step == .translation, flow.local else { return }
      verifiedModel = nil
      while !Task.isCancelled {
        if !lib.scanning && !lib.starting {
          await lib.refresh()
          guard !Task.isCancelled else { return }
          if let selected = lib.items.first(where: { $0.name == p.o.model }) {
            let valid = (try? await LocalAPI.probe.check(selected.name)) != nil
            guard !Task.isCancelled else { return }
            verifiedModel = valid ? selected : nil
          } else {
            verifiedModel = nil
          }
        }
        do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
      }
    }
    .alert(ui("Download Whisper Large V3 Turbo?"), isPresented: $confirmDownload) {
      Button(ui("Cancel"), role: .cancel) {}
      Button(ui("Download")) {
        lab.download(defaultSpeechModel) { p.switchModel?(defaultSpeechModel) }
      }
    } message: {
      Text(ModelFiles.displaySize(ModelFiles.bytes(defaultSpeechModel)))
    }
  }

  private var page: some View {
    VStack(spacing: 0) {
      switch step {
      case .welcome: welcome
      case .translation: translation
      case .voice: voice
      case .ready: ready
      }
    }
  }

  @ViewBuilder private func header(_ symbol: String, _ title: String, _ detail: String) -> some View {
    Image(systemName: symbol).font(.system(size: 24, weight: .medium))
      .foregroundStyle(accent).frame(width: 48, height: 48)
      .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
      .accessibilityHidden(true)
    Text(title).font(.system(size: 23, weight: .semibold)).padding(.top, 9)
    Text(detail).foregroundStyle(.secondary).padding(.top, 5).padding(.bottom, 16)
  }

  private static let examples = [
    "Indonesian": "Tunggu sebentar.", "Japanese": "ちょっと待って。", "English": "Wait a moment.",
    "Korean": "잠깐만 기다려.", "Mandarin Chinese": "等一下。", "Spanish": "Espera un momento.",
    "French": "Attends un instant.", "German": "Warte kurz.", "Thai": "รอสักครู่",
    "Vietnamese": "Chờ một chút.", "Portuguese": "Espere um momento.",
  ]

  @ViewBuilder private var welcome: some View {
    InterfacePicker(p: p).fixedSize().padding(.bottom, 14)
    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 80, height: 80)
      .accessibilityHidden(true)
    Text(ui("Welcome to Hanasou!")).font(.system(size: 24, weight: .semibold)).padding(.top, 5)
    Text(ui("Speak or type to see your translation on screen.")).foregroundStyle(.secondary).padding(.vertical, 10)
    VStack(spacing: 0) {
      language(ui("Source language"), ["Auto-detect"] + languages, $flow.progress.source)
      Divider()
      language(ui("Target language"), languages, $flow.progress.target)
    }.padding(.horizontal, 16).setupCard()
    let target = flow.progress.target
    let source = flow.progress.source
    VStack(spacing: 4) {
      if source == target {
        Text(ui("Matching languages will polish your wording.")).foregroundStyle(.secondary)
      } else if let example = Self.examples[target] {
        Text(example).font(.system(size: 18, weight: .medium))
        if target == "Japanese" { Text("Chotto matte.").foregroundStyle(accent).fontWeight(.medium) }
        Text(Self.examples[source] ?? (target == "Indonesian" ? "Wait a moment." : "Tunggu sebentar."))
          .foregroundStyle(.secondary).font(.caption)
      }
    }.frame(height: 64).padding(.top, 14)
  }

  private func option(_ icon: String, _ title: String, _ detail: String, selected: Bool,
                      recommended: Bool = false, price: String? = nil, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 12) {
        Image(systemName: icon).font(.system(size: 17, weight: .medium))
          .foregroundStyle(selected ? accent : Color.secondary).frame(width: 27)
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 7) {
            Text(title).fontWeight(.semibold)
            if recommended { badge(ui("Recommended"), accent) }
          }
          Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
        if let price { badge(price, scheme == .dark ? .mint : Color(red: 0.04, green: 0.40, blue: 0.24)) }
        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
          .foregroundStyle(selected ? accent : Color.secondary.opacity(0.45)).font(.system(size: 15))
      }.padding(.horizontal, 15).frame(minHeight: 66)
        .background(selected ? accent.opacity(0.055) : Color.clear).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func badge(_ title: String, _ color: Color) -> some View {
    Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(color)
      .padding(.horizontal, 7).padding(.vertical, 2).background(color.opacity(0.10), in: Capsule()).fixedSize()
  }

  private func language(_ label: String, _ choices: [String], _ value: Binding<String>) -> some View {
    Menu {
      Picker(label, selection: value) {
        ForEach(choices, id: \.self) { Text(ui($0)).tag($0) }
      }.labelsHidden()
    } label: {
      HStack {
        Text(label)
        Spacer()
        Text(ui(value.wrappedValue)).fontWeight(.medium)
        Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
      }.frame(height: 44).contentShape(Rectangle())
    }.menuStyle(.button).buttonStyle(.plain)
      .accessibilityLabel(label).accessibilityValue(ui(value.wrappedValue))
  }

  @ViewBuilder private var localSetup: some View {
    if lib.connection == .missing {
      Text(ui("Install Ollama, then open it and return here."))
      Link(ui("Get Ollama for Mac ↗"), destination: URL(string: "https://ollama.com/download/mac")!)
    } else if lib.connection == .checking || lib.starting {
      ProgressView(lib.status).controlSize(.small)
    } else if lib.connection != .connected {
      Button(ui("Open Ollama")) { Task { await lib.launch() } }
      if !lib.problem.isEmpty { Text(lib.problem).foregroundStyle(.secondary) }
    } else {
      HStack {
        Text(localReady ? LocalModel.title(p.o.model) : ui("Choose a local chat model."))
          .lineLimit(1).truncationMode(.middle)
        Spacer()
        Button(ui("Manage Models…")) { p.sheet = .ollama }
      }
      if !flow.configured && !lib.has(defaultModel) {
        Text(ui("Recommended download · Qwen3 4B Instruct · about 2.5 GB"))
          .font(.callout).foregroundStyle(.secondary)
      }
      if let name = lib.downloading {
        Text(ui("Downloading ") + LocalModel.title(name)).foregroundStyle(.secondary)
      }
    }
  }

  private var provider: TranslationProvider? { TranslationProvider(rawValue: flow.progress.route) }
  private var otherName: String? {
    if [.groq, .gemini, .ollama].contains(provider) { return nil }
    return provider?.rawValue ?? p.o.profiles?.first { $0.id == flow.progress.route }?.name ?? ui("Add Provider")
  }

  @ViewBuilder private var translation: some View {
    header("character.bubble", ui("Choose a translation service"), ui("You can change this later in Settings."))
    VStack(spacing: 0) {
      option("bolt", "Groq", ui("Fast for live conversations."), selected: provider == .groq,
             recommended: true, price: ui("Limited free tier")) { flow.choose(TranslationProvider.groq.rawValue) }
      Divider()
      option("sparkles", "Google Gemini", ui("Good for casual Japanese."), selected: flow.gemini,
             price: ui("Limited free tier")) { flow.choose(TranslationProvider.gemini.rawValue) }
      Divider()
      option("desktopcomputer", ui("Ollama on this Mac"), ui("Offline after a ≈2.5 GB model download."),
             selected: flow.local, price: ui("Free")) { flow.choose(TranslationProvider.ollama.rawValue) }
    }.setupCard()
    HStack {
      Menu {
        ForEach([TranslationProvider.cloudflare, .openRouter], id: \.self) { kind in
          Button(kind.rawValue) { flow.choose(kind.rawValue) }
        }
        ForEach((p.o.profiles ?? []).filter { $0.kind == .custom }) { profile in
          Button(profile.name) { flow.choose(profile.id) }
        }
        Divider()
        Button(ui("Add Provider")) { flow.choose("add") }
      } label: { Text(otherName ?? ui("Other Provider…")).foregroundStyle(accent).lineLimit(1) }
        .menuStyle(.borderlessButton).fixedSize(horizontal: otherName == nil, vertical: true)
      Spacer()
      if !flow.local && flow.configured {
        Label(ui("Already set up"), systemImage: "checkmark.circle").foregroundStyle(.secondary)
        Button(ui("Configure…")) {
          if let profile = flow.selectedProfile { p.edit(profile) } else { p.sheet = .cloud }
        }
      } else if otherName == nil && !flow.local {
        Text(ui("Cloudflare, OpenRouter and more")).font(.caption).foregroundStyle(.secondary)
      }
    }.padding(.vertical, 8)
    if flow.local {
      VStack(alignment: .leading, spacing: 5) { localSetup }.font(.callout)
    }
  }

  private var geminiSetup: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Google Gemini").font(.title2.bold())
      Text(LocalizedStringKey(ui("Sign in to Google AI Studio and choose **Create API key**.")))
      if let page = TranslationProvider.gemini.keyPage, let url = URL(string: page) {
        Link(ui("Get API Key ↗"), destination: url)
      }
      SecureField(ui("Paste your Gemini API key"), text: $flow.key)
        .textFieldStyle(.roundedBorder).disabled(flow.testing).onChange(of: flow.key) { _, _ in flow.error = "" }
      if !flow.error.isEmpty { Text(flow.error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
      HStack {
        Spacer()
        if flow.testing {
          ProgressView().controlSize(.small)
          Button(ui("Cancel Test")) { flow.cancelTest() }
        } else {
          Button(ui("Cancel")) { flow.showGemini = false }.keyboardShortcut(.cancelAction)
          primary(ui("Test & Continue")) { flow.testGemini() }
            .disabled(flow.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }.padding(22).frame(width: 430)
  }

  private var typing: Bool { flow.progress.typingOnly == true }
  private var whisperDetail: String {
    if p.o.engine == .whisper && lab.available { return p.o.whisper + ui(" is ready") }
    if lab.installed.contains(defaultSpeechModel) { return "Whisper " + defaultSpeechModel }
    return ui("Supports automatic language detection · %@", ModelFiles.displaySize(ModelFiles.bytes(defaultSpeechModel)))
  }

  private func selectEngine(_ engine: SpeechEngine) {
    flow.progress.typingOnly = false
    if engine != p.o.engine { p.changeEngine?(engine) }
  }

  @ViewBuilder private var voice: some View {
    header("waveform", ui("Set up voice input"), ui("Choose how to turn speech into text."))
    VStack(spacing: 0) {
      option("waveform", "WhisperKit", whisperDetail,
             selected: !typing && p.o.engine == .whisper, recommended: true) { selectEngine(.whisper) }
      if #available(macOS 26, *) {
        Divider()
        option("apple.logo", "Apple Speech", ui("Use speech recognition built into macOS."),
               selected: !typing && p.o.engine == .apple) { selectEngine(.apple) }
      }
      Divider()
      option("keyboard", ui("Typing only"), ui("Start without downloading a speech model."),
             selected: typing) { flow.progress.typingOnly = true }
    }.setupCard().disabled(p.working || p.loadingModel != nil || lab.downloading != nil)
    Group {
      if let name = lab.downloading {
        let fraction = min(1, Double(lab.bytes) / Double(max(1, ModelFiles.bytes(name))))
        VStack(spacing: 7) {
          HStack {
            Text(ui("Downloading ") + "Whisper " + name)
            Spacer()
            Text(fraction.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
          }
          ProgressView(value: fraction).progressViewStyle(.linear)
        }
      } else if !typing && p.o.engine == .apple {
        AppleModelView(p: p)
      } else if !typing && p.switching {
        ProgressView(p.speech).controlSize(.small)
      } else if !typing && !lab.available && !lab.notice.isEmpty {
        Text(lab.notice)
      } else if !typing && !lab.available && lab.installed.contains(defaultSpeechModel) {
        Text(p.speech)
      } else {
        Text(ui("You can change this in Settings → Speech."))
      }
    }.font(.callout).foregroundStyle(.secondary).frame(minHeight: 34).padding(.top, 9)
  }

  private var shortcutsToShow: [ShortcutAction] {
    [ShortcutAction.hold, .handsFree, .typing, .recall].filter { action in
      p.o.binding(action).enabled && !p.shortcutConflicts.contains(action)
        && ((!typing && lab.available) || (action != .hold && action != .handsFree))
    }
  }

  @ViewBuilder private var ready: some View {
    header("checkmark", ui("Hanasou! is ready"), ui(flow.progress.source) + " → " + ui(flow.progress.target))
    HStack(spacing: 13) {
      Text(ui("Click this menu bar icon to type.")).fontWeight(.medium)
      Spacer()
      HStack(spacing: 10) {
        Image(nsImage: Controller.idleIcon).foregroundStyle(accent).padding(4)
          .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
        Image(systemName: "battery.100").font(.system(size: 15))
        Image(systemName: "wifi")
        Image(systemName: "switch.2")
        Text("10.24").fontWeight(.medium)
      }.padding(4).padding(.trailing, 5).setupCard().accessibilityHidden(true)
    }.padding(.bottom, 13)
    let actions = shortcutsToShow
    VStack(spacing: 0) {
      ForEach(actions) { action in
        if action != actions.first { Divider() }
        HStack(spacing: 10) {
          Image(systemName: shortcutIcon(action)).foregroundStyle(accent).font(.system(size: 15)).frame(width: 22)
          Text(action == .hold ? ui("Hold to speak") : action == .typing ? ui("Open typing field") : action.title)
          Spacer()
          Text(p.o.binding(action).title).font(.system(size: 12, weight: .medium))
            .padding(.vertical, 4).padding(.horizontal, 8)
            .background(.quinary, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
        }.padding(.horizontal, 15).frame(minHeight: actions.count > 3 ? 38 : 45)
      }
    }.setupCard()
    Group {
      if typing || !lab.available { Text(ui("To add voice, open Settings → Speech.")) }
      else if actions.contains(.hold) { Text(ui("Release %@ to translate.", p.o.binding(.hold).title)) }
    }.font(.callout).foregroundStyle(.secondary).padding(.top, 14)
  }

  private func shortcutIcon(_ action: ShortcutAction) -> String {
    switch action {
    case .hold: "mic"
    case .handsFree: "waveform"
    case .typing: "keyboard"
    case .recall: "clock.arrow.circlepath"
    }
  }

  private func primary(_ title: String, _ action: @escaping () -> Void) -> some View {
    Button(title, action: action).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
  }

  @ViewBuilder private var actions: some View {
    switch step {
    case .welcome:
      primary(ui("Continue")) { flow.selectLanguages() }
    case .translation:
      if flow.local || flow.configured {
        primary(ui("Continue")) { flow.useConfigured() }.disabled(flow.local && !localReady)
      } else {
        primary(otherName == nil ? ui("Connect %@…", flow.progress.route) : ui("Connect…")) {
          if flow.gemini { flow.showGemini = true }
          else { p.chooseProvider(flow.progress.route) }
        }
      }
    case .voice:
      if lab.downloading != nil {
        Button(ui("Cancel Download")) { lab.current?.cancel() }
      } else if typing || lab.available {
        primary(ui("Continue")) { flow.progress.step = .ready }
      } else if p.o.engine == .whisper && !p.switching {
        if lab.installed.contains(defaultSpeechModel) {
          primary(ui("Retry")) { p.switchModel?(defaultSpeechModel) }
        } else {
          primary(ui("Download Model…")) { confirmDownload = true }
        }
      }
    case .ready:
      primary(ui("Start Translating")) { flow.finish(true) }
    }
  }
}

private extension View {
  func setupCard() -> some View {
    background(.background).clipShape(RoundedRectangle(cornerRadius: 12))
      .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary))
  }
}
