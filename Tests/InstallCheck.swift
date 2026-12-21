import AppKit

@main struct InstallCheck {
  @MainActor static func main() async throws {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let files = FileManager.default
    let bundle = Bundle.main.bundleURL
    // Only the disposable fixture uses this entry point.
    guard CommandLine.arguments.count == 2 else {
      precondition(!DiskImageInstall.isDiskImage(bundle))
      try Data("launched".utf8).write(to: bundle.deletingLastPathComponent().appendingPathComponent("result"))
      return
    }

    let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    precondition(DiskImageInstall.isDiskImage(bundle), "Mounted image not detected")
    for language in [InterfaceLanguage.english, .indonesian] {
      InterfaceStrings.shared.language = language
      let prompt = InstallPrompt()
      precondition(prompt.action.title == (language == .english ? "Move to Applications" : "Pindahkan ke Applications"))
      precondition(prompt.title.contains("Hanasou!"))
      precondition(prompt.contentView?.subviews.compactMap { $0 as? NSButton }.count == 1)
      prompt.appearance = NSAppearance(named: language == .english ? .aqua : .darkAqua)
      prompt.alphaValue = 0
      let timer = Timer(timeInterval: 0.2, repeats: false) { _ in
        MainActor.assumeIsolated {
          precondition(NSApp.modalWindow === prompt)
          if let path = ProcessInfo.processInfo.environment["HANASOU_INSTALL_PREVIEW"],
            let view = prompt.contentView,
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let url = URL(fileURLWithPath: path).appendingPathComponent(language.rawValue + ".png")
            try! bitmap.representation(using: .png, properties: [:])!.write(to: url)
          }
          prompt.action.performClick(nil)
        }
      }
      RunLoop.main.add(timer, forMode: .modalPanel)
      precondition(prompt.confirm())
      let cancel = Timer(timeInterval: 0.1, repeats: false) { _ in
        MainActor.assumeIsolated { prompt.cancelOperation(nil) }
      }
      RunLoop.main.add(cancel, forMode: .modalPanel)
      precondition(!prompt.confirm())
    }

    let folder = root.appendingPathComponent("Applications", isDirectory: true)
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    let target = folder.appendingPathComponent("Hanasou!.app")
    let missing = root.appendingPathComponent("missing")
    do {
      _ = try DiskImageInstall.copy(missing, into: folder)
      fatalError("Copied missing source")
    } catch { precondition(!files.fileExists(atPath: target.path)) }
    try files.createSymbolicLink(at: target, withDestinationURL: missing)
    do {
      _ = try DiskImageInstall.copy(bundle, into: folder)
      fatalError("Replaced symlink")
    } catch DiskImageInstall.InstallError.occupied {}
    let link = try files.destinationOfSymbolicLink(atPath: target.path)
    precondition(link == missing.path)
    try files.removeItem(at: target)
    let installed = try DiskImageInstall.copy(bundle, into: folder)
    precondition(installed.path == target.path && !DiskImageInstall.isDiskImage(installed))
    do {
      _ = try DiskImageInstall.copy(bundle, into: folder)
      fatalError("Replaced existing install")
    } catch DiskImageInstall.InstallError.occupied {}
    try await DiskImageInstall.launch(installed)
    for _ in 0..<100 where !files.fileExists(atPath: folder.appendingPathComponent("result").path) {
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    let result = try String(contentsOf: folder.appendingPathComponent("result"), encoding: .utf8)
    precondition(result == "launched")
    print("Passed mounted DMG, localized single action, copy failure, symlink, collision and installed relaunch")
  }
}
