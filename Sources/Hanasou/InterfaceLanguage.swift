import Foundation
import Observation
import os

enum InterfaceLanguage: String, CaseIterable {
  case system, english = "en", indonesian = "id"

  static let key = "interfaceLanguage"
  static func load(_ defaults: UserDefaults) -> Self {
    defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .system
  }

  func resolved(preferred: [String] = Locale.preferredLanguages) -> Self {
    guard self == .system else { return self }
    guard let first = preferred.first else { return .english }
    return Locale(identifier: first).language.languageCode?.identifier == "id" ? .indonesian : .english
  }

  var title: String {
    switch self {
    case .system: ui("Follow System")
    case .english: "English"
    case .indonesian: "Bahasa Indonesia"
    }
  }
}

// SwiftUI tracks reads, including those made by nested views. Background errors
// use the same immutable catalog snapshot without reaching into Preferences.
@Observable final class InterfaceStrings {
  static let shared = InterfaceStrings()
  @ObservationIgnored private let active = OSAllocatedUnfairLock(initialState: InterfaceLanguage.english)
  private let indonesian = Bundle.main.url(forResource: "id", withExtension: "lproj")
    .flatMap(Bundle.init(url:))

  var language: InterfaceLanguage {
    get {
      access(keyPath: \.language)
      return active.withLock { $0 }
    }
    set {
      let resolved = newValue.resolved()
      guard resolved != language else { return }
      withMutation(keyPath: \.language) { active.withLock { $0 = resolved } }
    }
  }

  var locale: Locale { Locale(identifier: language.rawValue) }

  func lookup(_ key: String) -> String {
    guard language == .indonesian else { return key }
    return indonesian?.localizedString(forKey: key, value: key, table: nil) ?? key
  }
}

// Substitute only catalog placeholders. User text never becomes a format string.
func ui(_ key: String, _ arguments: Any...) -> String {
  let text = InterfaceStrings.shared.lookup(key)
  guard !arguments.isEmpty else { return text }
  let parts = text.components(separatedBy: "%@")
  precondition(parts.count == arguments.count + 1)
  return zip(arguments, parts.dropFirst()).reduce(parts[0]) {
    $0 + String(describing: $1.0) + $1.1
  }
}
