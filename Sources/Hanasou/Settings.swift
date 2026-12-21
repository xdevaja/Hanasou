import AVFoundation
import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
  @ObservedObject var p: Preferences
  static var accent: Color {
    Color(
      nsColor: NSColor(
        name: nil,
        dynamicProvider: { appearance in
          appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.36, green: 0.84, blue: 0.77, alpha: 1)
            : NSColor(srgbRed: 0.01, green: 0.40, blue: 0.39, alpha: 1)
        }))
  }
  var body: some View {
    VStack(spacing: 0) {
      if p.page == .speech {
        subpages(ui("Speech"), SpeechPage.allCases, $p.speechPage)
      } else if p.page == .translation {
        subpages(ui("Translation"), TranslationPage.allCases, $p.translationPage)
      }
      if p.page == .history {
        HistoryView(p: p)
      } else {
        Form {
          switch p.page {
          case .general: GeneralSettings(p: p)
          case .speech: SpeechView(p: p, lab: p.lab)
          case .translation: TranslationSettings(p: p, lib: p.library)
          case .shortcuts: ShortcutSettings(p: p)
          case .appearance: OverlaySettings(p: p)
          case .history: EmptyView()
          }
        }.formStyle(.grouped).id(p.page)
      }
    }.frame(minWidth: 540, minHeight: 455).tint(Self.accent)
      .modifier(SettingsPresentation(p: p))
      .environment(\.locale, InterfaceStrings.shared.locale)
      .onChange(of: p.showingSpeechInput) { _, visible in
        if !visible { p.lab.cancelTest?() }
      }
      .onChange(of: p.page) { _, _ in
        p.refresh()
        p.endOverlayPreview?()
      }
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
      ) { _ in p.refresh() }
  }
  private func subpages<T: RawRepresentable & Hashable>(
    _ title: String, _ pages: [T], _ selection: Binding<T>
  ) -> some View where T.RawValue == String {
    Picker(title, selection: selection) {
      ForEach(pages, id: \.self) { page in Text(ui(page.rawValue)).tag(page) }
    }.pickerStyle(.segmented).labelsHidden().tint(Color.accentColor).frame(width: 240).padding(
      .top, 16)
  }
}

private struct GeneralSettings: View {
  @EditorState private var confirmHistory = false
  @ObservedObject var p: Preferences

  var body: some View {
    Section(ui("General")) {
      InterfacePicker(p: p)
      Toggle(ui("Launch at login"), isOn: Binding(get: { p.login }, set: { p.setLogin($0) }))
      if !p.loginNote.isEmpty {
        Text(p.loginNote).font(.callout).foregroundStyle(.secondary)
        Button(ui("Open Login Items")) { SMAppService.openSystemSettingsLoginItems() }
      }
      Toggle(ui("Automatically copy translation"), isOn: $p.o.autoCopy)
        .help(ui("Copy only the final text of each new translation."))
      Toggle(
        ui("Keep history after quitting"),
        isOn: Binding(
          get: { p.o.save },
          set: { enabled in
            if !enabled && !p.history.isEmpty { confirmHistory = true } else { p.o.save = enabled }
          })
      )
      .alert(ui("Stop keeping history after quitting?"), isPresented: $confirmHistory) {
        Button(ui("Cancel"), role: .cancel) {}
        Button(ui("Turn Off"), role: .destructive) { p.o.save = false }
      } message: {
        Text(
          ui("This removes the saved copy of Recent History. You can still use it until you quit.")
        )
      }
      CollectionSettings(collection: p.collection)
      Button(ui("Set Up Hanasou!…")) { p.openSetup?() }.disabled(p.working || p.lab.testing)
    }
    UpdateSettings(updates: p.updates)
  }
}

struct SettingsPresentation: ViewModifier {
  @ObservedObject var p: Preferences

  func body(content: Content) -> some View {
    content.sheet(item: $p.sheet, onDismiss: {
      let completion = p.afterProviderDismissal
      p.afterProviderDismissal = nil
      completion?()
    }) { sheet in
      switch sheet {
      case .profile:
        if let draft = p.editingProvider { ProviderEditor(p: p, draft: draft) }
      case .cloud:
        CloudSettings(p: p)
      case .ollama:
        VStack(spacing: 0) {
          HStack {
            Text(ui(sheet.rawValue)).font(.title2.bold())
            Spacer()
            Button(ui("Done")) { p.sheet = nil }.keyboardShortcut(.cancelAction)
          }.padding(18)
          Divider()
          Form { OllamaManager(p: p, lib: p.library) }.formStyle(.grouped)
        }.frame(width: 550, height: 480).tint(SettingsView.accent)
      }
    }
  }
}

enum ProviderHelp {
  static var test: String { ui("Sends a sample translation and may use API quota.") }
}

struct ProviderSheet<Content: View>: View {
  let title: String
  let guide: String?
  let height: CGFloat
  @ViewBuilder var content: () -> Content

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text(title).font(.title2.bold()).lineLimit(1)
        Spacer()
        if let guide, let url = URL(string: guide) {
          Link(ui("Setup Guide ↗"), destination: url).fixedSize()
        }
      }.padding(16)
      Divider()
      Form { content() }.formStyle(.grouped)
    }.frame(width: 550, height: height).tint(SettingsView.accent)
  }
}

struct InterfacePicker: View {
  @ObservedObject var p: Preferences

  var body: some View {
    Picker(ui("App language"), selection: $p.interfaceLanguage) {
      ForEach(InterfaceLanguage.allCases, id: \.self) { language in
        Text(verbatim: language.title).tag(language)
      }
    }
  }
}
