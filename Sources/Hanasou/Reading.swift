import AppKit

private let clockHours = [
  "rei", "ichi", "ni", "san", "yo", "go", "roku", "shichi", "hachi", "ku",
  "juu", "juuichi", "juuni", "juusan", "juuyo", "juugo", "juuroku", "juushichi",
  "juuhachi", "juuku", "nijuu", "nijuuichi", "nijuuni", "nijuusan", "nijuuyo",
]

private let joinedReadings = [
  "一回": "ikkai", "一度": "ichido", "何時": "nanji", "何回": "nankai",
  "何曜日": "nanyoubi", "月曜日": "getsuyoubi", "火曜日": "kayoubi",
  "水曜日": "suiyoubi", "木曜日": "mokuyoubi", "金曜日": "kinyoubi",
  "土曜日": "doyoubi", "日曜日": "nichiyoubi", "一昨日": "ototoi",
  "四時": "yoji", "七時": "shichiji", "九時": "kuji",
]

// The system tokenizer may return a counter and its number as separate words.
private func joinedReading(_ previous: String, _ token: String, _ next: String) -> String? {
  if token == "時" || token == "回",
    let n = Int(previous.folding(options: .widthInsensitive, locale: nil))
  {
    if token == "時", clockHours.indices.contains(n) { return clockHours[n] + "ji" }
    if token == "回" {
      return [1: "ikkai", 2: "nikai", 3: "sankai", 4: "yonkai", 5: "gokai",
              6: "rokkai", 7: "nanakai", 8: "hakkai", 9: "kyuukai", 10: "jukkai"][n]
    }
  }
  if previous == "何", token == "時", next.hasPrefix("も") { return nil }
  return joinedReadings[previous + token]
}

func reading(_ s: String) -> String {
  let src = s as NSString
  guard
    let t = CFStringTokenizerCreate(
      nil, s as CFString, CFRangeMake(0, src.length), kCFStringTokenizerUnitWord,
      Locale(identifier: "ja_JP") as CFLocale)
  else { return "" }
  var words = [String]()
  var end = 0
  var previous = ""
  func punct(_ n: Int) {
    if n > end && !words.isEmpty {
      let p = src.substring(with: NSRange(location: end, length: n - end)).replacingOccurrences(
        of: "、", with: ","
      ).replacingOccurrences(of: "。", with: ".").replacingOccurrences(of: "？", with: "?")
        .replacingOccurrences(of: "！", with: "!")
      words[words.count - 1] += p.trimmingCharacters(in: .whitespacesAndNewlines)
    }
  }
  while !CFStringTokenizerAdvanceToNextToken(t).isEmpty {
    let r = CFStringTokenizerGetCurrentTokenRange(t)
    let adjacent = end == r.location
    punct(r.location)
    end = r.location + r.length
    let w = src.substring(with: NSRange(location: r.location, length: r.length))
    let next = src.substring(from: end)
    defer { previous = w }
    if adjacent && !words.isEmpty, let joined = joinedReading(previous, w, next) {
      words[words.count - 1] = joined
      continue
    }
    let latin =
      CFStringTokenizerCopyCurrentTokenAttribute(t, kCFStringTokenizerAttributeLatinTranscription)
      as? String
    var v =
      [
        "こんにちは": "konnichiwa", "こんばんは": "konbanwa", "は": "wa", "を": "o", "へ": "e", "私": "watashi",
        "日本": "nihon", "今日": "kyou", "明日": "ashita", "明後日": "asatte", "昨日": "kinou", "一緒": "issho",
      ][w] ?? latin ?? w
    if let joined = joinedReadings[w], !(w == "何時" && next.hasPrefix("も")) { v = joined }
    if w == "何人" && ["いる", "いま", "で", "来", "くらい"].contains(where: { next.hasPrefix($0) }) {
      v = "nannin"
    }
    if w == "十分" && ["遅れ", "ほど遅れ", "後", "間", "前に", "くらい遅れ"].contains(where: { next.hasPrefix($0) })
    {
      v = "juppun"
    }
    if w == "分", let last = words.last, let minutes = Int(last), (1...60).contains(minutes),
      !next.hasPrefix("の")
    {
      let tens = ["", "juu", "nijuu", "sanjuu", "yonjuu", "gojuu", "rokujuu"]
      let ones = [
        "", "ippun", "nifun", "sanpun", "yonpun", "gofun", "roppun", "nanafun", "happun", "kyuufun",
      ]
      let prefix = tens[minutes / 10]
      words[words.count - 1] =
        minutes % 10 == 0 ? String(prefix.dropLast()) + "ppun" : prefix + ones[minutes % 10]
      continue
    }
    if w == "何" && ["を", "が", "か", "も", "に", "し"].contains(where: { next.hasPrefix($0) }) {
      v = "nani"
    }
    if !words.isEmpty
      && ["ます", "ませ", "ん", "た", "て", "たい", "れる", "られる", "ない", "なかっ", "まし"].contains(w)
      && !["wa", "o", "ga", "ni", "mo"].contains(words.last!)
    {
      words[words.count - 1] += v
    } else {
      words.append(v)
    }
  }
  punct(src.length)
  var line = words.joined(separator: " ")
  for (a, b) in [
    ("te i tara", "te itara"), ("de i tara", "de itara"), ("iru no de", "iru node"),
    ("itsu mo", "itsumo"), ("nihon go", "nihongo"), ("sumi masen", "sumimasen"),
    ("shi te", "shite"), ("te i masu", "te imasu"), ("te i masen", "te imasen"),
    ("konnichiha", "konnichiwa"), ("kon'nichiha", "konnichiwa"), ("deki masu", "dekimasu"),
    ("de shita", "deshita"), ("ka na?", "kana?"),
  ] { line = line.replacingOccurrences(of: a, with: b) }
  return line.replacingOccurrences(
    of: "~tsu *([bcdfghjklmnpqrstvwxyz])", with: "$1$1", options: .regularExpression)
}
