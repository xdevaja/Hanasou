import SwiftUI

extension DatasetUse {
  var displayName: String {
    switch self {
    case .training: ui("Training")
    case .evaluation: ui("Testing")
    case .excluded: ui("Excluded")
    }
  }

  var explanation: String {
    switch self {
    case .training: ui("Use this example to teach the model.")
    case .evaluation: ui("Use this example to measure model accuracy.")
    case .excluded: ui("Keep this example in Training Examples without exporting it.")
    }
  }
}

struct ExampleSheet: Identifiable {
  enum Mode: String {
    case details = "Example Details"
    case usage = "Example Usage"
  }
  let example: Example
  let mode: Mode
  var id: String { example.id.uuidString + mode.rawValue }
}

struct ExampleDetails: View {
  @Environment(\.dismiss) private var dismiss
  @ObservedObject var collection: LocalCollection
  let original: Example
  let mode: ExampleSheet.Mode
  @EditorState private var row: Example
  @EditorState private var saving = false
  @EditorState private var error = false

  init(_ sheet: ExampleSheet, collection: LocalCollection) {
    self.collection = collection
    self.original = sheet.example
    self.mode = sheet.mode
    _row = EditorState(initialValue: sheet.example)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(ui(mode.rawValue)).font(.title2.bold())
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          Text(verbatim: row.transcript).font(.headline)
          if let output = row.translation { Text(verbatim: output.text) }
          Divider()
          if mode == .usage {
            usageOptions
          } else {
            if !row.isTyped {
              Text(ui("Original transcript")).font(.headline)
              Text(verbatim: row.original)
              Text(verbatim: row.whisper ?? row.speechEngine?.rawValue ?? ui("Voice")).foregroundStyle(.secondary)
            }
            if let output = row.translation {
              Text(ui("Submitted text")).font(.headline)
              Text(verbatim: output.input)
              Text(ui("Original response")).font(.headline)
              Text(verbatim: output.raw)
              Divider()
              Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow {
                  Text(ui("Provider"))
                  Text(verbatim: output.providerTitle)
                }
                GridRow {
                  Text("Model")
                  Text(verbatim: output.modelTitle)
                }
                if let source = output.source {
                  if let requested = source.requestedModel, let reported = source.reportedModel,
                    requested != reported
                  {
                    GridRow {
                      Text(ui("Requested"))
                      Text(verbatim: requested)
                    }
                  }
                  if let prior = source.fallbackFrom {
                    GridRow {
                      Text(ui("Fallback from"))
                      Text(ui(prior.rawValue))
                    }
                  }
                  GridRow {
                    Text("Preset")
                    Text(verbatim: source.presetName)
                  }
                  if !row.isTyped {
                    GridRow {
                      Text(ui("Speech cleanup"))
                      Text(
                        source.reviewedInput
                          ? ui("Bypassed for reviewed input")
                          : source.cleanupApplied ? ui("Requested") : ui("Off"))
                    }
                  }
                }
                GridRow {
                  Text(ui("Saved review"))
                  Text(row.translationStatus?.title ?? ui("Unavailable"))
                }
              }
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
      }
      if error { Text(ui("Couldn’t save. Reopen the example and try again.")) }
      HStack {
        Spacer()
        Button(mode == .usage ? ui("Cancel") : ui("Done")) { dismiss() }.keyboardShortcut(.cancelAction)
        if mode == .usage {
          Button(ui("Save")) {
            saving = true
            Task {
              if await collection.prepare(row, replacing: original) {
                dismiss()
              } else {
                error = true
                saving = false
              }
            }
          }.keyboardShortcut(.defaultAction).disabled(row == original)
        }
      }
    }.padding(20).frame(width: 470, height: mode == .usage ? 310 : 440).disabled(saving)
  }

  private var usageOptions: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let lock = row.frozenSplit {
        Text(
          ui("This example is already assigned to ") + lock.displayName
            + ui(". You can still exclude it from future exports."))
        Toggle(
          ui("Exclude from export"),
          isOn: Binding(
            get: { row.allocation == .excluded },
            set: { row.allocation = $0 ? .excluded : lock }))
      } else {
        Picker(ui("Use for"), selection: $row.allocation) {
          Text(ui("Automatic (Recommended)")).tag(DatasetUse?.none)
          ForEach(DatasetUse.allCases, id: \.self) {
            Text($0 == .excluded ? ui("Exclude from export") : $0.displayName).tag(Optional($0))
          }
        }
        Text(
          row.allocation?.explanation
            ?? ui("Let Hanasou! decide. About 80% of example groups go to training and 20% to testing.")
        ).font(.callout)
      }
    }
  }
}
