import AppKit
import SwiftUI

enum OverlaySample: String, CaseIterable {
  case short = "Short"
  case medium = "Medium"
  case long = "Long"
  case multiple = "Multiple sentences"
  case custom = "Custom input"
  case recording = "Listening"
  case translating = "Translating"
  case error = "Error"
  private static let examples = [
    "Indonesian": "Maaf, bisa bicara sedikit lebih pelan?",
    "Japanese": "すみません、もう少しゆっくり話してもらえますか？",
    "English": "Excuse me, could you speak a little more slowly?",
    "Korean": "죄송하지만 조금 더 천천히 말씀해 주시겠어요?",
    "Mandarin Chinese": "不好意思，您能说得稍微慢一点吗？",
    "Spanish": "Disculpa, ¿podrías hablar un poco más despacio?",
    "French": "Excusez-moi, pourriez-vous parler un peu plus lentement ?",
    "German": "Entschuldigung, könnten Sie etwas langsamer sprechen?",
    "Thai": "ขอโทษนะ ช่วยพูดช้าลงอีกนิดได้ไหม",
    "Vietnamese": "Xin lỗi, bạn có thể nói chậm hơn một chút được không?",
    "Portuguese": "Com licença, poderia falar um pouco mais devagar?",
  ]

  static func example(in language: String, from input: String = "Indonesian") -> Phrase {
    let source = examples[input] ?? examples[language == "Indonesian" ? "English" : "Indonesian"]!
    guard let text = examples[language] else {
      return Phrase(source: "", output: "Could you speak more slowly?", language: "English")
    }
    return Phrase(source: source, output: text, language: language)
  }

  func message(_ o: Options, custom: Phrase? = nil) -> OverlayMessage {
    func pair(_ source: String, _ target: String) -> OverlayMessage {
      .phrase(Phrase(source: source, output: target, language: "Japanese"))
    }
    switch self {
    case .short: return pair("Terima kasih!", "ありがとう！")
    case .medium: return pair("Bisa bicara sedikit lebih pelan?", "もう少しゆっくり話してもらえますか？")
    case .long:
      return pair(
        "Aku masih belajar bahasa Jepang, jadi kalau salah tolong beri tahu ya.",
        "まだ日本語を勉強しているので、間違っていたら教えてください。")
    case .multiple:
      return pair(
        "Maaf, tadi kurang kedengaran. Bisa ulangi sekali lagi?",
        "すみません、今ちょっと聞こえなかったです。もう一度言ってもらえますか？")
    case .custom:
      if let custom { return .phrase(custom) }
      return .status(ui("Preview"), "", o.route, ui("Enter a phrase and choose Translate"))
    case .recording:
      return .status(
        ui("Listening…"), "", ui(o.source).uppercased(),
        (o.binding(.hold).enabled
          ? ui("Release ") + o.binding(.hold).title
            + (o.reviewTranscript ? ui(" to review") : ui(" to translate")) : ui("Click Stop to finish"))
          + "   ·   " + String(o.length) + ui(" seconds maximum"))
    case .translating: return .status(ui("Translating…"), "", o.route, ui("Processing on this Mac"))
    case .error:
      return .status(
        ui("Try again"), ui("I didn’t catch that. Try speaking again."), o.route,
        o.voiceHint)
    }
  }
}

struct OverlaySettings: View {
  @ObservedObject var p: Preferences

  var body: some View {
    Section(ui("Popup")) {
      Picker(
        ui("Position"),
        selection: Binding<OverlayAnchor?>(
          get: { p.o.menuBarVoice == true ? nil : p.o.placement.anchor },
          set: { choice in
            p.o.menuBarVoice = choice == nil
            if let choice { p.o.placement.anchor = choice }
          })
      ) {
        Label(ui("Menu Bar"), systemImage: "menubar.rectangle").tag(OverlayAnchor?.none)
        ForEach(OverlayAnchor.allCases, id: \.self) { anchor in
          Label(ui(anchor.rawValue), systemImage: anchor.icon).tag(Optional(anchor))
        }
      }
      Toggle(ui("Show transcript below translation"), isOn: $p.o.showResultTranscript)
        .help(ui("Show the words sent for translation after you speak."))
      Picker(ui("Display duration"), selection: Binding(
        get: { p.o.automaticDuration == true }, set: { p.o.automaticDuration = $0 })
      ) {
        Text(ui("Automatic")).tag(true)
        Text(ui("Custom")).tag(false)
      }
      if p.o.automaticDuration == true {
        Picker(ui("Reading speed"), selection: Binding(
          get: { p.o.readingSpeed ?? .regular }, set: { p.o.readingSpeed = $0 })
        ) {
          ForEach(ReadingSpeed.allCases, id: \.self) { Text(ui($0.rawValue)).tag($0) }
        }.pickerStyle(.segmented)
          .help(ui("Longer translations stay visible longer. Choose Slow for more time."))
      } else {
        Picker(ui("Show for"), selection: $p.o.duration) {
          ForEach(durations, id: \.self) { seconds in Text(ui("%@ seconds", Int(seconds))).tag(seconds) }
        }
      }
    }
    Section {
      Picker(ui("Display format"), selection: $p.o.japaneseFormat) {
        Text(ui("Japanese first")).tag(ReadingLayout.japanese)
        Text(ui("Romaji first")).tag(ReadingLayout.roman)
        Text(ui("Japanese only")).tag(ReadingLayout.minimal)
      }
      Toggle(ui("Split long sentences"), isOn: $p.o.overlayDesign.chunks)
        .help(ui("Split longer Japanese sentences into shorter phrases to read aloud."))
    } header: {
      Text(ui("Japanese Reading"))
    } footer: {
      Button(p.showingPreview ? ui("Hide Preview") : ui("Preview Popup"), action: togglePreview)
        .disabled(p.working && !p.showingPreview)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
    .onChange(of: p.o) { _, _ in
      if p.showingPreview { showPreview() }
    }
  }

  func togglePreview() {
    if p.showingPreview { p.endOverlayPreview?() } else { showPreview() }
  }

  private func showPreview() {
    p.previewOverlay?(.phrase(OverlaySample.example(in: p.o.target, from: p.o.source)))
  }
}
