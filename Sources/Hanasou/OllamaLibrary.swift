import AppKit
import Foundation

struct LocalModel: Identifiable, Equatable {
  let name: String
  let size: Int64
  let digest: String
  var id: String { name }
  var title: String { Self.title(name) }
  static let light = "qwen2.5:1.5b"
  static func title(_ name: String) -> String {
    if name == defaultModel { return "Qwen3 4B Instruct" }
    if name == light { return "Qwen2.5 1.5B" }
    return name
  }
  var sizeLabel: String { ByteCountFormatter.string(fromByteCount: size, countStyle: .decimal) }
  static func canonical(_ input: String) -> String? {
    var name = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard name.count <= 160, !name.lowercased().contains("cloud"),
      name.range(
        of:
          #"^[A-Za-z0-9][A-Za-z0-9_.-]*(/[A-Za-z0-9][A-Za-z0-9_.-]*)?(:[A-Za-z0-9][A-Za-z0-9_.-]*)?$"#,
        options: .regularExpression) != nil
    else { return nil }
    if let slash = name.firstIndex(of: "/"), name[..<slash].contains(".") { return nil }
    if !name.contains(":") { name += ":latest" }
    return name
  }
  static func parse(_ row: [String: Any]) -> LocalModel? {
    guard let name = row["name"] as? String, canonical(name) != nil,
      row["remote_host"] == nil, row["remote_model"] == nil,
      let details = row["details"] as? [String: Any], let format = details["format"] as? String,
      !format.isEmpty,
      let size = row["size"] as? NSNumber, size.int64Value > 0,
      let digest = row["digest"] as? String, !digest.isEmpty
    else { return nil }
    if let caps = row["capabilities"] as? [String], !caps.contains("completion") { return nil }
    return LocalModel(name: name, size: size.int64Value, digest: digest)
  }
}
struct PullProgress {
  var status = ui("Contacting Ollama…")
  var parts = [String: (done: Int64, total: Int64)]()
  var done: Int64 { parts.values.reduce(0) { $0 + $1.done } }
  var total: Int64 { parts.values.reduce(0) { $0 + $1.total } }
  var fraction: Double? { total > 0 ? Double(done) / Double(total) : nil }
  mutating func read(_ data: Data) throws {
    guard let row = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw Failure.message(ui("Invalid download response."))
    }
    if let message = row["error"] as? String { throw Failure.message(message) }
    guard let state = row["status"] as? String else {
      throw Failure.message(ui("Missing download status."))
    }
    status = state.hasPrefix("pulling ") && state != "pulling manifest" ? ui("Downloading") : state
    if let key = row["digest"] as? String, let total = (row["total"] as? NSNumber)?.int64Value,
      total > 0
    {
      let current = (row["completed"] as? NSNumber)?.int64Value ?? 0
      parts[key] = (min(max(current, parts[key]?.done ?? 0), total), total)
    }
  }
}
final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
}

struct LocalAPI {
  static let shared = LocalAPI()
  // Bound each loopback metadata request so a stalled server can't block cloud translation.
  static let probe = LocalAPI(resourceTimeout: 0.5)
  private let session: URLSession
  private let base: URL
  init(port: UInt16 = 11434, resourceTimeout: TimeInterval = 86400) {
    base = URL(string: "http://127.0.0.1:\(port)/api/")!
    let c = URLSessionConfiguration.ephemeral
    c.connectionProxyDictionary = [:]
    c.timeoutIntervalForResource = resourceTimeout
    session = URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
  }
  func build(_ endpoint: String, _ body: [String: Any]? = nil, method: String? = nil) throws
    -> URLRequest
  {
    var r = URLRequest(
      url: base.appendingPathComponent(endpoint), cachePolicy: .reloadIgnoringLocalCacheData,
      timeoutInterval: body == nil ? 3 : 90)
    if let body {
      r.httpMethod = method ?? "POST"
      r.httpBody = try JSONSerialization.data(withJSONObject: body)
      r.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    return r
  }
  func request(_ endpoint: String, _ body: [String: Any]? = nil, method: String? = nil) async throws
    -> [String: Any]
  {
    let request = try build(endpoint, body, method: method)
    let data: Data
    let response: URLResponse
    do { (data, response) = try await session.data(for: request) } catch {
      if Task.isCancelled { throw CancellationError() }
      throw Failure.message(ui("Cannot reach Ollama. Check Settings → Translation → Provider."))
    }
    let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    if let error = obj?["error"] as? String { throw Failure.message(error) }
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
      throw Failure.message(ui("Ollama refused this request. Refresh and try again."))
    }
    if data.isEmpty && method == "DELETE" { return [:] }
    guard let obj else { throw Failure.message(ui("Unexpected response from the local server.")) }
    return obj
  }
  func models() async throws -> [LocalModel] {
    let response = try await request("tags")
    guard let rows = response["models"] as? [[String: Any]] else {
      throw Failure.message(ui("Unable to read Ollama models."))
    }
    return rows.compactMap(LocalModel.parse).sorted { $0.name < $1.name }
  }
  func check(_ name: String) async throws {
    let result = try await request("show", ["model": name])
    guard result["remote_host"] == nil, result["remote_model"] == nil,
      LocalModel.canonical(name) != nil
    else { throw Failure.message(ui("Choose a local model for private translation.")) }
    if let caps = result["capabilities"] as? [String], !caps.contains("completion") {
      throw Failure.message(ui("This model cannot generate text. Choose a chat model."))
    }
  }
  func canTranslate(_ name: String) async -> Bool {
    do {
      guard try await models().contains(where: { $0.name == name }) else { return false }
      try await check(name)
      return true
    } catch { return false }
  }
  func delete(_ model: LocalModel) async throws {
    guard try await models().contains(model) else {
      throw Failure.message(ui("The model changed. Refresh the list before deleting."))
    }
    _ = try await request("delete", ["model": model.name], method: "DELETE")
  }
  func pull(_ name: String, report: @escaping @MainActor (PullProgress) async -> Void) async throws
  {
    guard LocalModel.canonical(name) == name else {
      throw Failure.message(ui("Enter a local Ollama model name."))
    }
    let request = try build("pull", ["model": name, "stream": true])
    let (bytes, response) = try await session.bytes(for: request)
    defer { bytes.task.cancel() }
    var progress = PullProgress()
    var last = 0.0
    try await withTaskCancellationHandler {
      for try await line in bytes.lines where !line.isEmpty {
        try Task.checkCancellation()
        try progress.read(Data(line.utf8))
        let now = ProcessInfo.processInfo.systemUptime
        if now - last > 0.12 || progress.status == "success" {
          await report(progress)
          last = now
        }
      }
      try Task.checkCancellation()
      guard (response as? HTTPURLResponse)?.statusCode == 200, progress.status == "success" else {
        throw Failure.message(ui("Download interrupted. Retry to resume available layers."))
      }
    } onCancel: {
      bytes.task.cancel()
    }
  }
}
enum Connection: Equatable {
  case checking, missing, stopped, unavailable, connected
  static func detected(reachable: Bool, installed: Bool, running: Bool) -> Self {
    if reachable { return .connected }
    if running && installed { return .unavailable }
    return installed ? .stopped : .missing
  }
}
final class OllamaLibrary: ObservableObject {
  @Published var connection = Connection.checking
  @Published var items = [LocalModel]()
  @Published var starting = false
  @Published var scanning = false
  @Published var notice = ""
  @Published var problem = ""
  @Published var custom = ""
  @Published var pendingPull: String?
  @Published var pendingDelete: LocalModel?
  @Published var downloading: String?
  @Published var removing: String?
  @Published var progress = PullProgress()
  @Published var autoStart = false {
    didSet { defaults.set(autoStart, forKey: "ollama.autoStart") }
  }
  private var transfer: Task<Void, Never>?
  private var generation = 0
  let defaults: UserDefaults
  let api: LocalAPI
  static let bundleID = "com.electron.ollama"
  init(defaults: UserDefaults, api: LocalAPI = .shared) {
    self.defaults = defaults
    self.api = api
    self.autoStart = defaults.bool(forKey: "ollama.autoStart")
  }
  var appURL: URL? {
    let ws = NSWorkspace.shared
    if let found = ws.urlForApplication(withBundleIdentifier: Self.bundleID),
      FileManager.default.fileExists(atPath: found.path), !found.path.hasPrefix("/Volumes/")
    {
      return found
    }
    return [
      URL(fileURLWithPath: "/Applications/Ollama.app"),
      FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Applications/Ollama.app"),
    ].first { Bundle(url: $0)?.bundleIdentifier == Self.bundleID }
  }
  var busy: Bool { downloading != nil || removing != nil }
  func has(_ name: String) -> Bool { items.contains { $0.name == name } }
  var status: String {
    if starting { return ui("Starting Ollama…") }
    switch connection {
    case .checking: return ui("Checking Ollama…")
    case .missing: return ui("Ollama isn’t installed")
    case .stopped: return ui("Ollama is stopped")
    case .unavailable: return ui("Waiting for the local server")
    case .connected:
      return items.isEmpty ? ui("Connected · No local chat models") : ui("Connected to Ollama")
    }
  }
  @MainActor func refresh() async {
    generation += 1
    let current = generation
    scanning = true
    let models = try? await api.models()
    guard current == generation else { return }
    scanning = false
    guard !Task.isCancelled else { return }
    let next = Connection.detected(
      reachable: models != nil, installed: appURL != nil,
      running: !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID)
        .isEmpty)
    if next != connection { connection = next }
    if items != (models ?? []) { items = models ?? [] }
  }
  @MainActor func startup() async {
    await refresh()
    if autoStart && connection == .stopped { await launch() }
  }
  @MainActor func launch() async {
    guard !starting, let url = appURL else { return }
    starting = true
    problem = ""
    notice = ""
    defer { starting = false }
    let config = NSWorkspace.OpenConfiguration()
    config.activates = connection == .unavailable
    do {
      _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
      for _ in 0..<20 {
        await refresh()
        if connection == .connected { return }
        try await Task.sleep(nanoseconds: 500_000_000)
      }
      problem = ui("Open Ollama to finish its setup, then refresh.")
    } catch { problem = ui("Couldn’t launch Ollama. Open it in Finder, then refresh.") }
  }
  @MainActor func startPull(_ name: String) {
    guard !busy, connection == .connected, !has(name), LocalModel.canonical(name) == name else {
      return
    }
    progress = PullProgress()
    downloading = name
    notice = ""
    problem = ""
    transfer = Task {
      defer {
        downloading = nil
        transfer = nil
      }
      do {
        try await api.pull(name) { status in self.update(status) }
        await refresh()
        if has(name) {
          notice = ui("Downloaded ") + name + "."
          custom = ""
        } else {
          problem =
            ui("Download finished, but Ollama did not list a local chat model. Refresh the list.")
        }
      } catch {
        if Task.isCancelled {
          notice = ui("Download canceled. Ollama may retain partial files for a retry.")
        } else {
          problem = error.localizedDescription
        }
      }
    }
  }
  @MainActor func update(_ next: PullProgress) { progress = next }
  func cancel() { transfer?.cancel() }
  @MainActor func delete(_ item: LocalModel, active: String) async {
    guard !busy, item.name != active, items.contains(item) else { return }
    removing = item.name
    problem = ""
    notice = ""
    defer { removing = nil }
    do {
      try await api.delete(item)
      notice = ui("Removed ") + item.name + ui(" from Ollama.")
    } catch { problem = error.localizedDescription }
    await refresh()
  }
}
