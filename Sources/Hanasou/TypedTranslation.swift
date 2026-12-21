import AppKit

extension Controller {
  @MainActor private func showDraftConfiguration(_ message: String) {
    draftPopup.needsConfiguration(message) { [weak self] in
      self?.reconnectProvider(returnToDraft: true)
    }
  }

  @MainActor func reconnectProvider(returnToDraft: Bool) {
    guard p.sheet == nil, setupWindow == nil, !p.working else { return }
    guard p.o.missingCredentials != nil else {
      if returnToDraft { draftPopup.clearConfigurationHint() }
      return
    }
    let wasVisible = window?.isVisible == true
    p.page = .translation
    p.translationPage = .provider
    settings()
    window?.toolbar?.selectedItemIdentifier = Page.translation.toolbarID
    p.afterProviderDismissal = { [weak self] in
      guard let self else { return }
      if !wasVisible { window?.orderOut(nil) }
      guard returnToDraft, !panel.interactive else { return }
      toggleDraft(showVoiceResult: false)
      if panel.interactive, let message = p.o.reconnectTitle {
        showDraftConfiguration(message)
      }
    }
    p.configureProvider()
  }

  // Snapshot the preset, language pair, provider and copy preference together.
  // Only the popup still owning this request can publish a result.
  @MainActor func submitTyped(
    _ text: String, board: NSPasteboard = .general,
    keychain: CloudKeychain = .shared,
    canFallback: @escaping Translation.FallbackProbe = LocalAPI.probe.canTranslate,
    local: @escaping Translation.LocalRequest = Ollama.measured,
    remote: @escaping (URLRequest) async throws -> WorkersAI.Completion = WorkersAI.complete
  ) {
    guard !p.working, let id = draftPopup.beginRequest() else { return }
    let options = p.o
    if let message = options.reconnectTitle {
      showDraftConfiguration(message)
      return
    }
    let grant = p.collection.permit
    draftPopup.request = Task { @MainActor [weak self] in
      guard let self else { return }
      var fallback: CloudInterruption?
      do {
        let receipt = try await Translation.request(
          text, options, origin: .typed,
          keychain: keychain, pause: nil, health: p.health,
          onCloud: { self.draftPopup.fallingBack(id, provider: $0.providerName) },
          canFallback: canFallback,
          onFallback: { issue in
            fallback = issue
            self.draftPopup.fallingBack(id)
          }, local: local, remote: remote)
        guard !Task.isCancelled, draftPopup.owns(id) else { return }
        var phrase = receipt.phrase
        phrase.typed = true
        phrase.presetName = options.presets.current.name
        phrase.inputLanguage = options.source
        p.remember(phrase)
        if let grant, p.collection.allowed(grant) {
          p.collection.collectTyped(receipt.example(phrase, options: options), grant: grant)
        }
        let copied = ResultDelivery(options: options).deliver(
          phrase.output, current: p.o, board: board)
        draftPopup.complete(phrase, options: p.o, copied: copied, fallback: fallback != nil)
      } catch {
        guard !Task.isCancelled, draftPopup.owns(id) else { return }
        draftPopup.fail(error.localizedDescription)
      }
    }
  }
}
