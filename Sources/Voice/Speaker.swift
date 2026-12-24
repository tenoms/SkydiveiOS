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
  var isSpeaking: Bool { current != nil && now < deadline }

  private static let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
  private let engine = AVAudioEngine(), player = AVAudioPlayerNode(), synthesizer = AVSpeechSynthesizer(), loudness = Loudness()
  private var queue = [String](), current: String?, turn = 0, echoUntil = 0.0, deadline = 0.0
  private var utterance: AVSpeechUtterance?, siri: SiriSentence?, converter: AVAudioConverter?  // which exists once Siri can be heard
  /// The synthesis itself, and each piece still to be played.
  private var pending = 0 { didSet { if oldValue == 1, pending == 0 { ended(ringing: 0.6) } } }
  private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

  override init() {
    super.init()
    synthesizer.delegate = self
    [player, loudness.limiter].forEach(engine.attach)
    engine.connect(player, to: loudness.limiter, format: Self.format)
    engine.connect(loudness.limiter, to: engine.mainMixerNode, format: Self.format)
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
    return NLLanguageRecognizer.dominantLanguage(for: text).flatMap { AVSpeechSynthesisVoice(language: $0.rawValue)?.language } ?? "zh-CN"
  }

  private func next() {
    guard current == nil, !queue.isEmpty else { return }
    let text = queue.removeFirst()
    (current, turn, deadline) = (text, turn + 1, now + 6 + 0.5 * Double(text.count))
    usesSiri ? speakAsSiri(text) : speakAsSystem(text)
  }

  private func silence() {
    siri?.cancel()
    (current, turn, siri, utterance) = (nil, turn + 1, nil, nil)
    player.stop()
    engine.stop()
    synthesizer.stopSpeaking(at: .immediate)
  }

  private func began(_ voice: String) {
    // Headphones and hands-free sets keep our voice out of the microphone, so the user can talk over it.
    let isolated = AVAudioSession.sharedInstance().currentRoute.outputs.contains { [.headphones, .bluetoothHFP].contains($0.portType) }
    echoUntil = isolated ? 0 : now + 2 + 0.5 * Double(current?.count ?? 0)
    onVoice?(voice)
  }

  /// `ringing` covers what the room and the output buffers still play after the last sound.
  private func ended(ringing: TimeInterval) {
    if isEchoing { echoUntil = now + ringing }
    current = nil
    next()
    if current == nil { engine.stop() }
  }

  private func speakAsSiri(_ text: String) {
    (converter, pending) = (nil, 1)
    siri = SiriSentence(text, language: Self.language(of: text), onAudio: { [weak self] in self?.play($0) }, onFinish: { [weak self] error, kept in
      guard let self else { return }
      if self.converter == nil { return self.replaceSiri(error?.localizedDescription ?? "没有声音") }
      if kept { self.onVoice?("系统缓存里留有这句话的音频") }
      self.pending -= 1
    })
    after(3) { [weak self, turn] in
      if let self, self.turn == turn, self.converter == nil, self.utterance == nil { self.replaceSiri("没有响应") }
    }
  }

  private func replaceSiri(_ reason: String) {
    siri?.cancel()
    siri = nil
    appLog.notice("Siri voice unavailable: \(reason, privacy: .public)")
    if let current { speakAsSystem(current) }
  }

  private func play(_ audio: AVAudioBuffer) {
    let isFirst = converter == nil
    if isFirst {
      do { try engine.start() } catch { return replaceSiri(error.localizedDescription) }
      converter = AVAudioConverter(from: audio.format, to: Self.format)
      player.stop()  // after an engine restart the node still believes it is playing, and would stay silent
      player.play()
    }
    let pcm = converter?.feed(audio)
    pcm.map(loudness.hear)
    if isFirst { began("Siri 嗓音" + (loudness.gain < 1 ? "" : "，放大 \(Int(loudness.gain)) dB")) }
    guard let pcm else { return }
    pending += 1
    player.scheduleBuffer(pcm, completionCallbackType: .dataPlayedBack) { [weak self, turn] _ in
      DispatchQueue.main.async { if self?.turn == turn { self?.pending -= 1 } }
    }
  }

  private func speakAsSystem(_ text: String) {
    let utterance = AVSpeechUtterance(string: text), language = Self.language(of: text)
    // The best one installed: enhanced voices are an optional download.
    utterance.voice = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language && $0.quality != .default }
      .max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: language)
    utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.1
    self.utterance = utterance
    synthesizer.speak(utterance)
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) { report(utterance, ended: false) }
  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { report(utterance, ended: true) }
  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { report(utterance, ended: true) }

  private nonisolated func report(_ utterance: AVSpeechUtterance, ended: Bool) {
    let id = ObjectIdentifier(utterance)
    DispatchQueue.main.async {
      guard let current = self.utterance, ObjectIdentifier(current) == id else { return }
      if !ended { return self.began("系统嗓音") }
      self.utterance = nil
      self.ended(ringing: 0.3)  // these voices already end in half a second of silence
    }
  }
}

extension AVAudioConverter {
  /// Converts one piece of a longer stream.
  func feed(_ piece: AVAudioBuffer) -> AVAudioPCMBuffer? {
    let packets = (piece as? AVAudioCompressedBuffer)?.packetCount ?? (piece as? AVAudioPCMBuffer)?.frameLength ?? 0
    let frames = Double(packets * max(1, inputFormat.streamDescription.pointee.mFramesPerPacket)) * outputFormat.sampleRate / inputFormat.sampleRate
    guard let pcm = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(frames) + 1024) else { return nil }
    var used = false
    convert(to: pcm, error: nil) { _, status in
      status.pointee = used ? .noDataNow : .haveData
      defer { used = true }
      return used ? nil : piece
    }
    return pcm.frameLength > 0 ? pcm : nil
  }
}
