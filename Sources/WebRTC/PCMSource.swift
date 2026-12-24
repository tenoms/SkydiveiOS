import LiveKitWebRTC

/// What WebRTC takes for the microphone: it plays back the 24 kHz mono PCM it is given, so WebRTC never opens the real one.
final class PCMSource: NSObject, LKRTCAudioDevice {
  let deviceInputSampleRate = 24_000.0, inputIOBufferDuration = 0.01, inputNumberOfChannels = 1, inputLatency = 0.01
  let deviceOutputSampleRate = 24_000.0, outputIOBufferDuration = 0.01, outputNumberOfChannels = 1, outputLatency = 0.01
  private(set) var isInitialized = false, isPlayoutInitialized = false, isPlaying = false, isRecordingInitialized = false, isRecording = false
  private weak var delegate: (any LKRTCAudioDeviceDelegate)?
  private let queue = DispatchQueue(label: "skydive.webrtc.audio")
  private var timer: DispatchSourceTimer?, pcm = Data(), time = AudioTimeStamp()

  /// Keeps at most one second.
  func push(_ data: Data) { queue.async { self.pcm = (self.pcm + data).suffix(48_000) } }
  func clear() { queue.async { self.pcm.removeAll() } }

  /// Hands over the next ten milliseconds, padded with silence.
  private func tick() {
    let piece = pcm.prefix(480)
    pcm = pcm.dropFirst(480)
    var samples = piece + Data(count: 480 - piece.count), flags = AudioUnitRenderActionFlags()
    time.mFlags = .sampleTimeValid
    samples.withUnsafeMutableBytes { bytes in
      var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: 480, mData: bytes.baseAddress))
      _ = delegate?.deliverRecordedData(&flags, &time, 0, 240, &list, nil, nil)
    }
    time.mSampleTime += 240
  }

  func initialize(with delegate: any LKRTCAudioDeviceDelegate) -> Bool { (self.delegate, isInitialized) = (delegate, true); return true }
  func initializePlayout() -> Bool { isPlayoutInitialized = true; return true }
  func initializeRecording() -> Bool { isRecordingInitialized = true; return true }
  func startPlayout() -> Bool { isPlaying = true; return true }
  func stopPlayout() -> Bool { isPlaying = false; return true }
  func startRecording() -> Bool {
    timer?.cancel()
    timer = DispatchSource.makeTimerSource(queue: queue)
    timer?.schedule(deadline: .now(), repeating: 0.01, leeway: .milliseconds(1))
    timer?.setEventHandler { [weak self] in self?.tick() }
    timer?.resume()
    isRecording = true
    return true
  }
  func stopRecording() -> Bool {
    timer?.cancel()
    isRecording = false
    return true
  }
  func terminateDevice() -> Bool {
    isInitialized = false
    return stopRecording() && stopPlayout()
  }
}
