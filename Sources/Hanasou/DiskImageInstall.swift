import AppKit

enum DiskImageInstall {
  // Match the root of an actual mounted DMG, not every app under /Volumes.
  static func isDiskImage(_ bundle: URL) -> Bool {
    var source = bundle.resolvingSymlinksInPath()
    if source.pathComponents.contains("AppTranslocation") {
      // A translocated read-only mount can expose the original bundle as its source.
      var info = statfs()
      guard statfs(source.path, &info) == 0 else { return false }
      let original = withUnsafeBytes(of: &info.f_mntfromname) {
        String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
      }
      guard original.hasPrefix("/"), original.hasSuffix("/" + source.lastPathComponent) else { return false }
      source = URL(fileURLWithPath: original).resolvingSymlinksInPath()
    }
    let root = source.deletingLastPathComponent()
    guard let volume = try? source.resourceValues(forKeys: [.volumeURLKey]).volume,
      root.path == volume.resolvingSymlinksInPath().path, root.path != "/" else { return false }

    let command = Process()
    let output = Pipe()
    command.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
    command.arguments = ["info", "-plist"]
    command.standardOutput = output
    command.standardError = FileHandle.nullDevice
    do { try command.run() } catch { return false }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    command.waitUntilExit()
    guard command.terminationStatus == 0,
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
      let images = plist["images"] as? [[String: Any]] else { return false }
    return images.contains { image in
      guard let path = image["image-path"] as? String, path.lowercased().hasSuffix(".dmg"),
        let entities = image["system-entities"] as? [[String: Any]] else { return false }
      return entities.contains { $0["mount-point"] as? String == root.path }
    }
  }

  enum InstallError: Error { case occupied, wrongApplication }

  static func copy(_ source: URL, into folder: URL) throws -> URL {
    let files = FileManager.default
    let destination = folder.appendingPathComponent("Hanasou!.app", isDirectory: true)
    guard !files.fileExists(atPath: destination.path) else { throw InstallError.occupied }
    // Stage on the destination volume. Publish only a complete copy, without
    // replacing even a symlink or a bundle that appeared during the copy.
    let scratch = try files.url(
      for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
    defer { try? files.removeItem(at: scratch) }
    let staged = scratch.appendingPathComponent(destination.lastPathComponent)
    try files.copyItem(at: source, to: staged)
    guard renamex_np(staged.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
      let code = errno
      if code == EEXIST { throw InstallError.occupied }
      throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
    return destination
  }

  @MainActor static func launch(_ destination: URL) async throws {
    let config = NSWorkspace.OpenConfiguration()
    // The disk image process is still running with the same bundle identifier.
    config.createsNewApplicationInstance = true
    let opened = try await NSWorkspace.shared.openApplication(at: destination, configuration: config)
    guard opened.bundleURL?.resolvingSymlinksInPath().path == destination.resolvingSymlinksInPath().path
    else { throw InstallError.wrongApplication }
  }

}

// NSAlert aligns the icon and text to the leading edge on newer systems.
// Keep the approved centered layout while using a native default button.
@MainActor final class InstallPrompt: NSPanel {
  let action = NSButton(title: ui("Move to Applications"), target: nil, action: nil)

  init() {
    super.init(contentRect: NSRect(x: 0, y: 0, width: 294, height: 280),
      styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
    title = ui("Move Hanasou! to Applications?")
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    isMovableByWindowBackground = true
    isReleasedWhenClosed = false
    let icon = NSImageView(image: NSApp.applicationIconImage)
    icon.imageScaling = .scaleProportionallyUpOrDown
    icon.setAccessibilityElement(false)
    let heading = NSTextField(wrappingLabelWithString: title)
    heading.font = .systemFont(ofSize: 15, weight: .bold)
    let detail = NSTextField(wrappingLabelWithString:
      ui("Move Hanasou! to the Applications folder so you can keep using it after you eject the disk image."))
    detail.font = .systemFont(ofSize: 13)
    for label in [heading, detail] {
      label.alignment = .center
      label.preferredMaxLayoutWidth = 246
      label.widthAnchor.constraint(equalToConstant: 246).isActive = true
    }
    action.bezelStyle = .push
    action.controlSize = .large
    action.keyEquivalent = "\r"
    action.bezelColor = .systemBlue
    action.target = self
    action.action = #selector(acceptMove)
    let stack = NSStackView(views: [icon, heading, detail, action])
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 8
    stack.setCustomSpacing(20, after: detail)
    stack.edgeInsets = NSEdgeInsets(top: 19, left: 19, bottom: 19, right: 19)
    NSLayoutConstraint.activate([
      icon.widthAnchor.constraint(equalToConstant: 76),
      icon.heightAnchor.constraint(equalToConstant: 76),
      action.widthAnchor.constraint(equalToConstant: 256),
    ])
    setContentSize(stack.fittingSize)
    contentView = stack
    center()
  }

  @objc private func acceptMove() { NSApp.stopModal(withCode: .OK) }
  override func cancelOperation(_ sender: Any?) { NSApp.stopModal(withCode: .cancel) }

  func confirm() -> Bool {
    defer { orderOut(nil) }
    return NSApp.runModal(for: self) == .OK
  }
}

// This delegate runs instead of Controller. No setup, preferences migration,
// menu item, shortcuts or speech model loading in the disk image process.
final class InstallDelegate: NSObject, NSApplicationDelegate {
  @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
    Task { @MainActor in
      defer { NSApp.terminate(nil) }
      NSApp.activate(ignoringOtherApps: true)
      guard InstallPrompt().confirm() else { return }
      let destination: URL
      do {
        destination = try DiskImageInstall.copy(Bundle.main.bundleURL, into: URL(fileURLWithPath: "/Applications"))
      } catch DiskImageInstall.InstallError.occupied {
        explain(ui("Hanasou! already exists in Applications."),
          ui("The existing app was left unchanged. Open it from Applications or use Finder to update it."))
        return
      } catch {
        explain(ui("Couldn’t copy Hanasou!"),
          ui("Drag Hanasou! to Applications in Finder, then open it from there."))
        return
      }
      do {
        try await DiskImageInstall.launch(destination)
      } catch {
        explain(ui("Hanasou! was copied to Applications."), ui("Open Hanasou! from Applications to continue."))
      }
    }
  }

  @MainActor private func explain(_ title: String, _ detail: String) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    alert.addButton(withTitle: ui("OK"))
    alert.runModal()
  }
}
