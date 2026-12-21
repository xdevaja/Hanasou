import AppKit

enum SpeechPage: String, CaseIterable {
  case input = "Input"
  case engine = "Engine"
}

enum TranslationPage: String, CaseIterable {
  case output = "Presets"
  case provider = "Provider"
}

extension Page {
  var symbol: String {
    switch self {
    case .general: return "gearshape"
    case .speech: return "mic"
    case .translation: return "globe"
    case .shortcuts: return "keyboard"
    case .appearance: return "rectangle.on.rectangle"
    case .history: return "clock.arrow.circlepath"
    }
  }
  var toolbarID: NSToolbarItem.Identifier { .init(rawValue) }
}

extension Controller: NSToolbarDelegate {
  private var primaryItems: [NSToolbarItem.Identifier] { Page.allCases.map(\.toolbarID) }

  func installSettingsToolbar(on window: NSWindow) {
    let toolbar = NSToolbar(identifier: "HanasouSettingsNavigation")
    toolbar.delegate = self
    toolbar.displayMode = .iconAndLabel
    if #available(macOS 15.0, *) { toolbar.allowsDisplayModeCustomization = false }
    toolbar.centeredItemIdentifiers = Set(primaryItems)
    window.toolbarStyle = .preference
    window.toolbar = toolbar
    toolbar.selectedItemIdentifier = p.page.toolbarID
  }

  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    primaryItems
  }
  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    primaryItems
  }
  func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    primaryItems
  }
  func toolbar(
    _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
    willBeInsertedIntoToolbar flag: Bool
  ) -> NSToolbarItem? {
    guard let page = Page(rawValue: id.rawValue) else { return nil }
    let item = NSToolbarItem(itemIdentifier: id)
    item.label = ui(page.rawValue)
    item.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: ui(page.rawValue))
    item.target = self
    item.action = #selector(selectSettingsPage(_:))
    return item
  }

  @objc private func selectSettingsPage(_ sender: NSToolbarItem) {
    guard let page = Page(rawValue: sender.itemIdentifier.rawValue) else { return }
    p.page = page
    window?.toolbar?.selectedItemIdentifier = page.toolbarID
  }
}
