import Foundation

enum AppIdentity {
  static let identifier = "com.devaja.hanasou"
  private static let info = Bundle.main.infoDictionary ?? [:]
  static let build = info["CFBundleVersion"] as? String ?? ""
  static let releaseTag: String = {
    let version = info["CFBundleShortVersionString"] as? String ?? ""
    guard let beta = info["HanasouBetaNumber"] else { return version }
    return version + "-beta.\(beta)"
  }()
  static var displayVersion: String {
    guard let release = ReleaseVersion(releaseTag), !build.isEmpty else { return "—" }
    return "\(release.label) (\(build))"
  }
}

struct ReleaseVersion: Comparable {
  let numbers: [Int]
  let beta: Int?

  init?(_ tag: String) {
    let text = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    let parts = text.components(separatedBy: "-beta.")
    guard parts.count <= 2 else { return nil }
    func number(_ part: String) -> Int? {
      guard let value = Int(part), value >= 0, String(value) == part else { return nil }
      return value
    }
    if parts.count == 2 {
      guard let value = number(parts[1]), value > 0 else { return nil }
      beta = value
    } else {
      beta = nil
    }
    let fields = parts[0].components(separatedBy: ".")
    let parsed = fields.compactMap(number)
    guard (2...3).contains(fields.count), parsed.count == fields.count else { return nil }
    numbers = parsed.count == 2 ? parsed + [0] : parsed
  }

  var label: String {
    let base = numbers.prefix(numbers[2] == 0 ? 2 : 3).map(String.init).joined(separator: ".")
    return base + (beta.map { " Beta \($0)" } ?? "")
  }

  static func < (lhs: Self, rhs: Self) -> Bool {
    if lhs.numbers != rhs.numbers { return lhs.numbers.lexicographicallyPrecedes(rhs.numbers) }
    guard let left = lhs.beta else { return false }
    guard let right = rhs.beta else { return true }
    return left < right
  }
}
