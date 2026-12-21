import AppKit

extension Controller {
  @MainActor func checkVoicePopup() {
    precondition(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
    precondition(panel.styleMask.contains(.nonactivatingPanel) && !panel.hidesOnDeactivate)
    print("Fullscreen auxiliary panel flags checked. Connected displays:", NSScreen.screens.count)
    let previous = p.o
    defer {
      p.o = previous
      handsFreeRecording = false
      liveText = LiveText()
      session = OverlaySession()
      panel.reader.levels.removeAll()
      dismiss()
    }
    var old = Options()
    old.reviewTranscript = true
    old.placement.anchor = .topLeft
    var object =
      try! JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
    object.removeValue(forKey: "menuBarVoice")
    object.removeValue(forKey: "automaticDuration")
    object["duration"] = 30.0
    let loaded = try! JSONDecoder().decode(
      Options.self, from: JSONSerialization.data(withJSONObject: object))
    precondition(loaded.voicePlacement?.anchor == .topLeft && loaded.reviewTranscript)
    p.o = Options()
    precondition(!p.o.reviewTranscript && p.o.voicePlacement == nil)
    precondition(shouldFinish(held: false, elapsed: 1) && !shouldFinish(held: true, elapsed: 1))
    handsFreeRecording = true
    precondition(!shouldFinish(held: false, elapsed: 1) && shouldFinish(held: false, elapsed: 30))
    session.stage = .listening
    liveText = LiveText(confirmed: "Halo, apakah suara saya", provisional: "terdengar jelas?")
    panel.reader.levels = (0..<32).map { abs(sin(Double($0) * 0.52) * cos(Double($0) * 1.25)) }
    showSession()
    precondition(panel.reader.canvas?.activity?.handsFreeRecording == true)
    precondition(item.button?.title.contains("Stop") == true && !panel.canBecomeKey)
    precondition(panel.frame == panel.menuFrame(panel.frame.size) && panel.frame.width == 426)
    func snapshot(_ name: String) {
      guard let folder = ProcessInfo.processInfo.environment["HANASOU_POPUP_PREVIEW"] else {
        return
      }
      let view = panel.reader
      let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.cacheDisplay(in: view.bounds, to: image)
      try! image.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
    snapshot("listening")
    handsFreeRecording = false
    session.stage = .transcribing
    showSession()
    precondition(panel.reader.canvas?.activity?.preview == liveText)
    session.stage = .idle
    let phrase = Phrase(
      source: "Halo, apakah suara saya terdengar jelas?", output: "もしもし、声ちゃんと聞こえる？",
      language: "Japanese")
    precondition(loaded.displayTime(for: phrase) == 30)
    result(phrase)
    precondition(panel.ignoresMouseEvents && !panel.isKeyWindow && !panel.interactive)
    snapshot("passive")
    toggleDraft()
    precondition(draftPopup.panel === panel && panel.interactive && !panel.ignoresMouseEvents)
    draftPopup.hide()
    precondition(!panel.canBecomeKey && panel.ignoresMouseEvents)
    for priority in [ReadingLayout.japanese, .roman] {
      for menu in [true, false] {
        p.o.menuBarVoice = menu
        p.o.readingPriority = priority
        result(phrase)
        let lines = panel.reader.canvas!.lines
        precondition(
          lines.count >= 4 && lines.first?.kind == (priority == .roman ? .roman : .translation))
        let width = panel.frame.width
        snapshot("passive-" + priority.rawValue + (menu ? "-menu" : "-floating"))
        toggleDraft()
        precondition(panel.interactive && panel.frame.width >= width)
        precondition(panel.frame.width == (menu ? 426 : 660))
        let visible = draftPopup.editor.string.components(separatedBy: "\n")
        precondition(visible == lines.map { $0.content.string } + [phrase.source])
        draftPopup.hide()
      }
    }
    print("Passed shared reading order, chunking and selectable results in both positions")
    p.o = loaded
    result(phrase)
    precondition(
      panel.frame.origin
        == loaded.placement.origin(size: panel.frame.size, in: loaded.placement.area))
    print(
      "Passed shared panel, menu and legacy placements, preview, recording triggers and passive focus"
    )
  }
}
