import AppKit

struct ResultDelivery {
  private let enabled: Bool

  init(options: Options) { enabled = options.autoCopy }

  @discardableResult
  static func copy(_ text: String, to board: NSPasteboard = .general) -> Bool {
    guard !text.isEmpty else { return false }
    board.clearContents()
    return board.setString(text, forType: .string)
  }

  @discardableResult
  func deliver(_ text: String, current: Options, board: NSPasteboard = .general) -> Bool {
    enabled && current.autoCopy && Self.copy(text, to: board)
  }
}
