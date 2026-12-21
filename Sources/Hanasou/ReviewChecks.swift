import AppKit

extension Controller {
  @MainActor func checkReview(collecting: Bool) async throws {
    let collection = p.collection
    let store = collection.store
    precondition(
      p.defaults !== UserDefaults.standard
        && store.directory.deletingLastPathComponent().standardizedFileURL.path
          == FileManager.default.temporaryDirectory.path
    )
    precondition(!collection.enabled && collection.recordings.isEmpty)
    precondition(p.defaults.object(forKey: LocalCollection.contributorKey) == nil)
    defer { try? FileManager.default.removeItem(at: store.directory) }
    if collecting {
      collection.setEnabled(true)
    }
    let board = NSPasteboard.withUniqueName()
    let general = NSPasteboard.general.changeCount
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    defer {
      board.releaseGlobally()
      p.defaults.removePersistentDomain(forName: workflowSuite)
    }
    precondition(!p.o.reviewTranscript)
    func awaitDraft(_ step: ReviewDraft.Step, preview: String? = nil) async throws -> ReviewDraft {
      for _ in 0..<200 {
        if let item = review.draft, item.step == step {
          try await Task.sleep(nanoseconds: 100_000_000)
          let editor = item.first.editor
          guard let editor, let window = editor.window, window.isVisible,
            window.firstResponder === editor,
            let view = window.contentView
          else { throw Failure.message("Review editor missing focus") }
          if let folder = ProcessInfo.processInfo.environment["HANASOU_REVIEW_PREVIEW"],
            let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)
          {
            view.cacheDisplay(in: view.bounds, to: image)
            try image.representation(using: .png, properties: [:])?.write(
              to: URL(fileURLWithPath: folder).appendingPathComponent(
                preview ?? "review-\(step).png"))
          }
          return item
        }
        try await Task.sleep(nanoseconds: 10_000_000)
      }
      throw Failure.message("Review panel timed out")
    }

    p.o.save = true
    p.o.autoCopy = true
    let modes = [
      (false, false, false), (true, false, false), (true, true, false), (true, false, true),
    ]
    for (source, verify, cancel) in modes {
      if #available(macOS 26, *) { p.o.engine = verify ? .apple : .whisper }
      p.o.reviewTranscript = source
      let saved = Preferences(defaults: p.defaults).o
      precondition(saved.reviewTranscript == source)
      let count = p.history.count
      let expected = source ? "Halo" : "Helo"
      var calls = 0
      ResultDelivery.copy("untouched", to: board)
      let beforeDelivery = board.changeCount
      let attempt = RecordingSession(saved, grant: collection.permit)
      precondition(attempt.beginProcessing())
      attempt.transcribed("Helo")
      let work = Task { @MainActor in
        try await self.translateFinal(
          attempt, VoiceTiming("test"), audio: [Float](repeating: 0, count: 16000), board: board,
          local: { text, options, system in
            calls += 1
            precondition(
              text == expected && system == options.system(source ? .reviewed : .automatic))
            return (
              Phrase(source: text, output: "こんにちは", language: "Japanese"), "JA: こんにちは", [:],
              "test-digest", options.model
            )
          })
      }
      var first: NSWindow?
      if source {
        let item = try await awaitDraft(.transcript)
        first = item.first.editor?.window
        precondition(first === panel && panel.interactive && !panel.ignoresMouseEvents)
        precondition(self.item.button?.showsFallbackHighlight == true)
        toggleDraft(showVoiceResult: false)
        precondition(review.draft === item && panel.interactive)
        precondition(calls == 0 && item.audio.count == 16000 && item.source == "Helo")
        let buffer = item.replayBuffer()
        precondition(
          buffer?.frameLength == 16000 && buffer?.format.channelCount == 1
            && buffer?.format.sampleRate == 16000)
        item.source = "  "
        review.submit()
        precondition(review.draft === item)
        item.source = "Halo"
        precondition(!item.labelSpeech && item.match == .unknown)
        if cancel {
          item.first.editor?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        } else {
          item.first.editor?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
          guard review.draft !== item else { throw Failure.message("Return did not confirm") }
        }
      }
      do {
        try await work.value
        precondition(!cancel)
      } catch is CancellationError {
        attempt.cancel()
        let cancelled = try store.load(attempt.id)
        precondition(cancelled == nil)
        precondition(cancel && p.history.count == count && board.changeCount == beforeDelivery)
        precondition(board.string(forType: .string) == "untouched" && calls == (source ? 0 : 1))
        continue
      }
      let q = p.history[0]
      let durable = try store.load(q.id)
      precondition(durable == nil)
      let record = await collection.existing(q.id, grant: collection.permit)
      if collecting {
        guard let record, let translation = record.translation else {
          throw Failure.message("No collected pair")
        }
        precondition(record.original == "Helo" && record.transcript == expected)
        precondition(record.speech == (source ? .corrected : .unreviewed))
        precondition(
          translation.input == expected && translation.message == saved.message(expected))
        precondition(
          translation.raw == "JA: こんにちは" && translation.displayed == "こんにちは"
            && translation.text == q.output)
        precondition(
          translation.label == .unreviewed)
        precondition(translation.digest == "test-digest" && translation.systemSHA256.count == 64)
        let audio = try await collection.audio(q.id)
        precondition(audio?.starts(with: "fLaC".utf8) == true)
      } else {
        precondition(record == nil)
      }
      precondition(p.history.count == count + 1 && attempt.claimResult() == nil && calls == 1)
      precondition(q.speechEngine == saved.engine)
      precondition(q.source == expected && q.output == "こんにちは")
      precondition(
        q.originalSource == (source ? "Helo" : nil) && q.originalOutput == nil)
      precondition(board.changeCount > beforeDelivery && board.string(forType: .string) == q.output)
      if source {
        precondition(panel.interactive && draftPopup.resultID == q.id && !session.visible)
        precondition(item.button?.showsFallbackHighlight == true)
        draftPopup.hide()
        if collecting && verify {
          p.reviewHistory?(q)
          let later = try await awaitDraft(.history)
          precondition(later.labelSpeech && later.match == .unknown)
          later.match = .verbatim
          review.submit()
          for _ in 0..<100 where p.working { try await Task.sleep(nanoseconds: 10_000_000) }
        }
      } else {
        precondition(!panel.interactive && panel.ignoresMouseEvents && !panel.isKeyWindow)
        precondition(item.button?.showsFallbackHighlight == false)
        precondition(session.current?.id == q.id && session.current?.roman == reading(q.output))
        dismiss()
      }
    }
    if collecting {
      let limited = try store.catalog()
      precondition(limited.examples.count == 1)
    }
    let old = p.history[0]
    let count = p.history.count
    let version = board.changeCount
    p.reviewHistory?(old)
    let history = try await awaitDraft(.history)
    precondition(history.audio.isEmpty)
    if collecting {
      precondition(history.match == .verbatim && !history.verified && history.clip != nil)
      precondition(history.translationStatus == .unreviewed && history.translationNote == nil)
      precondition(history.translationCaption == "Optional")
      history.verified = true
    }
    history.source = "Pagi"
    precondition(history.match == .unknown && !history.verified)
    precondition(history.stale)
    if collecting {
      history.match = .verbatim
      precondition(!history.translationExpanded && history.translationStatus == .changed)
      precondition(history.translationCaption == "Optional" && history.translationNote == nil)
      let compact = history.first.editor?.window?.contentView?.bounds.height
      precondition(compact == 310)
      let panel = history.first.editor!.window!
      let top = panel.frame.maxY
      clickInCheckWindow(panel, x: 255, fromTop: 223)
      _ = try await awaitDraft(.history, preview: "review-expanded.png")
      precondition(history.first.editor?.window?.contentView?.bounds.height == 530)
      precondition(history.translationCaption == "Unchecked")
      precondition(
        history.translationNote == "You edited the transcript. The translation may no longer match."
      )
      precondition(abs(panel.frame.maxY - top) < 1)
      let translation = history.second.editor!
      translation.setSelectedRange(NSRange(location: 1, length: 1))
      clickInCheckWindow(panel, x: 455, fromTop: 223)
      _ = try await awaitDraft(.history, preview: "review-confirmed.png")
      precondition(history.first.editor?.window?.contentView?.bounds.height == compact)
      precondition(!history.translationExpanded && abs(panel.frame.maxY - top) < 1)
      precondition(history.match == .verbatim && history.source == "Pagi")
      panel.setContentSize(NSSize(width: 520, height: 420))
      history.translationExpanded = true
      try await Task.sleep(nanoseconds: 100_000_000)
      precondition(panel.contentView?.bounds.height == 420 && history.second.editor === translation)
      precondition(translation.selectedRange() == NSRange(location: 1, length: 1))
      precondition(translation.string == history.output && history.output == old.output)
    }
    review.submit()
    for _ in 0..<100 where p.working { try await Task.sleep(nanoseconds: 10_000_000) }
    let changed = Preferences(defaults: p.defaults).history[0]
    if collecting {
      let edited = try store.load(changed.id)
      precondition(
        edited?.transcript == "Pagi" && edited?.translation?.input == "Halo"
          && edited?.translation?.label == .excluded)
    }
    precondition(
      changed.id == old.id && changed.date == old.date && ReviewDraft(.history, changed).stale)
    precondition(changed.translationInput == "Halo" && changed.originalSource == "Helo")
    let ordinary = ReviewDraft(.history, changed)
    precondition(ordinary.translationNote == "The translation may no longer match.")
    precondition(ordinary.valid && ReviewDraft(.history, ordinary.result).stale)
    var typed = changed
    typed.typed = true
    precondition(ReviewDraft(.history, typed).translationNote == ordinary.translationNote)
    let confirmation = ReviewDraft(.history, changed, labelTranslation: true)
    confirmation.verified = true
    precondition(!ReviewDraft(.history, confirmation.result).stale)
    confirmation.source = "Different"
    precondition(!confirmation.verified && ReviewDraft(.history, confirmation.result).stale)
    let edit = ReviewDraft(.history, changed)
    edit.output = "おはよう"
    p.updateHistory(edit.result)
    let updated = Preferences(defaults: p.defaults).history[0]
    precondition(updated.originalOutput == "こんにちは" && updated.roman == reading("おはよう"))
    precondition(
      !ReviewDraft(.history, updated).stale && p.history.count == count
        && version == board.changeCount)
    // Older History JSON can carry a manual bookmark. Ignore it without losing corrections.
    let encoded = try JSONEncoder().encode(updated)
    var legacy = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
    legacy["flagged"] = true
    let restored = try JSONDecoder().decode(
      Phrase.self, from: JSONSerialization.data(withJSONObject: legacy))
    precondition(restored.id == updated.id && restored.output == updated.output)
    precondition(
      restored.originalSource == updated.originalSource && !ReviewDraft(.history, restored).stale)
    let rewritten =
      try JSONSerialization.jsonObject(with: JSONEncoder().encode(restored)) as! [String: Any]
    precondition(rewritten["flagged"] == nil)
    let long = ReviewDraft(.history, updated)
    long.source = String(repeating: "Pagi\n", count: 1000)
    long.output = String(repeating: "おはよう", count: 1000)
    let pending = Task { try await self.review.ask(long) }
    _ = try await awaitDraft(.history)
    precondition(long.first.editor!.enclosingScrollView!.bounds.height < 364)
    pending.cancel()
    do {
      _ = try await pending.value
      preconditionFailure()
    } catch is CancellationError {}
    precondition(review.draft == nil && p.history.first?.source == updated.source)
    if collecting {
      let pending = p.history[1]
      p.reviewHistory?(pending)
      let later = try await awaitDraft(.history)
      precondition(later.clip != nil && later.match == .unknown)
      later.verified = true
      review.submit()
      for _ in 0..<100 where p.working { try await Task.sleep(nanoseconds: 10_000_000) }
      guard let pair = try store.load(pending.id) else { throw Failure.message("No translation") }
      let savedAudio = try store.audio(pair.id)
      precondition(pair.translation?.label == .verified && savedAudio == nil)
      p.reviewExample?(pair)
      let advanced = try await awaitDraft(.training)
      precondition(advanced.clip != nil && advanced.verified)
      precondition(!advanced.translationExpanded)
      advanced.translationExpanded = true
      try await Task.sleep(nanoseconds: 150_000_000)
      precondition(advanced.second.editor?.window != nil)
      advanced.output = "テスト"
      precondition(!advanced.verified)
      advanced.match = .verbatim
      review.submit()
      for _ in 0..<100 where p.working { try await Task.sleep(nanoseconds: 10_000_000) }
      let promoted = try store.load(pair.id)
      let moved = try store.audio(pair.id)
      let temporary = try store.recent.load(pair.id)
      guard let promoted else { throw Failure.message("Missing example") }
      precondition(promoted.allocation == nil && promoted.speech == .verified)
      var reservation = promoted
      reservation.allocation = .evaluation
      let prepared = await collection.prepare(reservation, replacing: promoted)
      let stale = await collection.prepare(promoted, replacing: promoted)
      let savedReservation = try store.load(pair.id)
      precondition(prepared && !stale && savedReservation?.use == .evaluation)
      precondition(moved != nil && temporary == nil && promoted.translation?.label != .verified)
    }
    p.deletePhrase(old.id)
    p.updateHistory(edit.result)
    precondition(p.history.count == count - 1)
    if collecting {
      try await checkCollection(old)
    } else {
      precondition(!FileManager.default.fileExists(atPath: store.directory.path))
    }
    precondition(front == NSWorkspace.shared.frontmostApplication?.processIdentifier)
    precondition(NSPasteboard.general.changeCount == general)
    print(
      "Passed automatic and transcript review, close and cancel, editor focus, verified prompts, single delivery, History edits, persistence and stale translation tracking"
    )
  }
}
