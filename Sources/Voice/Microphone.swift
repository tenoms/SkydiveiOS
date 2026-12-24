import AVFoundation

/// The user's voice as 24 kHz mono PCM. While muted, silence is played instead, which keeps the app running in the background.
final class Microphone {
  private let session = AVAudioSession.sharedInstance()
  private var engine: AVAudioEngine?
  private lazy var silence: AVAudioPlayer? = {
    // One second of 8 kHz 16-bit mono, as a WAV file.
    let header: [UInt32] = [0x4646_4952, 16_036, 0x4556_4157, 0x2074_6D66, 16, 0x0001_0001, 8000, 16_000, 0x0010_0002, 0x6174_6164, 16_000]
    let player = try? AVAudioPlayer(data: header.withUnsafeBytes { Data($0) } + Data(count: 16_000))
    player?.numberOfLoops = -1
    return player
  }()

  static func isAllowed() async -> Bool {
    await withCheckedContinuation { answer in AVAudioSession.sharedInstance().requestRecordPermission { answer.resume(returning: $0) } }
  }

  func start(_ send: @escaping (Data) -> Void) throws {
    silence?.stop()
    try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers])
    try session.setPreferredSampleRate(24_000)
    try session.setActive(true)

    let engine = AVAudioEngine(), format = engine.inputNode.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0, let speech = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: false),
          let converter = AVAudioConverter(from: format, to: speech) else { throw issue("无法初始化麦克风输入。") }
    engine.inputNode.installTap(onBus: 0, bufferSize: 960, format: format) { buffer, _ in
      if let pcm = converter.feed(buffer), let samples = pcm.int16ChannelData { send(Data(bytes: samples[0], count: Int(pcm.frameLength) * 2)) }
    }
    try engine.start()
    self.engine = engine
  }

  func mute() {
    stop()
    try? session.setCategory(.playback, options: .mixWithOthers)
    try? session.setActive(true)
    silence?.play()
  }

  func stop() {
    engine?.stop()
    engine = nil
    silence?.stop()
  }
}
