import AVFoundation
import AppKit
import Foundation

struct SpeechTiming: Codable {
  let clip: Double
  let seconds: Double
  var summary: String {
    String(format: "%.2f s  ·  %.1f× real time", seconds, clip / max(0.0001, seconds))
  }
}
extension Translator {
  func benchmark() async throws -> (SpeechTiming, String) {
    let b = try indonesianFixture()
    let audio = samples16(b)
    let opts = Options()
    var times = [Double]()
    var text = ""
    for i in 0...3 {
      try Task.checkCancellation()
      let start = ProcessInfo.processInfo.systemUptime
      text = try await transcribe(audio, opts)
      if i > 0 { times.append(ProcessInfo.processInfo.systemUptime - start) }
    }
    return (SpeechTiming(clip: Double(audio.count) / 16000, seconds: times.sorted()[1]), text)
  }
}

final class SpeechLab: ObservableObject {
  @Published var downloading: String?
  @Published var bytes: Int64 = 0
  @Published var notice = ""
  @Published var action: String?
  @Published var remove: String?
  @Published var installed = Set(variants.filter { Translator.installed($0) })
  @Published var scores: [String: SpeechTiming] =
    UserDefaults.standard.data(forKey: "speech.times1").flatMap {
      try? JSONDecoder().decode([String: SpeechTiming].self, from: $0)
    } ?? [:]
  @Published var recording = false
  @Published var testing = false
  @Published var available = false
  @Published var failedModel: String?
  @Published var raw = ""
  @Published var detail = ""
  @Published var level = 0.0
  @Published var seconds = 0
  var current: Task<Void, Never>?
  var token = UUID()
  var test: (() -> Void)?
  var cancelTest: (() -> Void)?
  func refresh() { installed = Set(variants.filter { Translator.installed($0) }) }
  func download(_ name: String, activate: @escaping @MainActor () -> Void) {
    guard downloading == nil, ModelFiles.manifest[name] != nil, !installed.contains(name) else {
      return
    }
    downloading = name
    bytes = 0
    notice = ""
    let id = UUID()
    token = id
    current = Task { @MainActor in
      defer {
        refresh()
        downloading = nil
        current = nil
      }
      do {
        try await ModelFiles.install(name) { [weak lab = self] received in
          Task { @MainActor [weak lab] in
            guard let lab, lab.token == id, lab.downloading == name, received > lab.bytes else {
              return
            }
            lab.bytes = received
          }
        }
        if available {
          notice = name + ui(" installed. Choose Use to switch.")
        } else {
          activate()
        }
      } catch { notice = Task.isCancelled ? ui("Download canceled.") : error.localizedDescription }
    }
  }
  func trash(_ name: String, active: String) {
    do {
      try ModelFiles.trash(name, active: active)
      refresh()
      notice = name + ui(" moved to Trash.")
    } catch { notice = error.localizedDescription }
  }
  func save(_ timing: SpeechTiming, name: String) {
    scores[name] = timing
    if let d = try? JSONEncoder().encode(scores) {
      UserDefaults.standard.set(d, forKey: "speech.times1")
    }
  }
}

extension Controller {
  func configureSpeech() {
    let lab = p.lab
    lab.test = { [weak self] in self?.toggleTest() }
    lab.cancelTest = { [weak self] in self?.abortTest() }
    NotificationCenter.default.addObserver(
      self, selector: #selector(windowClosed(_:)), name: NSWindow.willCloseNotification, object: nil
    )
    NotificationCenter.default.addObserver(
      self, selector: #selector(windowClosed(_:)), name: NSWindow.didMiniaturizeNotification,
      object: nil)
  }
  @objc func windowClosed(_ n: Notification) {
    if (n.object as? NSWindow) === window { abortTest() }
  }
  func toggleTest() {
    let l = p.lab
    if l.recording {
      endTest()
      return
    }
    guard !p.working, !p.switching, ready else { return }
    l.raw = ""
    l.detail = ""
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized: break
    case .notDetermined:
      p.working = true
      AVCaptureDevice.requestAccess(for: .audio) { _ in
        DispatchQueue.main.async {
          self.p.refresh()
          self.p.working = false
        }
      }
      return
    default:
      p.refresh()
      return
    }
    do {
      let mic = Capture()
      try mic.start(p.o.mic)
      opts = p.o
      cap = mic
      started = Date()
      l.seconds = 0
      l.level = 0
      l.testing = true
      l.recording = true
      p.working = true
      dismiss()
    } catch { l.detail = ui("Check your selected microphone and try again.") }
  }
  func tickTest() {
    let elapsed = Date().timeIntervalSince(started)
    guard window?.isVisible == true, window?.isMiniaturized == false, p.showingSpeechInput else {
      abortTest()
      return
    }
    if elapsed >= Double(opts.length) {
      endTest()
      return
    }
    p.lab.seconds = max(0, Int(elapsed))
    p.lab.level = cap?.level() ?? 0
  }
  func abortTest() {
    guard p.lab.recording else { return }
    _ = cap?.finish()
    cap = nil
    p.lab.recording = false
    p.lab.testing = false
    p.working = false
    p.lab.level = 0
    p.lab.seconds = 0
    p.lab.detail = ""
  }
  func endTest() {
    guard let c = cap, p.lab.recording else { return }
    let l = p.lab
    cap = nil
    l.recording = false
    l.level = 0
    l.detail = ""
    let audio = c.finish()
    let settings = opts
    Task { @MainActor in
      defer {
        l.testing = false
        p.working = false
      }
      do {
        l.raw = try await tr.transcribe(audio, settings)
        l.detail = ""
      } catch { l.detail = error.localizedDescription }
    }
  }
}
