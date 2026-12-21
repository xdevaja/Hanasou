import AVFoundation
import AppKit
import ServiceManagement
import SwiftUI
import WhisperKit

let resources = Bundle.main.resourceURL!
let languages = [
  "Indonesian", "Japanese", "English", "Korean", "Mandarin Chinese", "Spanish", "French", "German",
  "Thai", "Vietnamese", "Portuguese",
]
let codes = ["id", "ja", "en", "ko", "zh", "es", "fr", "de", "th", "vi", "pt"]
func code(_ l: String) -> String { languages.firstIndex(of: l).map { codes[$0] } ?? "auto" }
let shortcuts = [
  "Right Option", "Right Control", "Right Shift", "Right Command", "Left Option", "Left Control",
]
let masks: [UInt64] = [0x40, 0x2000, 4, 16, 32, 1]
let defaultSpeechModel = "Large V3 Turbo"
struct SpeechModel: Identifiable {
  let name: String
  let folder: String
  let detail: String
  var id: String { name }
  init(_ name: String, _ folder: String, _ detail: String) {
    self.name = name
    self.folder = folder
    self.detail = detail
  }
  static let catalog = [
    SpeechModel(defaultSpeechModel, "large-v3-v20240930_turbo_632MB", "Recommended for live conversation"),
    SpeechModel("Large V3", "large-v3", "Full model · uses more memory"),
  ]
  // Keep older installations usable without offering new downloads.
  static let supported = catalog + [
    SpeechModel("Large V3 (compressed)", "large-v3_947MB", "947 MB variant plus tokenizer"),
    SpeechModel("Medium", "medium", "Multilingual model between Small and Large"),
    SpeechModel("Small", "small", "Balanced accuracy and memory use"),
    SpeechModel("Base", "base", "Lightweight for clear speech"),
    SpeechModel("Tiny", "tiny", "Lowest memory use, less accurate"),
  ]
}
let variants = SpeechModel.supported.map(\.name)
let defaultModel = "qwen3:4b-instruct-2507-q4_K_M"
let durations = [5.0, 10, 15, 20, 30, 45, 60]
struct Options: Codable, Equatable {
  var shortcut = shortcuts[0], length = 30
  // Legacy fields remain readable until an action is customized.
  var bindings: [String: ShortcutBinding]?
  var readingPriority: ReadingLayout?
  private var draftKey: String?
  var typingShortcut: TypingShortcut {
    get { draftKey.flatMap(TypingShortcut.init(rawValue:)) ?? .optionSpace }
    set { draftKey = newValue.rawValue }
  }
  var source = "Indonesian", target = languages[1], mic = "", whisper = defaultSpeechModel
  private var savedEngine: SpeechEngine?
  var engine: SpeechEngine {
    get {
      if #available(macOS 26, *) { return savedEngine ?? .whisper }
      return .whisper
    }
    set { savedEngine = newValue }
  }
  var savedTimeout: Int?
  var savedFallback: Bool?
  var cloudBackups: [String: [String]]?
  var disabledBackups: Set<String>?
  var profiles: [ProviderProfile]?
  var customID: String?
  var cloudConfigured: Bool?
  var savedProvider: TranslationProvider?
  var savedCloudModel: CloudModel?
  var model = defaultModel
  var prompt = PromptPreset.casual.text
  var savedPresets: PromptLibrary?
  var size = 30.0, opacity = 0.90, position = "Bottom", duration = 15.0, romaji = true
  // Older preferences always stored a fixed duration, including 15 seconds.
  var automaticDuration: Bool? = true
  var readingSpeed: ReadingSpeed?
  private var savedResultTranscript: Bool?
  var showResultTranscript: Bool {
    get { savedResultTranscript == true }
    set { savedResultTranscript = newValue }
  }
  private var savedLivePreview: Bool?
  var livePreview: Bool {
    get { savedLivePreview ?? true }
    set { savedLivePreview = newValue }
  }
  private var savedTranscriptReview: Bool?
  var reviewTranscript: Bool {
    get { savedTranscriptReview ?? false }
    set { savedTranscriptReview = newValue }
  }
  var save = false
  private var copyResults: Bool?
  var autoCopy: Bool {
    get { copyResults == true }
    set { copyResults = newValue }
  }
  var mask: UInt64 { masks[shortcuts.firstIndex(of: shortcut) ?? 0] }
  var route: String { "\(ui(source))   →   \(ui(target))".uppercased() }
  func fill(_ s: String) -> String {
    s.replacingOccurrences(
      of: "{source}", with: source == "Auto-detect" ? "the detected language" : source
    ).replacingOccurrences(of: "{target}", with: target).replacingOccurrences(
      of: "{sourceCode}", with: code(source).uppercased()
    ).replacingOccurrences(of: "{targetCode}", with: code(target).uppercased())
  }
  func system(_ origin: TranscriptOrigin = .automatic, draft: PromptPreset? = nil) -> String {
    let preset = draft ?? presets.current
    let base = fill(prompt)
    guard origin != .typed, prompt == preset.text, preset.cleanup else { return base }
    // Edited instructions get generic guidance only. Never append examples in the wrong language.
    guard let factory = preset.template else {
      return base + "\n" + origin.instruction
    }
    let examples = factory.speechExamples(origin)
    return [base, examples, origin.instruction, factory.nameReminder]
      .filter { !$0.isEmpty }.joined(separator: "\n")
  }
  func message(_ text: String) -> String {
    // AUTO is a setting, and small models can translate it as part of the utterance.
    let prefix = source == "Auto-detect" ? "" : fill("{sourceCode}: ")
    return prefix + text + fill("\n{targetCode}:")
  }
  mutating func normalize() {
    if bindings?[ShortcutAction.recall.rawValue] == nil,
      conflict(binding(.recall), for: .recall) != nil
    {
      setBinding(.off, for: .recall)
    }
    if !durations.contains(duration) { duration = 15 }
    if readingPriority == nil { readingPriority = priority }
    let chunks = overlayDesign.chunks
    var design = OverlayDesign()
    design.chunks = chunks
    design.translation.size = 30
    design.layout = japaneseFormat
    design.minimalRoman = false
    overlayDesign = design
    var place = OverlayPlacement()
    place.anchor = placement.anchor
    placement = place
    selectedTheme = nil
    customSurface = nil
    opacity = 0.9
    size = 30
    length = 30
  }
  // Missing on upgrades so the previous floating position stays active.
  var menuBarVoice: Bool? = true
  var voicePlacement: OverlayPlacement? { menuBarVoice == true ? nil : placement }
  var savedPlacement: OverlayPlacement?
  var selectedTheme: OverlayTheme?
  var customSurface: OverlaySurface?
  var savedOverlay: OverlayDesign?
}
struct Phrase: Identifiable, Codable {
  var id = UUID(), date = Date()
  var source: String, output: String
  let language: String
  // Optional to keep pre-review History entries readable.
  var originalSource: String?
  var originalOutput: String?
  var translationInput: String?
  var verifiedFor: String?
  var presetName: String?
  var inputLanguage: String?
  var voiceStyle: String?
  var voiceSeconds: Double?
  var speechEngine: SpeechEngine?
  var servedBy: TranslationProvider?
  var fallbackFrom: TranslationProvider?
  var fallbackReason: CloudInterruption?
  var fallbackLabel: String? {
    guard let servedBy, let fallbackFrom, let fallbackReason else { return nil }
    let name = servedBy == .ollama ? "Ollama" : ui(servedBy.rawValue)
    return ui(fallbackFrom.rawValue) + " → " + name + " · " + ui(fallbackReason.rawValue)
  }
  var typed: Bool?  // Missing on voice entries, including older History.
  var roman: String { language == "Japanese" ? reading(output) : "" }
}
struct Mic: Identifiable {
  let id: String, name: String, device: AudioDeviceID
  static func list() -> [Mic] {
    AudioProcessor.getAudioDevices().compactMap { dev in
      var prop = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
      var uid: Unmanaged<CFString>?
      var size = UInt32(MemoryLayout.size(ofValue: uid))
      guard AudioObjectGetPropertyData(dev.id, &prop, 0, nil, &size, &uid) == noErr, let uid else {
        return nil
      }
      return Mic(id: uid.takeRetainedValue() as String, name: dev.name, device: dev.id)
    }
  }
}
final class MicrophoneMonitor {
  private let system = AudioObjectID(kAudioObjectSystemObject)
  private var devices = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain)
  private let listener: AudioObjectPropertyListenerBlock

  init(_ changed: @escaping () -> Void) {
    listener = { _, _ in changed() }
    AudioObjectAddPropertyListenerBlock(system, &devices, .main, listener)
  }
  deinit {
    AudioObjectRemovePropertyListenerBlock(system, &devices, .main, listener)
  }
}
enum Page: String, CaseIterable {
  case general = "General"
  case speech = "Speech"
  case translation = "Translation"
  case shortcuts = "Shortcuts"
  case appearance = "Appearance"
  case history = "History"
}
enum Sheet: String, Identifiable {
  case ollama = "Ollama Models"
  case cloud = "Cloudflare Workers AI"
  case profile = "Configure Provider"
  var id: String { rawValue }
}
final class Preferences: ObservableObject {
  var showingSpeechInput: Bool { page == .speech && speechPage == .input && sheet == nil }
  @Published var sheet: Sheet?
  var providerStore = CloudKeychain.shared
  var afterProviderDismissal: (@MainActor () -> Void)?
  @Published var promptEditorOpen = false
  var openSetup: (@MainActor () -> Void)?
  var openPromptEditor: (@MainActor (PresetAction) -> Void)?
  let health: ProviderHealth
  var cloudPause: CloudPause { health.pause(o.modelKey) }
  var editingProvider: ProviderProfile?
  var providerState: ProviderState { health.state(o.modelKey) }
  let lab = SpeechLab()
  var reviewHistory: ((Phrase) -> Void)?
  var reviewExample: ((Example) -> Void)?
  var historyChanged: ((Set<UUID>, Bool) -> Void)?
  var forgetOverlay: ((UUID?) -> Void)?
  @Published var interfaceLanguage: InterfaceLanguage {
    didSet {
      defaults.set(interfaceLanguage.rawValue, forKey: InterfaceLanguage.key)
      languageChanged?(interfaceLanguage)
    }
  }
  var languageChanged: ((InterfaceLanguage) -> Void)?
  let defaults: UserDefaults
  let collection: LocalCollection
  @Published var o: Options {
    didSet {
      if let d = try? JSONEncoder().encode(o) {
        defaults.set(d, forKey: "options.v3")
        defaults.set(true, forKey: "preferences.v1")
      }
      if oldValue.providerID != o.providerID || oldValue.translationLabel != o.translationLabel
        || oldValue.missingCredentials != o.missingCredentials
      {
        if o.missingCredentials != nil { health.replace(o.providerID) }
      }
      if oldValue.cloudBackups != o.cloudBackups || oldValue.disabledBackups != o.disabledBackups {
        health.routingChanged()
      }
      if oldValue.fallbackEnabled && !o.fallbackEnabled && health.date(o.modelKey) == nil {
        cloudPause.clear()
      }
      if oldValue.source != o.source && o.engine == .apple { prepareApple?(false) }
      if oldValue.save != o.save { store() }
    }
  }
  @Published var page: Page {
    didSet { defaults.set(page.rawValue, forKey: "settings.page") }
  }
  @Published var speechPage: SpeechPage {
    didSet { defaults.set(speechPage.rawValue, forKey: "settings.speech") }
  }
  @Published var translationPage: TranslationPage {
    didSet { defaults.set(translationPage.rawValue, forKey: "settings.translation") }
  }
  @Published var history = [Phrase]()
  private var micMonitor: MicrophoneMonitor?
  @Published var mics = [Mic]()
  let library: OllamaLibrary
  @MainActor lazy var updates = ReleaseUpdates(defaults: defaults)
  @Published var speechLabel: () -> String = { ui("Loading…") }
  @Published var appleState: AppleModelState = .checking
  var changeEngine: ((SpeechEngine) -> Void)?
  var prepareApple: ((Bool) -> Void)?
  var speech: String { o.engine == .apple ? appleState.message : speechLabel() }
  @Published var shortcutConflicts = Set<ShortcutAction>()
  @Published var recordingShortcut = false
  @Published var loginNote = ""
  @Published var working = false
  @Published var loadingModel: String?
  var switching: Bool {
    loadingModel != nil || (o.engine == .apple && (appleState == .checking || appleState == .installing))
  }
  @Published var login = false
  @Published var auth = AVCaptureDevice.authorizationStatus(for: .audio)
  @Published var previewLanguage: String?
  var showingPreview: Bool { previewLanguage != nil }
  var previewOverlay: ((OverlayMessage) -> Void)?
  var endOverlayPreview: (() -> Void)?
  var switchModel: ((String) -> Void)?
  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    health = ProviderHealth(defaults)
    interfaceLanguage = .load(defaults)
    collection = LocalCollection(
      defaults: defaults,
      directory: defaults === UserDefaults.standard
        ? nil : FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    page = Page(rawValue: defaults.string(forKey: "settings.page") ?? "") ?? .speech
    speechPage = SpeechPage(rawValue: defaults.string(forKey: "settings.speech") ?? "") ?? .input
    translationPage =
      TranslationPage(rawValue: defaults.string(forKey: "settings.translation") ?? "") ?? .output
    library = OllamaLibrary(defaults: defaults)
    var config = Options.load(from: defaults)
    config.normalize()
    o = config
    health.changed = { [weak self] in self?.objectWillChange.send() }
    if config.save, let d = defaults.data(forKey: "history.v3") {
      history = (try? JSONDecoder().decode([Phrase].self, from: d)) ?? []
    }
  }
  func store() {
    historyChanged?(Set(history.map(\.id)), o.save)
    if o.save, let data = try? JSONEncoder().encode(history) {
      defaults.set(data, forKey: "history.v3")
    } else {
      defaults.removeObject(forKey: "history.v3")
    }
  }
  func remember(_ p: Phrase) {
    history.insert(p, at: 0)
    history = Array(history.prefix(100))
    store()
  }
  func updateHistory(_ phrase: Phrase) {
    guard let index = history.firstIndex(where: { $0.id == phrase.id }) else { return }
    history[index] = phrase
    forgetOverlay?(phrase.id)
    store()
  }
  func deletePhrase(_ id: UUID) {
    history.removeAll { $0.id == id }
    forgetOverlay?(id)
    store()
  }
  func clear() {
    history = []
    forgetOverlay?(nil)
    store()
  }
  func monitorMicrophones(_ enabled: Bool) {
    guard enabled else {
      micMonitor = nil
      return
    }
    micMonitor = MicrophoneMonitor { [weak self] in self?.mics = Mic.list() }
    mics = Mic.list()
  }
  func refresh() {
    mics = Mic.list()
    auth = AVCaptureDevice.authorizationStatus(for: .audio)
    let status = SMAppService.mainApp.status
    login = status == .enabled || status == .requiresApproval
    loginNote = status == .requiresApproval ? ui("Allow Hanasou! in Login Items.") : ""
  }
  func setLogin(_ on: Bool) {
    do {
      if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
      refresh()
    } catch {
      refresh()
      loginNote = error.localizedDescription
    }
  }
}
