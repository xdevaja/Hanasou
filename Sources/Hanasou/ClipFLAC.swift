import AVFoundation

enum ClipFLAC {
  static func encode(_ samples: [Float], directory: URL) throws -> Data {
    guard !samples.isEmpty, samples.count <= 16000 * 31, samples.allSatisfy({ $0.isFinite }) else {
      throw CocoaError(.fileWriteUnknown)
    }
    // Unlink before writing any speech. Only the open handles can access the clip.
    let url = directory.appendingPathComponent(UUID().uuidString + ".flac")
    defer { try? FileManager.default.removeItem(at: url) }
    let settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
      AVEncoderBitDepthHintKey: 16,
    ]
    let handle: FileHandle = try autoreleasepool {
      let file = try AVAudioFile(
        forWriting: url, settings: settings, commonFormat: .pcmFormatInt16, interleaved: true)
      let handle = try FileHandle(forReadingFrom: url)

      try FileManager.default.removeItem(at: url)
      let frames = AVAudioFrameCount(samples.count)
      guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
        let out = buffer.int16ChannelData?[0]
      else { throw CocoaError(.fileWriteUnknown) }
      buffer.frameLength = frames
      for (i, x) in samples.enumerated() {
        out[i] = Int16(clamping: Int((max(-1, min(1, x)) * 32768).rounded()))
      }
      try file.write(from: buffer)
      return handle
    }
    defer { try? handle.close() }
    guard let data = try handle.readToEnd(), data.starts(with: "fLaC".utf8) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return data
  }
}
