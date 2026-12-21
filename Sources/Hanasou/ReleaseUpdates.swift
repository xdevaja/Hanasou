import AppKit
import SwiftUI

// The repository comes from the build, never from the response or a user's Git checkout.
struct ReleaseSource {
  let repository: String
  let installed: ReleaseVersion
  private let endpoint: URL

  init?(_ repository: String?, version: String) {
    guard let repository, let installed = ReleaseVersion(version) else { return nil }
    let parts = repository.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2,
      parts.allSatisfy({ part in
        !part.isEmpty && part != "." && part != ".."
          && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
      }), let url = URL(string: "https://api.github.com/repos/\(repository)/releases")
    else { return nil }
    self.repository = repository
    self.installed = installed
    endpoint = url
  }

  func request(page: Int) -> URLRequest {
    let url = installed.beta == nil
      ? endpoint.appendingPathComponent("latest")
      : endpoint.appending(queryItems: [
          URLQueryItem(name: "per_page", value: "100"),
          URLQueryItem(name: "page", value: String(page)),
        ])
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("Hanasou", forHTTPHeaderField: "User-Agent")
    return request
  }

  func newerRelease(_ tag: String) -> URL? {
    guard let remote = ReleaseVersion(tag), installed < remote,
      installed.beta != nil || remote.beta == nil else { return nil }
    return URL(string: "https://github.com/\(repository)/releases/tag/\(tag)")
  }

  static func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    configuration.timeoutIntervalForResource = 20
    let session = URLSession(
      configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    return try await session.data(for: request)
  }
}

@MainActor final class ReleaseUpdates: ObservableObject {
  enum Status: Equatable {
    case idle, checking, current
    case failed(String)
  }
  private struct Release: Decodable {
    let tag_name: String
    let draft: Bool
    let prerelease: Bool

    var version: ReleaseVersion? {
      guard !draft, let version = ReleaseVersion(tag_name),
        prerelease == (version.beta != nil) else { return nil }
      return version
    }
  }
  typealias Fetch = @MainActor (URLRequest) async throws -> (Data, URLResponse)

  let version: String
  let source: ReleaseSource?
  private let defaults: UserDefaults
  private let key: String
  private let fetch: Fetch
  private var timer: Timer?
  private var automaticTask: Task<Void, Never>?
  @Published private(set) var automatic: Bool
  @Published private(set) var status = Status.idle
  @Published private(set) var available: String?

  init(
    defaults: UserDefaults,
    repository: String? = Bundle.main.object(forInfoDictionaryKey: "HanasouReleaseRepository")
      as? String,
    version: String? = nil,
    fetch: @escaping Fetch = ReleaseSource.fetch
  ) {
    self.defaults = defaults
    self.version = version.flatMap { ReleaseVersion($0)?.label } ?? AppIdentity.displayVersion
    self.fetch = fetch
    source = ReleaseSource(repository, version: version ?? AppIdentity.releaseTag)
    key = "updates." + (source?.repository ?? "unconfigured")
    // Decide once before onboarding writes a checkpoint. An existing install
    // without an explicit preference keeps the previous off-by-default behavior.
    let preference = key + ".automatic"
    if source != nil && defaults.object(forKey: preference) == nil {
      let fresh = defaults.object(forKey: SetupProgress.key) == nil && SetupProgress.shouldOpen(defaults)
        && defaults.object(forKey: key + ".attempt") == nil
      defaults.set(fresh, forKey: preference)
    }
    automatic = source != nil && defaults.bool(forKey: preference)
    if let tag = defaults.string(forKey: key + ".tag"), source?.newerRelease(tag) != nil {
      available = tag
    }
  }

  deinit { timer?.invalidate() }

  func setAutomatic(_ enabled: Bool) {
    guard source != nil else { return }
    automatic = enabled
    defaults.set(enabled, forKey: key + ".automatic")
    if !enabled { automaticTask?.cancel() }
    schedule()
  }

  // A manual check also postpones the next background request.
  func schedule() {
    timer?.invalidate()
    guard automatic, status != .checking else { return }
    let last = defaults.object(forKey: key + ".attempt") as? Date
    let day: TimeInterval = 24 * 60 * 60
    let delay = min(day, max(0, last?.addingTimeInterval(day).timeIntervalSinceNow ?? 0))
    timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.automatic else { return }
        self.automaticTask = Task(priority: .background) { await self.check(manual: false) }
      }
    }
  }

  func check(manual: Bool = true) async {
    guard let source, status != .checking, manual || automatic, !Task.isCancelled else { return }
    timer?.invalidate()
    status = .checking
    defaults.set(Date(), forKey: key + ".attempt")
    defer { schedule() }
    var message = ui("Couldn’t check for updates. Try again later.")
    do {
      let tag = try await latestTag(from: source)
      try Task.checkCancellation()
      defaults.set(tag, forKey: key + ".tag")
      available = source.newerRelease(tag) == nil ? nil : tag
      status = available == nil && manual ? .current : .idle
    } catch {
      if let failure = error as? CheckError {
        switch failure {
        case .missing: message = ui("No public release found.")
        case .limited: message = ui("GitHub is limiting requests. Try again later.")
        }
      } else if (error as? URLError)?.code == .notConnectedToInternet {
        message = ui("You’re offline. Check your connection and try again.")
      }
      status = manual && !Task.isCancelled ? .failed(message) : .idle
    }
  }

  private enum CheckError: Error { case missing, limited }

  private func latestTag(from source: ReleaseSource) async throws -> String {
    var best: (version: ReleaseVersion, tag: String)?
    let decoder = JSONDecoder()
    // Rebuild pagination URLs locally. Never follow a URL supplied in a header.
    for page in 1...10 {
      try Task.checkCancellation()
      let (data, response) = try await fetch(source.request(page: page))
      try Task.checkCancellation()
      guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
      switch http.statusCode {
      case 200: break
      case 404: throw CheckError.missing
      case 403, 429: throw CheckError.limited
      default: throw URLError(.badServerResponse)
      }
      if source.installed.beta == nil {
        let release = try decoder.decode(Release.self, from: data)
        guard !release.prerelease, release.version != nil else { throw URLError(.cannotParseResponse) }
        return release.tag_name
      }

      // GitHub's publication order can differ from version order.
      let releases = try decoder.decode([Release].self, from: data)
      for release in releases {
        guard let version = release.version else { continue }
        if let best, best.version >= version { continue }
        best = (version, release.tag_name)
      }
      if http.value(forHTTPHeaderField: "Link")?.contains("rel=\"next\"") != true {
        guard let best else { throw CheckError.missing }
        return best.tag
      }
    }
    // Don't replace a cached result with an incomplete scan.
    throw URLError(.badServerResponse)
  }

  var availableLabel: String? {
    guard let tag = available, let release = ReleaseVersion(tag) else { return nil }
    return ui("Version %@ available", release.label)
  }

  func openRelease() {
    if let tag = available, let url = source?.newerRelease(tag) { NSWorkspace.shared.open(url) }
  }
}

struct UpdateSettings: View {
  @ObservedObject var updates: ReleaseUpdates

  var body: some View {
    Section(ui("Updates")) {
      if updates.source != nil {
        Toggle(
          ui("Automatically check for updates"),
          isOn: Binding(
            get: { updates.automatic }, set: { updates.setAutomatic($0) }))
      }
      HStack {
        Text(ui("Version ") + updates.version)
        Spacer()
        if updates.source != nil {
          switch updates.status {
          case .checking: ProgressView().controlSize(.small)
          case .current: Text(ui("Up to date")).foregroundStyle(.secondary)
          default: EmptyView()
          }
          Button(ui("Check for Updates")) { Task { await updates.check() } }
            .disabled(updates.status == .checking)
        }
      }
      if let label = updates.availableLabel {
        HStack {
          Text(label)
          Spacer()
          Button(ui("View Update")) { updates.openRelease() }
        }
      }
      if case .failed(let message) = updates.status {
        Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}
