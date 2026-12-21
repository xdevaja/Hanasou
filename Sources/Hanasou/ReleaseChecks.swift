import AppKit

@MainActor func checkReleaseUpdates(
  _ defaults: UserDefaults, controller: Controller
) async -> ReleaseUpdates {
  precondition(defaults !== UserDefaults.standard)
  let repository = "fixture/hanasou"
  let beta = ReleaseVersion("v1.0.0-beta.1")!
  precondition(beta.label == "1.0 Beta 1" && beta == ReleaseVersion("1.0-beta.1"))
  precondition(beta < ReleaseVersion("1.0.0-beta.2")!)
  precondition(ReleaseVersion("1.0-beta.2")! < ReleaseVersion("1.0-beta.10")!)
  precondition(ReleaseVersion("1.0-beta.10")! < ReleaseVersion("1.0")!)
  precondition(ReleaseVersion("1.0")! < ReleaseVersion("1.0.1-beta.1")!)
  precondition(ReleaseVersion("1.0.1")!.label == "1.0.1")
  for invalid in ["1.0-beta.0", "1.0-beta.01", "1.0-beta.", "1.0-beta.2-beta.3", "1.0-beta.1/x"] {
    precondition(ReleaseVersion(invalid) == nil)
  }
  let preview = ReleaseSource(repository, version: "1.0.0-beta.1")!
  precondition(preview.newerRelease("v1.0.0") != nil)
  precondition(preview.newerRelease("v1.1.0-beta.2") != nil)
  precondition(preview.newerRelease("v1.0.0-beta.1") == nil)
  precondition(ReleaseSource(repository, version: "1.1-beta.1")!.newerRelease("v1.0.1") == nil)
  let source = ReleaseSource(repository, version: "1.9")!
  for tag in ["v1.10.0-beta.1", "v1.9.0", "1.8.9", "v1.10.0-beta", "v2", "2..0", "2.0/other", "2.0?x", "2.0.0.0"] {
    precondition(source.newerRelease(tag) == nil)
  }
  precondition(
    source.newerRelease("v1.10.0")?.absoluteString
      == "https://github.com/fixture/hanasou/releases/tag/v1.10.0")
  precondition(source.newerRelease("1.9.1") != nil)
  for invalid in ["", "../repo", "x/y/z", "x/y?q", "user/"] {
    precondition(ReleaseSource(invalid, version: "1.0") == nil)
  }
  let disabled = ReleaseUpdates(defaults: defaults, repository: nil, version: "1.0") { _ in
    preconditionFailure("Unconfigured update request")
  }
  disabled.setAutomatic(true)
  await disabled.check()
  precondition(!disabled.automatic && disabled.status == .idle)

  var calls = 0
  var code = 200
  var body = #"{"tag_name":"v1.0.0","draft":false,"prerelease":false}"#
  let fetch: ReleaseUpdates.Fetch = { request in
    precondition(
      request.url?.absoluteString == "https://api.github.com/repos/fixture/hanasou/releases/latest")
    precondition(request.httpMethod == "GET" && request.httpBody == nil)
    precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
    calls += 1
    if code == 0 { throw URLError(.notConnectedToInternet) }
    return (
      Data(body.utf8),
      HTTPURLResponse(
        url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
    )
  }
  func fixture(_ version: String = "1.0") -> ReleaseUpdates {
    ReleaseUpdates(defaults: defaults, repository: repository, version: version, fetch: fetch)
  }

  let updates = fixture()
  controller.observeReleases(updates)
  defer { controller.observeReleases(controller.p.updates) }
  let menu = controller.statusMenu.items.first { $0.title == "Update Available…" }!
  updates.schedule()
  await updates.check(manual: false)
  precondition(calls == 0 && !updates.automatic && menu.isHidden)
  await updates.check()
  precondition(calls == 1 && updates.status == .current && menu.isHidden)
  updates.setAutomatic(true)
  precondition(fixture().automatic)
  try? await Task.sleep(nanoseconds: 80_000_000)
  precondition(calls == 1)
  defaults.set(Date().addingTimeInterval(-86500), forKey: "updates." + repository + ".attempt")
  body =
    #"{"tag_name":"v1.1.0","draft":false,"prerelease":false,"html_url":"https://example.invalid"}"#
  updates.schedule()
  for _ in 0..<50 where updates.available == nil { try? await Task.sleep(nanoseconds: 20_000_000) }
  precondition(calls == 2 && updates.available == "v1.1.0" && !menu.isHidden)
  precondition(fixture().available == "v1.1.0" && fixture("1.1").available == nil)
  code = 0
  await updates.check(manual: false)
  precondition(updates.status == .idle && !menu.isHidden)
  updates.setAutomatic(false)
  for errorCode in [0, 404, 429, 503, 302] {
    code = errorCode
    await updates.check()
    guard case .failed = updates.status else { preconditionFailure("Missing manual failure") }
    precondition(updates.available == "v1.1.0")
  }
  code = 200
  for invalid in [
    "bad data", #"{"tag_name":"v3.0","draft":true,"prerelease":false}"#,
    #"{"tag_name":"v3.0","draft":false,"prerelease":true}"#,
    #"{"tag_name":"v3.0-beta","draft":false,"prerelease":false}"#,
  ] {
    body = invalid
    await updates.check()
    precondition(updates.available == "v1.1.0")
  }
  body = #"{"tag_name":"v0.9","draft":false,"prerelease":false}"#
  await updates.check()
  precondition(updates.status == .current && menu.isHidden)
  body = #"{"tag_name":"v1.1.0","draft":false,"prerelease":false}"#
  await updates.check()
  precondition(updates.available == "v1.1.0" && !menu.isHidden && !fixture().automatic)
  let previewUpdates = await checkBetaUpdates()
  controller.observeReleases(previewUpdates)
  precondition(!menu.isHidden)
  print("Passed stable and beta releases, fresh and existing preferences, pagination, offline cache and status menu")
  return previewUpdates
}

@MainActor private func checkBetaUpdates() async -> ReleaseUpdates {
  let suite = "com.devaja.hanasou.updates." + UUID().uuidString
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let repository = "fixture/hanasou"
  let version = "1.0.0-beta.1"
  let prefix = "updates." + repository
  let first = """
    [
      {"tag_name":"v2.0","draft":true,"prerelease":false},
      {"tag_name":"v3.0","draft":false,"prerelease":true},
      {"tag_name":"v4.0-beta.3","draft":false,"prerelease":false},
      {"tag_name":"bad/tag","draft":false,"prerelease":false},
      {"tag_name":"v1.0-beta.2","draft":false,"prerelease":true}
    ]
    """
  let second = """
    [
      {"tag_name":"v1.0.0-beta.10","draft":false,"prerelease":true,"html_url":"https://example.invalid"},
      {"tag_name":"v1.0-beta.3","draft":false,"prerelease":true},
      {"tag_name":"v0.9.1","draft":false,"prerelease":false}
    ]
    """
  var pages = [first, second]
  var requests = 0
  let fetch: ReleaseUpdates.Fetch = { request in
    let page = requests + 1
    precondition(request.url?.absoluteString ==
      "https://api.github.com/repos/fixture/hanasou/releases?per_page=100&page=\(page)")
    precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
    requests += 1
    let headers = page < pages.count ? ["Link": #"<https://example.invalid>; rel="next""#] : [:]
    let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: headers)!
    return (Data(pages[page - 1].utf8), response)
  }
  func fixture(_ tag: String) -> ReleaseUpdates {
    ReleaseUpdates(defaults: defaults, repository: repository, version: tag, fetch: fetch)
  }

  let updates = fixture(version)
  precondition(updates.automatic && requests == 0)
  defaults.set(true, forKey: "hasOpenedSettings")
  precondition(fixture(version).automatic)
  await updates.check()
  precondition(requests == 2 && updates.available == "v1.0.0-beta.10")
  precondition(updates.availableLabel == "Version 1.0 Beta 10 available")
  precondition(fixture(version).available == updates.available)
  precondition(fixture("1.0").available == nil)
  precondition(updates.source?.newerRelease(updates.available!)?.absoluteString ==
    "https://github.com/fixture/hanasou/releases/tag/v1.0.0-beta.10")
  updates.setAutomatic(false)
  precondition(!fixture(version).automatic)
  defaults.removeObject(forKey: prefix + ".automatic")
  defaults.removeObject(forKey: prefix + ".attempt")
  precondition(!fixture(version).automatic)

  for invalid in [["[]"], ["not JSON"], [first, "invalid page"]] {
    requests = 0
    pages = invalid
    await updates.check()
    guard case .failed = updates.status else { preconditionFailure("Incomplete beta result") }
    precondition(updates.available == "v1.0.0-beta.10")
  }
  requests = 0
  pages = [second, #"[{"tag_name":"v1.0.0","draft":false,"prerelease":false}]"#]
  await updates.check()
  precondition(updates.available == "v1.0.0" && fixture("1.0").available == nil)
  requests = 0
  pages = [first]
  let current = fixture("1.0.0-beta.2")
  await current.check()
  precondition(current.status == .current && current.available == nil)

  requests = 0
  let preview = ReleaseUpdates(defaults: defaults, repository: repository, version: version, fetch: fetch)
  await preview.check()
  precondition(preview.available == "v1.0-beta.2")
  return preview
}
