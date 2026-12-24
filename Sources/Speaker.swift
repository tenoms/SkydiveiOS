import AVFoundation
import NaturalLanguage

/// Reads the assistant's replies aloud, one at a time: in Siri's voice when it is available, otherwise in the system's.
@MainActor final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
  var usesSiri = true
  /// Told which voice is speaking and what it leaves behind, for the log.
  var onVoice: ((String) -> Void)?
  /// Whether the microphone would currently pick up our own voice. It always expires by itself, so a
  /// callback the system never delivers cannot leave the assistant deaf.
  var isEchoing: Bool { now < echoUntil }

  private static let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
  private let engine = AVAudioEngine(), player = AVAudioPlayerNode()
  private let synthesizer = AVSpeechSynthesizer()
  private var queue = [String](), current: String?
  private var siri: SVSiriSpeech?, converter: AVAudioConverter?, utterance: AVSpeechUtterance?
  private var audible = false, synthesized = false, unplayed = 0
  private var turn = 0
  private var echoUntil: TimeInterval = 0, deadline: TimeInterval = 0
  private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

  override init() {
    super.init()
    synthesizer.delegate = self
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: Self.format)
  }

  func say(_ text: String) {
    guard text.contains(where: { $0.isLetter || $0.isNumber }), text != queue.last ?? current else { return }
    if current != nil, now > deadline { silence() }  // the last sentence got lost, for instance in a change of headphones
    queue.append(text)
    next()
  }

  func stop() {
    queue.removeAll()
    silence()
    if isEchoing { echoUntil = now + 0.6 }
  }

  /// "zh-CN" for anything containing Chinese characters, even around English names.
  static func language(of text: String) -> String {
    if text.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) { return "zh-CN" }
    let code = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? "zh-CN"
    return AVSpeechSynthesisVoice(language: code)?.language ?? "zh-CN"
  }

  // MARK: One sentence

  private func next() {
    guard current == nil, !queue.isEmpty else { return }
    let text = queue.removeFirst()
    current = text
    turn += 1
    deadline = now + 6 + 0.5 * Double(text.count)
    usesSiri ? speakAsSiri(text) : speakAsSystem(text)
  }

  private func silence() {
    turn += 1
    current = nil
    utterance = nil
    siri?.cancel()
    siri = nil
    player.stop()
    engine.stop()
    synthesizer.stopSpeaking(at: .immediate)
  }

  private func began(_ voice: String) {
    // Headphones and hands-free sets keep our voice out of the microphone, so the user can talk over it.
    let isolated = AVAudioSession.sharedInstance().currentRoute.outputs.contains { [.headphones, .bluetoothHFP].contains($0.portType) }
    echoUntil = isolated ? 0 : now + 2 + 0.5 * Double(current?.count ?? 0)
    appLog.notice("SPEAK \(voice, privacy: .public) characters=\(self.current?.count ?? 0) isolated=\(isolated)")
    onVoice?(voice)
  }

  /// `ringing` covers what the room and the output buffers still play after the last sound.
  private func ended(ringing: TimeInterval) {
    if isEchoing { echoUntil = now + ringing }
    current = nil
    next()
    if current == nil { engine.stop() }
  }

  // MARK: Siri

  private func speakAsSiri(_ text: String) {
    let turn = turn
    (audible, synthesized, unplayed, converter) = (false, false, 0, nil)
    siri = SVSiriSpeech(text: text, language: Self.language(of: text), onAudio: { [weak self] in self?.play($0) }, onFinish: { [weak self] error, cached in
      guard let self else { return }
      if !self.audible { return self.replaceSiri(error?.localizedDescription ?? "没有声音") }
      if cached { self.onVoice?("系统缓存里留有这句话的音频") }
      self.synthesized = true
      if self.unplayed == 0 { self.ended(ringing: 0.6) }
    })
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
      if let self, self.turn == turn, !self.audible, self.utterance == nil { self.replaceSiri("没有响应") }
    }
  }

  private func replaceSiri(_ reason: String) {
    siri?.cancel()
    siri = nil
    appLog.notice("Siri voice unavailable: \(reason, privacy: .public)")
    if let current { speakAsSystem(current) }
  }

  private func play(_ audio: AVAudioBuffer) {
    guard let pcm = decode(audio) else { return }
    if !audible {
      do { try engine.start() } catch { return replaceSiri(error.localizedDescription) }
      player.stop()  // after an engine restart the node still believes it is playing, and would stay silent
      player.play()
      audible = true
      began("Siri 嗓音")
    }
    let turn = turn
    unplayed += 1
    player.scheduleBuffer(pcm, completionCallbackType: .dataPlayedBack) { [weak self] _ in
      DispatchQueue.main.async {
        guard let self, self.turn == turn else { return }
        self.unplayed -= 1
        if self.synthesized, self.unplayed == 0 { self.ended(ringing: 0.6) }
      }
    }
  }

  private func decode(_ audio: AVAudioBuffer) -> AVAudioPCMBuffer? {
    if converter == nil { converter = AVAudioConverter(from: audio.format, to: Self.format) }
    let packets = (audio as? AVAudioCompressedBuffer)?.packetCount ?? (audio as? AVAudioPCMBuffer)?.frameLength ?? 0
    let frames = Double(packets * max(1, audio.format.streamDescription.pointee.mFramesPerPacket))
    guard let pcm = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(frames * 48_000 / audio.format.sampleRate) + 1024) else { return nil }
    var used = false
    converter?.convert(to: pcm, error: nil) { _, status in
      status.pointee = used ? .noDataNow : .haveData
      defer { used = true }
      return used ? nil : audio
    }
    return pcm.frameLength > 0 ? pcm : nil
  }

  // MARK: System voice

  private func speakAsSystem(_ text: String) {
    let utterance = AVSpeechUtterance(string: text), language = Self.language(of: text)
    // The best one installed: enhanced voices are an optional download.
    utterance.voice = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language && $0.quality != .default }
      .max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: language)
    utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.1
    self.utterance = utterance
    synthesizer.speak(utterance)
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) { report(utterance, started: true) }
  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { report(utterance, started: false) }
  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { report(utterance, started: false) }

  private nonisolated func report(_ utterance: AVSpeechUtterance, started: Bool) {
    let id = ObjectIdentifier(utterance)
    DispatchQueue.main.async {
      guard let expected = self.utterance, ObjectIdentifier(expected) == id else { return }
      if started { return self.began("系统嗓音") }
      self.utterance = nil
      self.ended(ringing: 0.3)  // these voices already end in half a second of silence
    }
  }
}
