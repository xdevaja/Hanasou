import Foundation

enum Failure: LocalizedError {
  case message(String)
  case translation
  var errorDescription: String? {
    if case .message(let text) = self { return text }
    return "translation"
  }
}
let defaultModel = "qwen3:4b-instruct-2507-q4_K_M"
@main struct OllamaTest {
  @MainActor static func main() async throws {
    let port = UInt16(CommandLine.arguments[1])!
    precondition(port > 1024 && port != 11434)
    let defaults = UserDefaults(suiteName: "com.devaja.hanasou.test." + UUID().uuidString)!
    let api = LocalAPI(port: port)
    let lib = OllamaLibrary(defaults: defaults, api: api)
    await lib.refresh()
    precondition(lib.connection == .connected && lib.items.isEmpty)
    let empty = await api.canTranslate("demo:latest")
    precondition(!empty)
    lib.startPull("demo:latest")
    for _ in 0..<100 where lib.busy { try await Task.sleep(nanoseconds: 50_000_000) }
    precondition(
      !lib.busy && lib.progress.status == "success" && lib.progress.done == 100
        && lib.has("demo:latest"), "\(lib.problem) \(lib.notice)")
    let item = lib.items[0]
    try await api.check(item.name)
    let available = await api.canTranslate(item.name)
    let wrong = await api.canTranslate(defaultModel)
    precondition(available && !wrong)
    await lib.delete(item, active: item.name)
    precondition(lib.has(item.name))
    await lib.delete(item, active: defaultModel)
    precondition(lib.items.isEmpty && lib.problem.isEmpty)
    let removed = await api.canTranslate(item.name)
    precondition(!removed)
    lib.startPull("bad:latest")
    for _ in 0..<60 where lib.busy { try await Task.sleep(nanoseconds: 50_000_000) }
    precondition(lib.problem == "test error")
    lib.startPull("slow:latest")
    for _ in 0..<60 where lib.progress.done == 0 { try await Task.sleep(nanoseconds: 50_000_000) }
    precondition(lib.busy && lib.progress.done > 0)
    lib.cancel()
    for _ in 0..<60 where lib.busy { try await Task.sleep(nanoseconds: 50_000_000) }
    precondition(!lib.busy && lib.notice.contains("canceled"))
    print(
      "Passed empty library, streamed pull, capability check, active guard, delete, error and cancel"
    )
  }
}
