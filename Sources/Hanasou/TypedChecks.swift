import AppKit

extension Controller {
  @MainActor func checkTyped(live: Bool) async throws {
    let board = NSPasteboard.withUniqueName()
    let before = NSPasteboard.general.changeCount
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let collection = p.collection
    precondition(p.defaults !== UserDefaults.standard && !collection.enabled)
    let folder = collection.store.directory
    precondition(
      folder.deletingLastPathComponent().standardizedFileURL.path
        == FileManager.default.temporaryDirectory.path)
    defer { try? FileManager.default.removeItem(at: folder) }
    let popup = draftPopup
    installOverlayWorkflow()
    defer {
      popup.hide()
      board.releaseGlobally()
      p.defaults.removePersistentDomain(forName: workflowSuite)
    }
    let root = CloudKeychain(service: "com.devaja.hanasou.test." + UUID().uuidString)
    try root.save(CloudCredentials(account: String(repeating: "a", count: 32), token: "fictional"))
    defer { try? root.remove() }
    let surface = popup.editorSurface
    let picker = surface.subviews.compactMap { $0 as? NSPopUpButton }.first!
    func snapshot(_ name: String) {
      guard let dir = ProcessInfo.processInfo.environment["HANASOU_POPUP_PREVIEW"] else { return }
      popup.panel.displayIfNeeded()
      let rep = surface.bitmapImageRepForCachingDisplay(in: surface.bounds)!
      surface.cacheDisplay(in: surface.bounds, to: rep)
      try! rep.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }
    func replace(_ text: String) {
      popup.editor.insertText(
        text, replacementRange: NSRange(location: 0, length: popup.editor.string.utf16.count))
    }
    func enter() {
      let event = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: popup.panel.windowNumber, context: nil, characters: "\r",
        charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
      popup.editor.keyDown(with: event)
    }
    var localCalls = 0
    var remoteCalls = 0
    var failure = false
    var fallback = false
    var resumed: CheckedContinuation<Void, Never>?
    p.o.save = true
    p.o.autoCopy = false
    p.o.provider = .ollama
    popup.onSubmit = { [unowned self] text in
      submitTyped(
        text, board: board, keychain: root, canFallback: { _ in true },
        local: { input, o, system in
          localCalls += 1
          precondition(system == o.fill(o.prompt))
          precondition(!system.contains(TranscriptOrigin.automatic.instruction))
          if input == "Later" { await withCheckedContinuation { resumed = $0 } }
          if failure { throw Failure.message("Model unavailable. Try again.") }
          let phrase = Phrase(
            source: input, output: o.target == "Japanese" ? "こんにちは" : "Hello", language: o.target)
          return (phrase, "Raw " + phrase.output, [:], "fixture", o.model)
        },
        remote: { request in
          remoteCalls += 1
          let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
          let messages = body["messages"] as! [[String: Any]]
          precondition(messages[0]["content"] as? String == self.p.o.fill(self.p.o.prompt))
          if fallback { throw CloudInterruption.timeout }
          return WorkersAI.Completion(text: "Good morning", model: "fictional-model")
        })
    }
    toggleDraft()
    precondition(!ready && popup.panel.isVisible)
    replace("  \n")
    enter()
    precondition(popup.request == nil && p.history.isEmpty)
    replace("Halo")
    enter()
    let first = popup.request!
    enter()
    precondition(!picker.isEnabled && !popup.editor.isEditable)
    snapshot("pending")
    await first.value
    precondition(localCalls == 1 && p.history.count == 1 && board.string(forType: .string) == nil)
    let original = p.history[0]
    precondition(
      original.typed == true && original.voiceSeconds == nil
        && original.presetName == PromptPreset.casual.name)
    precondition(original.roman.count > 0 && popup.displayedID == original.id)
    snapshot("typed")
    enter()
    precondition(popup.request == nil && p.history.count == 1)
    popup.copyTranslation(to: board)
    precondition(board.string(forType: .string) == original.output)
    picker.selectItem(at: picker.indexOfItem(withRepresentedObject: PromptPreset.formal.id))
    popup.selectPreset()
    precondition(p.o.target == "English" && popup.displayed == nil && popup.editor.string == "Halo")
    p.o.autoCopy = true
    p.o.provider = .cloudflare
    p.o.cloudConfigured = false
    replace("Coba")
    enter()
    await popup.request?.value
    precondition(remoteCalls == 0 && localCalls == 1 && p.history.count == 1)
    precondition(popup.editor.isEditable && popup.editor.string == "Coba")
    precondition(board.string(forType: .string) == original.output)
    snapshot("forgotten")
    p.providerStore = root
    let buttons = surface.subviews.compactMap { $0 as? NSButton }
    for save in [false, true] {
      guard let configure = buttons.first(where: { $0.title == "Configure…" && !$0.isHidden }) else {
        preconditionFailure("Missing Configure action")
      }
      configure.performClick(nil)
      for _ in 0..<60 where window?.attachedSheet == nil {
        try await Task.sleep(nanoseconds: 25_000_000)
      }
      precondition(p.sheet == .cloud && window?.attachedSheet != nil && !panel.interactive)
      precondition(p.page == .translation && p.translationPage == .provider)
      try await Task.sleep(nanoseconds: 300_000_000)
      if save { p.o.cloudConfigured = true }
      p.sheet = nil
      for _ in 0..<60 where !panel.interactive {
        try await Task.sleep(nanoseconds: 25_000_000)
      }
      precondition(panel.interactive && popup.editor.string == "Coba" && popup.editor.isEditable)
      precondition(buttons.contains { $0.title == (save ? "Translate" : "Configure…") && !$0.isHidden })
      precondition(remoteCalls == 0 && localCalls == 1 && p.history.count == 1)
      precondition(board.string(forType: .string) == original.output)
    }
    print("Passed direct Configure, cancel, simulated save, draft restoration and no automatic retry")
    collection.setEnabled(true)
    let previous = await collection.existing(original.id, grant: collection.permit)
    precondition(previous == nil)
    replace("Selamat pagi")
    enter()
    await popup.request?.value
    precondition(remoteCalls == 1 && localCalls == 1 && p.history.count == 2)
    precondition(board.string(forType: .string) == "Good morning")
    precondition(Preferences(defaults: p.defaults).history.first?.typed == true)
    snapshot("english")
    let cloud = p.history[0]
    let recent = await collection.existing(cloud.id, grant: collection.permit)
    let beforeReview = try await collection.saved(cloud.id)
    precondition(beforeReview == nil && recent?.isTyped == true && recent?.whisper == nil)
    precondition(recent?.translation?.source?.reportedModel == "fictional-model")
    precondition(recent?.translation?.source?.cleanupApplied == false)
    precondition(recent?.translation?.provider == .cloudflare && recent?.quality == .unverified)
    p.o.fallbackEnabled = true
    fallback = true
    replace("Coba")
    enter()
    await popup.request?.value
    precondition(remoteCalls == 2 && localCalls == 2 && p.history.count == 3)
    precondition(board.string(forType: .string) == "Hello")
    let backup = await collection.existing(p.history[0].id, grant: collection.permit)
    precondition(backup?.translation?.source?.fallbackFrom == .cloudflare)
    precondition(
      backup?.translation?.digest == "fixture" && backup?.translation?.raw == "Raw Hello")
    p.o.provider = .ollama
    failure = true
    replace("Coba lagi")
    enter()
    await popup.request?.value
    precondition(popup.editor.isEditable && popup.displayed == nil && p.history.count == 3)
    snapshot("failure")
    failure = false
    replace("Later")
    enter()
    let late = popup.request!
    for _ in 0..<100 where resumed == nil { await Task.yield() }
    precondition(resumed != nil)
    popup.hide()
    toggleDraft()
    precondition(popup.editor.string == "Later")
    replace("Sekarang")
    enter()
    await popup.request?.value
    let changed = board.changeCount
    resumed?.resume()
    await late.value
    precondition(
      p.history.count == 4 && popup.displayed?.source == "Sekarang" && board.changeCount == changed)
    p.deletePhrase(p.history[0].id)
    precondition(!popup.panel.isVisible && popup.displayed == nil)
    toggleDraft()
    replace("Halo")
    enter()
    popup.finish()
    precondition(popup.request == nil && popup.editor.isEditable && popup.editor.string == "Halo")
    popup.newInput()
    precondition(popup.editor.string.isEmpty)
    popup.hide()
    try await checkTypedReview(cloud)
    precondition(localCalls == 5 && remoteCalls == 2)
    resumed = nil
    toggleDraft()
    replace("Later")
    enter()
    let pending = popup.request!
    for _ in 0..<100 where resumed == nil { await Task.yield() }
    precondition(resumed != nil)
    collection.setEnabled(false)
    collection.setEnabled(true)
    resumed?.resume()
    await pending.value
    let revoked = await collection.existing(p.history[0].id, grant: collection.permit)
    precondition(revoked == nil && p.history[0].source == "Later")
    popup.hide()
    collection.setEnabled(false)
    await collection.settle()
    if live {
      p.o.presets.select(PromptPreset.casual.id)
      p.o.autoCopy = false
      popup.onSubmit = { [unowned self] in submitTyped($0, board: board) }
      toggleDraft()
      replace("Halo, apakah suara saya terdengar jelas?")
      enter()
      await popup.request?.value
      guard let phrase = popup.displayed, phrase.typed == true, !phrase.output.isEmpty,
        !phrase.roman.isEmpty
      else { throw Failure.translation }
      snapshot("local")
      print("Passed typed local Ollama translation and romaji")
    }
    popup.hide()
    precondition(
      NSPasteboard.general.changeCount == before
        && NSWorkspace.shared.frontmostApplication?.processIdentifier == front)
    print(
      "Passed typed submission, duplicate prevention, presets, local and simulated cloud routing, fallback, History, copying, failure, cancellation and late responses"
    )
  }

  @MainActor private func checkTypedReview(_ cloud: Phrase) async throws {
    let collection = p.collection
    p.reviewHistory?(cloud)
    for _ in 0..<200 where review.draft == nil { try await Task.sleep(nanoseconds: 10_000_000) }
    guard let draft = review.draft else { throw Failure.message("Missing typed review") }
    precondition(draft.translationExpanded)
    precondition(draft.labelTranslation && !draft.labelSpeech && draft.clip == nil)
    draft.verified = true
    draft.source = "Selamat pagi!"
    precondition(!draft.verified && draft.translationCaption == "Unchecked")
    precondition(
      draft.translationNote == "You edited the original text. The translation may no longer match.")
    draft.verified = true
    precondition(draft.translationNote == nil)
    draft.output = "Good morning!"
    precondition(!draft.verified)
    draft.verified = true
    review.submit()
    for _ in 0..<200 where p.working { try await Task.sleep(nanoseconds: 10_000_000) }
    guard let row = try await collection.saved(cloud.id) else { throw Failure.translation }
    precondition(row.speechStatus(nil) == nil && row.translationStatus == .corrected)
    precondition(row.isTyped && row.quality == .corrected && row.imperfectCandidate == nil)
    precondition(row.transcript == draft.source && row.translation?.input == cloud.source)
    precondition(
      row.translation?.text == draft.output && row.translation?.displayed == cloud.output)
    let audio = try await collection.audio(cloud.id)
    precondition(audio == nil && row.speech == .unreviewed)
    p.deletePhrase(cloud.id)
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let speech = try await collection.export(.speech, use: .training, to: root)
    let pairs = try await collection.export(.translation, use: .training, to: root)
    precondition(
      speech.written == 0 && pairs.written == 1 && pairs.imperfect == 0)
    let files = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
    precondition(files.count == 1)
    let json = try Data(contentsOf: files[0].appendingPathComponent("metadata.json"))
    let metadata = try JSONDecoder().decode(TranslationManifest.self, from: json)
    precondition(metadata.version == 2 && metadata.translations.inputMethods == ["typed": 1])
    precondition(metadata.examples[cloud.id.uuidString]?.inputMethod == "typed")
    let data = try Data(contentsOf: files[0].appendingPathComponent("translation.jsonl"))
    guard let id = p.defaults.string(forKey: LocalCollection.contributorKey) else {
      throw Failure.message("Missing local contributor ID")
    }
    for bytes in [json, data] {
      let text = String(decoding: bytes, as: UTF8.self)
      precondition(!text.contains(id) && !text.contains("contributorID"))
    }
    let line = try JSONDecoder().decode(DatasetLine.self, from: data)
    precondition(line.input == draft.source && line.output == draft.output)
    print("Passed typed review, correction, retention, attribution and translation-only export")
  }
}
