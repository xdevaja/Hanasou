import AVFoundation
import AppKit
import SQLite3

extension Controller {
  @MainActor func checkCollection(_ previous: Phrase) async throws {
    let c = p.collection
    let store = c.store
    let fm = FileManager.default
    let key = LocalCollection.contributorKey
    guard let id = p.defaults.string(forKey: key), UUID(uuidString: id) != nil else {
      throw Failure.message("Expected a random local contributor ID")
    }
    let reloaded = LocalCollection(defaults: p.defaults, directory: store.directory)
    precondition(reloaded.enabled && p.defaults.string(forKey: key) == id)
    // Simulate an opted-in installation upgrading from a release without this preference.
    p.defaults.removeObject(forKey: key)
    p.defaults.removeObject(forKey: "developerMode.v1")
    let upgraded = LocalCollection(defaults: p.defaults, directory: store.directory)
    precondition(upgraded.enabled && upgraded.developerMode)
    guard let upgradedID = p.defaults.string(forKey: key), UUID(uuidString: upgradedID) != nil
    else {
      throw Failure.message("Expected an ID on upgrade")
    }
    guard let previousRow = try store.load(previous.id) else {
      throw Failure.message("History deletion affected dataset")
    }
    let record = try JSONEncoder().encode(previousRow)
    precondition(
      previousRow.speaker == nil && !String(decoding: record, as: UTF8.self).contains(id))
    let samples = (0..<480001).map { Float(Int16(truncatingIfNeeded: $0 * 71)) / 32768 }
    let encoded = try ClipFLAC.encode(samples, directory: store.directory)
    let files = try fm.contentsOfDirectory(atPath: store.directory.path)
    precondition(files == ["examples.sqlite"])
    let url = store.directory.appendingPathComponent("synthetic.flac")
    try encoded.write(to: url)
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
    try fm.removeItem(at: url)
    precondition(file.fileFormat.sampleRate == 16000 && file.fileFormat.channelCount == 1)
    precondition(file.length == samples.count)
    let pcm = AVAudioPCMBuffer(
      pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: pcm)
    precondition(pcm.frameLength == samples.count)
    let values = pcm.int16ChannelData![0]
    precondition(samples.indices.allSatisfy { Float(values[$0]) / 32768 == samples[$0] })

    func remote() -> Example {
      let phrase = Phrase(source: "Pagi", output: "remote-only", language: "Japanese")
      return Example.make(
        phrase, options: p.o, localDigest: nil, raw: "remote-only", system: nil, match: .rewrite,
        verified: true)
    }
    let excluded = remote()
    precondition(excluded.translation == nil && excluded.speech == .excluded)
    let oldGrant = c.permit!
    c.setEnabled(false)
    precondition(c.permit == nil && p.defaults.object(forKey: key) == nil)
    p.defaults.set(true, forKey: "collection.v1")
    let legacy = LocalCollection(defaults: p.defaults, directory: store.directory)
    precondition(!legacy.enabled && p.defaults.object(forKey: key) == nil)
    c.setEnabled(true)
    guard let freshID = p.defaults.string(forKey: key), freshID != upgradedID else {
      throw Failure.message("Expected a new ID after opting back in")
    }
    await c.collect(excluded, grant: oldGrant, samples: samples)
    let revoked = try await c.audio(excluded.id)
    precondition(revoked == nil)
    let fresh = Phrase(source: "Bisa", output: "はい", language: "Japanese")
    var reviewed = Options()
    reviewed.reviewTranscript = true
    var accepted = Example.make(
      fresh, options: reviewed, localDigest: "demo", raw: "はい", system: "demo", match: .unknown,
      verified: false)
    precondition(accepted.speech == .accepted && accepted.translation?.label == .unreviewed)
    p.remember(fresh)
    await c.collect(accepted, grant: c.permit!, samples: samples)
    let saved = try store.recent.audio(fresh.id)
    let durable = try store.load(fresh.id)
    precondition(saved == encoded && durable == nil)
    p.o.save = false
    let sessionOnly = try await c.audio(fresh.id)
    let disk = try store.recent.load(fresh.id)
    precondition(sessionOnly == saved && disk == nil)
    p.o.save = true
    accepted.revise(from: fresh, to: fresh, match: .unknown, verified: true)
    await c.update(accepted, grant: c.permit)
    p.clear()
    let expired = try await c.audio(fresh.id)
    let translated = try store.load(fresh.id)
    precondition(expired == nil && translated?.translation?.label == .verified)
    do {
      try store.save(accepted, inserting: true)
      throw Failure.message("Duplicate accepted")
    } catch is CocoaError {}
    let empty = remote()
    await c.collect(empty, grant: c.permit!, samples: [])
    precondition(!c.note.isEmpty)
    await c.clear(audioOnly: true)
    let cleared = try store.audio(previous.id)
    let retained = try store.load(previous.id)
    precondition(cleared == nil && retained != nil)
    let pending = c.permit!
    await c.clear(audioOnly: false)
    await c.collect(previousRow, grant: pending, samples: samples)
    let gone = try store.load(previous.id)
    precondition(gone == nil && p.history.isEmpty)
    // Recreate the exact pre-upgrade schema using an isolated, unverified example.
    try store.save(excluded, inserting: true, audio: encoded)
    var db: OpaquePointer?
    let path = store.directory.appendingPathComponent("examples.sqlite").path
    precondition(sqlite3_open(path, &db) == SQLITE_OK)
    precondition(
      sqlite3_exec(db, "DROP TABLE recent; PRAGMA user_version=1;", nil, nil, nil) == SQLITE_OK)
    sqlite3_close(db)
    let restored = try store.load(excluded.id)
    let legacyClip = try store.audio(excluded.id)
    precondition(restored == excluded && legacyClip == encoded)
    try store.delete(excluded.id)
    accepted.translation?.label = .unreviewed
    p.remember(fresh)
    await c.collect(accepted, grant: c.permit!, samples: Array(samples.prefix(16000)))
    await c.settle()
    guard c.recordings.contains(fresh.id) else {
      throw Failure.message("Missing recent clip. " + c.note)
    }
    let recentOnly = try store.catalog()
    precondition(recentOnly.examples.isEmpty)
    // Exercise actual History truncation with fictional text.
    for index in 0..<100 {
      p.remember(Phrase(source: "Clip \(index)", output: "Test", language: "English"))
    }
    await c.settle()
    let evicted = try await c.audio(fresh.id)
    precondition(p.history.count == 100 && evicted == nil)
    p.remember(fresh)
    await c.collect(accepted, grant: c.permit!, samples: Array(samples.prefix(16000)))
    c.setEnabled(false)
    c.setEnabled(true)
    await c.settle()
    let discarded = try await c.audio(fresh.id)
    precondition(discarded == nil)
    let invalid = LocalCollection(
      defaults: p.defaults, directory: store.directory.appendingPathComponent("examples.sqlite"))
    await invalid.collect(previousRow, grant: invalid.permit!, samples: samples)
    precondition(!invalid.note.isEmpty)
    try await checkCloudExamples()
    print(
      "Passed local ID lifecycle, v1 migration, rolling expiry, session-only retention, opt-out, PCM16 FLAC round trip, missing provenance, labels, consent changes, missing audio, storage failure and independent deletion"
    )
  }
}

extension Controller {
  // Exercise the delivery path with synthetic replies, never a real network sender.
  @MainActor private func checkCloudExamples() async throws {
    let collection = p.collection
    let root = CloudKeychain(service: "com.devaja.hanasou.test." + UUID().uuidString)
    let secret = "fixture-secret"
    let account = String(repeating: "a", count: 32)
    try root.save(CloudCredentials(account: account, token: secret))
    defer { try? root.remove() }
    let board = NSPasteboard.withUniqueName()
    defer {
      board.releaseGlobally()
      dismiss()
    }
    for provider in [TranslationProvider.cloudflare, .gemini, .groq, .openRouter, .custom] {
      var options = Options()
      options.provider = provider
      var profile = ProviderProfile(provider)
      defer { if provider != .cloudflare { try? profile.keychain(in: root).remove() } }
      if provider != .cloudflare {
        if provider == .custom {
          profile.base = "https://example.invalid/private-endpoint"
          profile.name = "Private profile"
        }
        profile.model = "fixture-alias"
        try options.store(profile, key: secret, in: root)
      }
      for fallback in [false, true] {
        options.fallbackEnabled = fallback
        let attempt = RecordingSession(options, grant: collection.permit)
        precondition(attempt.beginProcessing())
        attempt.transcribed("Pagi")
        var sends = 0
        var localCalls = 0
        try await translateFinal(
          attempt, VoiceTiming("fixture"), audio: [Float](repeating: 0.1, count: 16000),
          board: board, keychain: root, canFallback: { _ in true },
          remote: { request in
            sends += 1
            if fallback { throw CloudInterruption.timeout }
            let response =
              #"{"model":"served/version-2","choices":[{"finish_reason":"stop","message":{"content":"<think>hidden</think>JA: おはよう"}}]}"#
            return try WorkersAI.completion(Data(response.utf8), status: 200, request: request)
          },
          local: { text, _, _ in
            localCalls += 1
            return (
              Phrase(source: text, output: "おはよう", language: "Japanese"), "おはよう", [:], "digest",
              "local:tag"
            )
          })
        guard let row = await collection.existing(attempt.id, grant: collection.permit),
          let output = row.translation, let source = output.source
        else { throw Failure.message("Missing translation attribution") }
        precondition(sends == 1 && localCalls == (fallback ? 1 : 0))
        precondition(source.provider == (fallback ? .ollama : provider))
        precondition(source.local == fallback && source.fallbackFrom == (fallback ? provider : nil))
        precondition(source.reportedModel == (fallback ? "local:tag" : "served/version-2"))
        precondition(
          source.requestedModel
            == (fallback
              ? options.model
              : provider == .cloudflare ? options.cloudModel.rawValue : profile.model))
        precondition(output.displayed == "おはよう" && output.raw == (fallback ? "おはよう" : "JA: おはよう"))
        precondition(row.quality == .unverified && source.cleanupApplied)
        let encoded = String(decoding: try JSONEncoder().encode(row), as: UTF8.self)
        for prohibited in [
          secret, account, "private-endpoint", "Private profile", "hidden", "Authorization",
        ] {
          precondition(!encoded.contains(prohibited))
        }
        let before = try collection.store.load(row.id)
        precondition(before == nil)
        var verified = row
        let q = p.history[0]
        verified.revise(from: q, to: q, match: .unknown, verified: true)
        await collection.update(verified, grant: collection.permit)
        let saved = try collection.store.load(row.id)
        precondition(saved?.quality == .verified && saved?.translation?.source == source)
      }
    }
    print(
      "Passed five simulated cloud routes, local fallback, single requests, privacy and verification"
    )
  }
}
