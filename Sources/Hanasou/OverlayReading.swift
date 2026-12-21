import AppKit
import SwiftUI

enum ReadingLayout: String, CaseIterable, Codable {
  case japanese = "Japanese First"
  case roman = "Romaji First"
  case balanced = "Balanced"
  case minimal = "Minimal"
}
enum RomanFormat: String, CaseIterable, Codable {
  case standard = "Standard"
  case sentence = "Sentence case"
  case macrons = "Macrons"
  case upper = "Uppercase"
  func format(_ text: String, start: Bool = true) -> String {
    if self == .standard { return text }
    if self == .upper { return text.uppercased() }
    var capitalize = start
    var s = text
    if self == .macrons {
      // Heuristic display conversion. A vowel sequence can also span two syllables.
      for (from, to) in [("ou", "ō"), ("oo", "ō"), ("uu", "ū"), ("aa", "ā")] {
        s = s.replacingOccurrences(of: from, with: to)
      }
      s = s.replacingOccurrences(of: "omō", with: "omou")
    }
    var out = ""
    for c in s {
      if capitalize && c.isLetter {
        out += c.uppercased()
        capitalize = false
      } else {
        out.append(c)
      }
      if ".!?。！？\n".contains(c) { capitalize = true }
    }
    return out
  }
}
struct Ink: Codable, Equatable {
  var r: Double, g: Double, b: Double
  init(_ r: Double, _ g: Double, _ b: Double) {
    self.r = r
    self.g = g
    self.b = b
  }
  var color: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
  var swift: Color {
    get { Color(nsColor: color) }
    set {
      if let c = NSColor(newValue).usingColorSpace(.sRGB) {
        self = Ink(c.redComponent, c.greenComponent, c.blueComponent)
      }
    }
  }
}
struct CaptionType: Codable, Equatable {
  var family: String, size: Double, weight: String, ink: Ink
  static let weights = ["Regular", "Medium", "Semibold", "Bold"]
  static let fonts =
    ["System", "System Rounded"] + NSFontManager.shared.availableFontFamilies.sorted()
  func font(_ scale: Double) -> NSFont {
    let w = [NSFont.Weight.regular, .medium, .semibold, .bold][
      Self.weights.firstIndex(of: weight) ?? 0]
    let pts = size * scale
    let base = NSFont.systemFont(ofSize: pts, weight: w)
    if family == "System" { return base }
    if family == "System Rounded" {
      return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: pts) }
        ?? base
    }
    let descriptor = NSFontDescriptor(fontAttributes: [
      .family: family, .traits: [NSFontDescriptor.TraitKey.weight: w.rawValue],
    ])
    return NSFont(descriptor: descriptor, size: pts) ?? base
  }
}
struct OverlayDesign: Codable, Equatable {
  var layout = ReadingLayout.roman
  var minimalRoman = true
  var chunks = true
  var source = false
  var labels = false
  var format = RomanFormat.sentence
  var translation = CaptionType(
    family: "Hiragino Sans", size: 26, weight: "Medium", ink: Ink(1, 1, 1))
  var roman = CaptionType(
    family: "System Rounded", size: 32, weight: "Semibold", ink: Ink(0.52, 0.91, 0.81))
  var original = CaptionType(
    family: "System", size: 17, weight: "Regular", ink: Ink(0.81, 0.84, 0.9))
  var alignment = "Center"
  var spacing = 6.0
  var tracking = 0.0
}
extension Options {
  var overlayDesign: OverlayDesign {
    get {
      if let savedOverlay { return savedOverlay }
      var design = OverlayDesign()
      design.translation.size = size
      if !romaji {
        design.layout = .minimal
        design.minimalRoman = false
      }
      return design
    }
    set { savedOverlay = newValue }
  }
}

struct ReadingUnit: Equatable {
  let text: String
  let roman: String
}

// Break only at local word or punctuation boundaries. Retain the original written text.
enum ReadingChunks {
  static func split(_ input: String) -> [String] {
    guard !input.isEmpty else { return [] }
    let ns = input as NSString
    guard
      let tokenizer = CFStringTokenizerCreate(
        nil, input as CFString, CFRangeMake(0, ns.length), kCFStringTokenizerUnitWord,
        Locale(identifier: "ja_JP") as CFLocale)
    else { return [input] }
    var starts = [Int]()
    while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
      starts.append(CFStringTokenizerGetCurrentTokenRange(tokenizer).location)
    }
    guard starts.count > 1 else { return [input] }
    var groups = [String]()
    var start = 0
    var candidates = [Int]()
    for i in 1..<starts.count {
      let end = starts[i]
      let part = ns.substring(with: NSRange(location: start, length: end - start))
      let trimmed = part.trimmingCharacters(in: .whitespaces)
      let token = ns.substring(with: NSRange(location: starts[i - 1], length: end - starts[i - 1]))
        .trimmingCharacters(in: .whitespaces)
      let following = ns.substring(
        with: NSRange(
          location: end, length: (i + 1 < starts.count ? starts[i + 1] : ns.length) - end))
      let hard = trimmed.last.map { "。！？!?\n".contains($0) } ?? false
      let comma = trimmed.last.map { "、，,；;".contains($0) } ?? false
      let soft =
        ["は", "が", "も", "に", "で", "を", "と", "から", "まで", "ので", "けど", "たら", "なら", "て", "し"].contains(
          token) && !["は", "も", "ます", "いる", "ください", "た", "ない", "ん", "い"].contains(following)
      let conditional =
        (trimmed.hasSuffix("たら") || trimmed.hasSuffix("れば")) && part.count >= 6
        && ns.length - end >= 6
      if hard || conditional || (comma && part.count >= 4 && ns.length - end >= 3) {
        groups.append(part)
        start = end
        candidates.removeAll()
      } else {
        if soft && end - start >= 6 { candidates.append(end) }
        if end - start >= 15 && ns.length - start > 19 {
          let cut = candidates.last ?? starts[i - 1]
          if cut - start >= 5 && ns.length - cut >= 5 {
            groups.append(ns.substring(with: NSRange(location: start, length: cut - start)))
            start = cut
            candidates.removeAll()
          }
        }
      }
    }
    groups.append(ns.substring(from: start))
    return groups
  }
  static func units(_ phrase: Phrase, design: OverlayDesign) -> [ReadingUnit] {
    guard phrase.language == "Japanese" else {
      return [ReadingUnit(text: phrase.output, roman: "")]
    }
    let parts =
      design.chunks && (design.layout != .minimal || !design.minimalRoman)
      ? split(phrase.output) : [phrase.output]
    var first = true
    return parts.compactMap { raw in
      let part = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !part.isEmpty else { return nil }
      let roman = design.format.format(reading(part), start: first)
      first = part.last.map { "。！？!?.".contains($0) } == true || raw.hasSuffix("\n")
      return ReadingUnit(text: part, roman: roman)
    }
  }
}

extension Options {
  // Retain the order the user previously saw, including older floating setups.
  var priority: ReadingLayout {
    readingPriority ?? (menuBarVoice == true ? .japanese : .roman)
  }

  // The three choices reuse the existing romaji and preferred order settings.
  var japaneseFormat: ReadingLayout {
    get { romaji ? priority : .minimal }
    set {
      romaji = newValue != .minimal
      if romaji { readingPriority = newValue }
      overlayDesign.layout = newValue
      overlayDesign.minimalRoman = false
    }
  }

  func popupStyle(compact: Bool) -> Options {
    var styled = self
    if compact {
      styled.placement.width = 426
      styled.placement.margin = 10
      styled.placement.height = 460
    }
    var design = overlayDesign
    design.alignment = "Left"
    design.translation.size = compact ? 22 : 30
    design.roman.size = compact ? 17 : 24
    if romaji && priority == .roman {
      design.translation.size = compact ? 17 : 24
      design.roman.size = compact ? 22 : 30
    }
    design.layout = japaneseFormat
    design.minimalRoman = false
    let firstRoman = romaji && priority == .roman
    design.roman.weight = firstRoman ? "Semibold" : "Medium"
    styled.overlayDesign = design
    if theme == .midnight {
      var skin = surface
      skin.fill = Ink(0.16, 0.16, 0.17)
      skin.opacity = 0.94
      skin.reading = Ink(0.8, 0.8, 0.82)
      if showResultTranscript { styled.overlayDesign.original.ink = Ink(0.68, 0.69, 0.72) }
      skin.radius = 21
      skin.padding = 20
      skin.blur = true
      styled.surface = skin
    }
    return styled
  }
}
