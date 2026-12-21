import Foundation

// No saved prompts or profiles. The only endpoint used is the verified local Ollama model.
@MainActor func checkTuning() async throws {
  let api = LocalAPI.shared
  var o = Options()
  print(
    "case\tmode\ttags_ms\tshow_ms\tchat_ms\tload_ms\tprompt_tokens\toutput_tokens\tfinish\toutput")
  func trial(
    _ name: String, _ text: String, _ mode: String, system: String,
    context: Int? = nil, limit: Int = 384, temperature: Double = 0.2, keep: String? = nil
  ) async throws {
    let start = VoiceTiming.now
    guard try await api.models().contains(where: { $0.name == o.model }) else {
      throw Failure.message("Missing default local model.")
    }
    let listed = VoiceTiming.now
    try await api.check(o.model)
    let checked = VoiceTiming.now
    var body = Ollama.body(text, o, system: system)
    var options: [String: Any] = ["temperature": temperature, "num_predict": limit, "seed": 42]
    options["num_ctx"] = context
    body["options"] = options
    body["keep_alive"] = keep
    let reply: [String: Any]
    do {
      reply = try await api.request("chat", body)
    } catch Failure.message(let detail) where name == "glossary" && detail.contains("context size")
    {
      print("# context rejected", mode, detail)
      return
    }
    let end = VoiceTiming.now
    guard let message = reply["message"] as? [String: Any],
      let answer = message["content"] as? String, !answer.isEmpty
    else { throw Failure.translation }
    let load = (reply["load_duration"] as? NSNumber)?.doubleValue ?? 0
    let times = [listed - start, checked - listed, end - checked, load / 1e9].map {
      String(format: "%.2f", $0 * 1000)
    }
    let usage = Usage.ollama(reply)
    let result = answer.replacingOccurrences(of: "\n", with: " / ").replacingOccurrences(
      of: "\t", with: " ")
    let fields =
      [name, mode] + times + [
        String(usage.input ?? -1), String(usage.output ?? -1),
        reply["done_reason"] as? String ?? "unknown", result,
      ]
    print(fields.joined(separator: "\t"))
    fflush(stdout)
  }

  let cases = [
    ("stutter", "Gue gue mau makan dulu."),
    ("emphasis", "Jangan, jangan pergi!"),
    ("name", "Besok jam 9 malam aku nggak bisa main sama Veyra."),
    ("uncertain", "Kayaknya aku telat 15 menit, bilang ke Nara ya."),
    ("game", "Gue lagi main veteran."),
    ("sample", "Halo, apakah suara saya terdengar jelas?"),
    ("negative", "Aku belum bayar 37 ribu ke Zerva."),
    ("repair", "Besok aku aku ke Bandung jam 7 pagi."),
  ]
  for (label, text) in cases {
    try await trial(label, text, "before", system: o.fill(o.prompt))
  }
  for preset in PromptPreset.builtIns {
    o.presets.select(preset.id)
    for (label, text) in cases {
      try await trial(label, text, preset.id, system: o.system())
    }
    for (label, text) in [cases[1], cases[2], cases[6]] {
      try await trial(label, text, preset.id + "-reviewed", system: o.system(.reviewed))
    }
  }
  o = Options()
  let glossary =
    "For the name Veyra use ベイラ.\n"
    + (1...200).map { "Code \($0) means room \($0)." }.joined(separator: "\n")
  let extended = glossary + "\n" + o.system()
  let long = (1...20).map { "Hari ke-\($0), aku harus membeli \($0) buku untuk Nara." }.joined(
    separator: " ")
  for ctx in [2048, 4096] {
    for t in [0.1, 0.2] {
      let mode = "\(ctx)-\(t)"
      for (label, text) in [cases[0], cases[2], cases[4], cases[5]] {
        try await trial(
          label, text, mode, system: o.system(), context: ctx, temperature: t, keep: "10m")
      }
      try await trial(
        "glossary", cases[2].1, mode, system: extended, context: ctx, temperature: t, keep: "10m")
    }
    for limit in [192, 384] {
      try await trial(
        "long", "Aku mau bercerita. " + long, "\(ctx)-\(limit)", system: o.system(), context: ctx,
        limit: limit)
    }
  }
  for keep in ["5m", "10m", nil] {
    try await trial("residency", cases[5].1, keep ?? "default", system: o.system(), keep: keep)
    let running = try await api.request("ps")["models"] as? [[String: Any]]
    if let model = running?.first(where: { $0["name"] as? String == o.model }) {
      print(
        "# residency", keep ?? "default", model["expires_at"] ?? "unknown", "context",
        model["context_length"] ?? "unknown")
    }
  }
}
