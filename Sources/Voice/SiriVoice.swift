import AVFoundation

/// One sentence in the voice Siri is set to use, from the system's own speech service (private, checked on iOS 16).
/// It is always synthesized on the device, and the copy the service keeps on disk is removed while it is being written.
final class SiriSentence {
  private static let session = part("SiriTTSDaemonSession")?.init()
  private static let preferences = systemClass("AFPreferences", in: "AssistantServices", as: SpeechPart.Type.self)?.sharedPreferences()
  /// The service keeps its last 500 sentences here as replayable audio, without a time limit or a way to opt out.
  private static let cache = URL(fileURLWithPath: (NSHomeDirectoryForUser("mobile") ?? "") + "/Library/Caches/com.apple.sirittsd/SynthesisCache")
  private static var cached: Set<URL> { Set((try? FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)) ?? []) }
  private static func part(_ name: String) -> SpeechPart.Type? { systemClass(name, in: "SiriTTSService", as: SpeechPart.Type.self) }
  private var request: SpeechPart?, cancelled = false

  /// Audio arrives in pieces while the rest is still being synthesized. Everything is called on the main queue. Finishes with an error
  /// straight away when Siri has no voice for `language`; `kept` tells that the service's copy could not be found or removed.
  init(_ text: String, language: String, onAudio: @escaping (AVAudioBuffer) -> Void, onFinish: @escaping (_ error: Error?, _ kept: Bool) -> Void) {
    func deliver(_ block: @escaping () -> Void) { DispatchQueue.main.async { [weak self] in if self?.cancelled == false { block() } } }
    let siri = Self.preferences?.outputVoice, name = siri?.languageCode == language ? siri?.name : nil
    guard let session = Self.session, let voice = Self.part("SiriTTSSynthesisVoice")?.init(language: language, name: name),
          let request = Self.part("SiriTTSSynthesisRequest")?.init(text: text, voice: voice),
          request.responds(to: #selector(setter: SpeechPart.disableCompactVoice)) else {
      deliver { onFinish(issue("系统不支持"), false) }
      return
    }
    self.request = request
    request.disableCompactVoice = true  // report a missing Siri voice instead of quietly using a plainer one
    request.privacySensitive = true  // otherwise a hot phone or Low Power Mode sends the text to Apple's servers

    // The file appears just before the first audio. Unlinking it there costs nothing: the service goes on writing to
    // a file without a name, which is gone as soon as it is closed, even if this app does not live to see the end.
    // A sentence it already had comes back exactly as stored, which tells which of the earlier files it is.
    let earlier = Self.cached
    var kept = true
    func forget(_ stored: Data? = nil) {
      for file in kept ? Self.cached : [] where !earlier.contains(file) || stored.map({ (try? Data(contentsOf: file, options: .mappedIfSafe))?.range(of: $0) != nil }) == true {
        if (try? FileManager.default.removeItem(at: file)) != nil { kept = false }
      }
    }
    request.setDidGenerateAudio { audio in
      forget(audio.asbd.mFormatID == kAudioFormatOpus ? audio.audioData : nil)
      if let buffer = Self.buffer(audio) { deliver { onAudio(buffer) } }
    }
    session.synthesize(withRequest: request) { error in
      forget()
      deliver { [kept] in onFinish(error, kept) }
    }
  }

  /// Stops synthesis. Nothing is called back afterwards.
  func cancel() {
    cancelled = true
    if let request { Self.session?.cancel(withRequest: request) }
  }

  /// New sentences arrive as PCM, those already in the service's cache as Opus.
  private static func buffer(_ audio: SpeechPart) -> AVAudioBuffer? {
    var description = audio.asbd
    let data = audio.audioData as NSData, packets = AVAudioPacketCount(audio.packetCount)
    guard let format = AVAudioFormat(streamDescription: &description), data.length > 0, packets > 0 else { return nil }
    if description.mFormatID == kAudioFormatLinearPCM {
      let samples = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(data.length), mData: .init(mutating: data.bytes))
      return withUnsafePointer(to: AudioBufferList(mNumberBuffers: 1, mBuffers: samples)) { list in
        AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: list) { _ in _ = data }  // the buffer keeps the data alive
      }
    }
    let size = Int(packets) * MemoryLayout<AudioStreamPacketDescription>.stride
    guard let sizes = audio.packetDescriptions as NSData?, sizes.length >= size else { return nil }
    let packed = AVAudioCompressedBuffer(format: format, packetCapacity: packets, maximumPacketSize: data.length)
    data.getBytes(packed.data, length: data.length)
    sizes.getBytes(packed.packetDescriptions!, length: size)
    (packed.byteLength, packed.packetCount) = (UInt32(data.length), packets)
    return packed
  }
}

/// What is used of the classes in SiriTTSService and AssistantServices, all in one place.
@objc private protocol SpeechPart: NSObjectProtocol {
  init()
  func synthesize(withRequest request: SpeechPart, didFinish: @escaping (Error?) -> Void)
  func cancel(withRequest request: SpeechPart)
  init(text: String, voice: SpeechPart)
  var disableCompactVoice: Bool { get set }
  var privacySensitive: Bool { get set }
  func setDidGenerateAudio(_ block: @escaping (SpeechPart) -> Void)
  var asbd: AudioStreamBasicDescription { get }
  var audioData: Data { get }
  var packetDescriptions: Data? { get }
  var packetCount: Int { get }
  static func sharedPreferences() -> SpeechPart
  var outputVoice: SpeechPart? { get }
  init(language: String, name: String?)
  var languageCode: String? { get }
  var name: String? { get }
}
