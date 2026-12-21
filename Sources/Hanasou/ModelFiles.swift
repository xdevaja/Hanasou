import CryptoKit
import Foundation

struct ModelAsset: Codable {
  let path: String
  let url: URL
  let size: Int64
  let hash: String
  func verify(_ file: URL) throws {
    let data = try Data(contentsOf: file, options: .mappedIfSafe)
    guard data.count == size else { throw Failure.message(ui("Incomplete download. Try again.")) }
    let digest: [UInt8]
    if hash.count == 64 {
      digest = Array(SHA256.hash(data: data))
    } else {
      var sha = Insecure.SHA1()
      sha.update(data: Data("blob \(size)\0".utf8))
      sha.update(data: data)
      digest = Array(sha.finalize())
    }
    guard digest.map({ String(format: "%02x", $0) }).joined() == hash else {
      throw Failure.message(ui("File verification failed. Try downloading again."))
    }
  }
}

enum ModelFiles {
  static let manifest: [String: [ModelAsset]] = {
    guard let data = try? Data(contentsOf: resources.appendingPathComponent("speech-models.json")),
      let parsed = try? JSONDecoder().decode([String: [ModelAsset]].self, from: data)
    else { return [:] }
    return parsed
  }()
  static func bytes(_ name: String) -> Int64 {
    manifest[name]?.reduce(Int64(0)) { $0 + $1.size } ?? 0
  }
  static func displaySize(_ n: Int64) -> String {
    n >= 1_000_000_000
      ? String(format: "%.2f GB", Double(n) / 1e9)
      : String(format: "%.1f MB", Double(n) / 1e6)
  }
  static func folder(_ name: String, base: URL = Translator.base) -> URL {
    let slug = SpeechModel.supported.first { $0.name == name }?.folder ?? "unknown"
    return base.appendingPathComponent(
      "models/argmaxinc/whisperkit-coreml/openai_whisper-" + slug)
  }
  static func complete(_ name: String, in folder: URL) -> Bool {
    guard let items = manifest[name], !items.isEmpty else { return false }
    return items.allSatisfy { file in
      let u = folder.appendingPathComponent(file.path)
      return (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(file.size)
    }
  }
  static func install(
    _ name: String, base: URL = Translator.base, progress: @escaping @Sendable (Int64) -> Void
  ) async throws {
    guard let files = manifest[name], files.count > 0 else {
      throw Failure.message(ui("Missing model information."))
    }
    let dest = folder(name, base: base)
    let fm = FileManager.default
    let parent = dest.deletingLastPathComponent()
    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
    let temp = parent.appendingPathComponent(".partial-" + UUID().uuidString)
    try fm.createDirectory(at: temp, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: temp) }
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 45
    config.timeoutIntervalForResource = 1800
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    var done: Int64 = 0
    for asset in files {
      try Task.checkCancellation()
      let offset = done
      let target = temp.appendingPathComponent(asset.path)
      try fm.createDirectory(
        at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      let observer = TransferProgress { n in progress(offset + min(n, asset.size)) }
      let (file, response) = try await session.download(from: asset.url, delegate: observer)
      defer { try? fm.removeItem(at: file) }
      guard (response as? HTTPURLResponse)?.statusCode == 200 else {
        throw Failure.message(ui("Hugging Face could not provide %@. Try again.", asset.path))
      }
      try Task.checkCancellation()
      try asset.verify(file)
      try fm.moveItem(at: file, to: target)
      done += asset.size
      progress(done)
    }
    try Task.checkCancellation()
    guard complete(name, in: temp) else { throw Failure.message(ui("Some model files are missing.")) }
    if fm.fileExists(atPath: dest.path) {
      _ = try fm.replaceItemAt(dest, withItemAt: temp)
    } else {
      try fm.moveItem(at: temp, to: dest)
    }
  }
  static func trash(_ name: String, active: String) throws {
    guard name != active, manifest[name] != nil else {
      throw Failure.message(ui("Switch to a different model first."))
    }
    try FileManager.default.trashItem(at: folder(name), resultingItemURL: nil)
  }
}

private final class TransferProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  let report: @Sendable (Int64) -> Void
  private var timer: DispatchSourceTimer?
  deinit { timer?.cancel() }
  init(_ report: @escaping @Sendable (Int64) -> Void) { self.report = report }
  func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
    let meter = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
    meter.schedule(deadline: .now(), repeating: .milliseconds(100))
    meter.setEventHandler { [weak task, report] in
      if let task, task.state == .running { report(max(0, task.countOfBytesReceived)) }
    }
    timer = meter
    meter.resume()
  }
}
