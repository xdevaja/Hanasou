import AVFoundation
import SwiftUI

struct SpeechView: View {
  @ObservedObject var p: Preferences
  @ObservedObject var lab: SpeechLab
  var body: some View {
    switch p.speechPage {
    case .input: input
    case .engine:
      if #available(macOS 26, *) {
        Section {
          EnginePicker(p: p, lab: lab)
          if p.o.engine == .apple { AppleModelView(p: p) }
        }
      }
      if p.o.engine == .whisper { WhisperManager(p: p, lab: lab) }
    }
  }
  @ViewBuilder private var input: some View {
    Section(ui("Recording")) {
      Picker(ui("Microphone"), selection: $p.o.mic) {
        Text(ui("System default")).tag("")
        ForEach(p.mics) { Text($0.name).tag($0.id) }
        if !p.o.mic.isEmpty && !p.mics.contains(where: { $0.id == p.o.mic }) {
          Text(ui("Disconnected")).tag(p.o.mic)
        }
      }.disabled(lab.testing)
        .onAppear { p.monitorMicrophones(true) }
        .onDisappear { p.monitorMicrophones(false) }
      Toggle(ui("Show live transcription"), isOn: $p.o.livePreview)
        .help(ui("Show partial speech while recording."))
      Toggle(
        ui("Automatically translate after recording"),
        isOn: Binding(
          get: { !p.o.reviewTranscript }, set: { p.o.reviewTranscript = !$0 })
      )
      .help(ui("Turn off to replay and edit the transcript before pressing Return."))
    }
    Section(ui("Microphone Test")) {
      MicrophoneTest(p: p, lab: lab)
    }
  }
}
struct EnginePicker: View {
  @ObservedObject var p: Preferences
  @ObservedObject var lab: SpeechLab

  var body: some View {
    Picker(ui("Speech Engine"), selection: Binding(
      get: { p.o.engine }, set: { p.changeEngine?($0) })
    ) {
      ForEach(SpeechEngine.allCases, id: \.self) { engine in
        Text(verbatim: engine.rawValue).tag(engine)
      }
    }
    .disabled(p.working || p.loadingModel != nil || lab.downloading != nil)
  }
}

struct AppleModelView: View {
  @ObservedObject var p: Preferences

  var body: some View {
    HStack(spacing: 12) {
      if p.switching {
        ProgressView().controlSize(.small)
      } else {
        Image(systemName: p.appleState == .ready ? "checkmark.circle.fill" : "waveform")
          .foregroundStyle(p.appleState == .ready ? Color.green : Color.secondary)
      }
      VStack(alignment: .leading, spacing: 4) {
        Text(ui(p.o.source)).fontWeight(.medium)
        Text(p.speech).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      Spacer()
      if p.appleState == .missing || p.appleState == .failed {
        Button(p.appleState == .missing ? ui("Download") : ui("Retry")) {
          p.prepareApple?(true)
        }.disabled(p.working)
      }
    }
    .padding(.vertical, 3)
  }
}

struct WhisperManager: View {
  @ObservedObject var p: Preferences
  @ObservedObject var lab: SpeechLab
  var locked: Bool { p.working || p.switching }
  var body: some View {
    Section {
      if lab.available && !SpeechModel.catalog.contains(where: { $0.name == p.o.whisper }) {
        Text(ui("Using ") + p.o.whisper + ui(". Choose a model below to switch."))
      }
      ForEach(SpeechModel.catalog) { model in row(model) }
      if lab.failedModel != nil {
        Text(p.speech).foregroundStyle(.secondary)
      }
      if !lab.notice.isEmpty {
        Text(lab.notice).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    } header: {
      Text(ui("Speech Model"))
    }
    .onAppear { lab.refresh() }
  }
  @ViewBuilder func row(_ model: SpeechModel) -> some View {
    let name = model.name
    let active = p.o.whisper == name
    let selected = active && lab.available
    let exists = lab.installed.contains(name)
    let total = ModelFiles.bytes(name)
    let size = ModelFiles.displaySize(total)
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        Image(
          systemName: selected
            ? "checkmark.circle.fill" : exists ? "internaldrive" : "arrow.down.circle"
        ).font(.title3).foregroundStyle(selected ? Color.green : Color.secondary)
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 7) {
            Text(name).fontWeight(.semibold)
            Text(size).foregroundStyle(.secondary).monospacedDigit().font(.callout)
            if exists {
              Text(ui("Installed")).font(.caption).foregroundStyle(.secondary)
            }
          }
          Text(ui(model.detail)).font(.callout).foregroundStyle(.secondary)
        }
        Spacer()
        if lab.downloading == name {
          Button(ui("Cancel")) { lab.current?.cancel() }
        } else if p.loadingModel == name {
          ProgressView().controlSize(.small)
          Text(ui("Loading…"))
        } else if exists {
          if selected {
            Text(ui("Active")).fontWeight(.medium).foregroundStyle(.tint)
          } else {
            Button(lab.failedModel == name || active ? ui("Retry") : ui("Use")) {
              p.switchModel?(name)
            }.disabled(locked)
          }
          if !active {
            Button {
              lab.remove = name
            } label: {
              Image(systemName: "trash")
            }.disabled(locked).accessibilityLabel(ui("Delete ") + name).help(
              ui("Move ") + name + ui(" to Trash"))
          }
        } else {
          Button(ui("Download…")) { lab.action = name }.disabled(lab.downloading != nil)
        }
      }
      if lab.downloading == name {
        let fraction = Double(lab.bytes) / Double(max(total, 1))
        ProgressView(value: fraction).accessibilityLabel(name + ui(" download"))
        Text(
          lab.bytes == total
            ? ui("Verifying files…")
            : ui("%@ of %@  ·  %@%", ModelFiles.displaySize(lab.bytes), size, Int(fraction*100))
        ).monospacedDigit().font(.caption)
      }
    }.padding(.vertical, 3)
      .alert(
        ui("Download Whisper ") + name + "?",
        isPresented: Binding(get: { lab.action == name }, set: { if !$0 { lab.action = nil } })
      ) {
        Button(ui("Download")) {
          lab.download(name) { p.switchModel?(name) }
        }
        Button(ui("Cancel"), role: .cancel) {}
      } message: {
        Text(size)
      }
      .alert(
        ui("Move ") + name + ui(" to Trash?"),
        isPresented: Binding(get: { lab.remove == name }, set: { if !$0 { lab.remove = nil } })
      ) {
        Button(ui("Move to Trash"), role: .destructive) { lab.trash(name, active: p.o.whisper) }
        Button(ui("Cancel"), role: .cancel) {}
      }
  }
}
enum MicrophoneTestState {
  case recording, transcribing, permission, loading, unavailable, disconnected, idle

  init(_ p: Preferences) {
    if p.lab.recording {
      self = .recording
    } else if p.lab.testing {
      self = .transcribing
    } else if p.auth == .denied || p.auth == .restricted {
      self = .permission
    } else if p.switching {
      self = .loading
    } else if !p.lab.available {
      self = .unavailable
    } else if !p.o.mic.isEmpty && !p.mics.contains(where: { $0.id == p.o.mic }) {
      self = .disconnected
    } else {
      self = .idle
    }
  }
}

struct MicrophoneTest: View {
  @ObservedObject var p: Preferences
  @ObservedObject var lab: SpeechLab

  var body: some View {
    let state = MicrophoneTestState(p)
    switch state {
    case .idle, .recording, .transcribing:
      HStack(spacing: 16) {
        Text(ui("Input level"))
          .accessibilityValue(Text((state == .recording ? lab.level : 0).formatted(.percent)))
        InputMeter(level: state == .recording ? lab.level : 0)
        Button {
          lab.test?()
        } label: {
          Text(state == .recording ? "Stop" : ui("Test")).frame(width: 40)
        }
        .disabled(state == .transcribing || (state == .idle && p.working))
        .accessibilityLabel(state == .recording ? ui("Stop microphone test") : ui("Test microphone"))
      }
      if state == .recording {
        HStack(spacing: 10) {
          Circle().fill(.red).frame(width: 8, height: 8).accessibilityHidden(true)
          Text(ui("Listening…"))
          Spacer()
          Text(String(format: "%d:%02d", lab.seconds / 60, lab.seconds % 60))
            .monospacedDigit().foregroundStyle(.secondary)
          Button(ui("Cancel")) { lab.cancelTest?() }.buttonStyle(.link)
        }
      } else if state == .transcribing {
        progress(ui("Transcribing…"))
      } else if !lab.raw.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text(ui("Transcript")).foregroundStyle(.secondary)
            Spacer()
            Button(ui("Clear")) { lab.raw = "" }.buttonStyle(.link)
          }
          Text(lab.raw).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
      } else if !lab.detail.isEmpty {
        Text(lab.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    case .permission:
      HStack {
        Text(ui("Microphone access required"))
        Spacer()
        Button(ui("Open Microphone Settings")) {
          NSWorkspace.shared.open(
            URL(
              string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
          )
        }
      }
    case .loading:
      progress(ui("Loading speech model…"))
    case .unavailable:
      HStack {
        Text(p.o.engine == .apple ? p.speech : (lab.installed.isEmpty ? ui("Speech model required") : ui("Speech model unavailable")))
        Spacer()
        Button(ui("Engine…")) { p.speechPage = .engine }
      }
    case .disconnected:
      Text(ui("Reconnect your microphone or choose another input."))
    }
  }

  private func progress(_ title: String) -> some View {
    HStack {
      ProgressView().controlSize(.small)
      Text(title).foregroundStyle(.secondary)
    }
  }
}

private struct InputMeter: View {
  let level: Double
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private let segments = 24

  var body: some View {
    let active = Int((level * Double(segments)).rounded())
    HStack(spacing: 3) {
      ForEach(0..<segments, id: \.self) { index in
        RoundedRectangle(cornerRadius: 2)
          .fill(index < active ? Color.green : Color.primary.opacity(0.13))
      }
    }
    .frame(height: 10)
    .animation(reduceMotion ? nil : .linear(duration: 0.06), value: active)
    .accessibilityHidden(true)
  }
}
