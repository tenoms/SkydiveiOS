import AVFoundation
import CoreVideo

final class ScreenCapture {
  private let queue = DispatchQueue(label: "io.github.tenoms.skydive-ios.capture", qos: .userInitiated)
  private var timer: DispatchSourceTimer?
  private let screen: PhoneScreen
  private let fps: Int
  private let onPixelBuffer: (CVPixelBuffer) -> Void
  private var stopped = false
  private var lastEmitNs: UInt64 = 0

  init(screen: PhoneScreen, fps: Int = 6, onPixelBuffer: @escaping (CVPixelBuffer) -> Void) {
    self.screen = screen
    self.fps = max(1, min(15, fps))
    self.onPixelBuffer = onPixelBuffer
  }

  func start() {
    stopped = false
    let t = DispatchSource.makeTimerSource(queue: queue)
    let intervalMs = max(66, Int(round(1000.0 / Double(fps))))
    t.schedule(deadline: .now(), repeating: .milliseconds(intervalMs))
    t.setEventHandler { [weak self] in
      guard let self, !self.stopped else { return }
      let nowNs = DispatchTime.now().uptimeNanoseconds
      // A still screen is resent once a second so the assistant always has a recent frame to act on.
      let still = nowNs - self.lastEmitNs <= 1_000_000_000
      guard let frame = SVCaptureScreenPixelBuffer(self.screen.videoWidth, self.screen.videoHeight, still) else { return }
      self.lastEmitNs = nowNs
      self.onPixelBuffer(frame)
    }
    timer = t
    t.resume()
  }

  func stop() {
    stopped = true
    timer?.cancel()
    timer = nil
  }
}

final class AudioKeepAlive {
  private var silentPlayer: AVAudioPlayer?

  func activatePlaybackOnly() {
    let session = AVAudioSession.sharedInstance()
    try? session.setCategory(.playback, options: [.mixWithOthers])
    try? session.setActive(true)
    if silentPlayer == nil {
      let wav = Self.makeSilentWAV()
      silentPlayer = try? AVAudioPlayer(data: wav)
      silentPlayer?.numberOfLoops = -1
    }
    silentPlayer?.play()
  }

  func activatePlayAndRecord() throws {
    silentPlayer?.stop()
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers])
    try session.setPreferredSampleRate(24000)
    try session.setActive(true)
  }

  func deactivate() {
    silentPlayer?.stop()
    silentPlayer = nil
  }

  private static func makeSilentWAV() -> Data {
    let sr: UInt32 = 8000, frames: UInt32 = 8000, dataLen = frames * 2
    var data = Data(count: Int(44 + dataLen))
    data.withUnsafeMutableBytes { raw in
      let p = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
      func w(_ off: Int, _ s: String) { let b = Array(s.utf8); for i in 0..<b.count { p[off + i] = b[i] } }
      func u32(_ off: Int, _ v: UInt32) { var le = v.littleEndian; memcpy(p + off, &le, 4) }
      func u16(_ off: Int, _ v: UInt16) { var le = v.littleEndian; memcpy(p + off, &le, 2) }
      w(0, "RIFF"); u32(4, 36 + dataLen); w(8, "WAVEfmt "); u32(16, 16)
      u16(20, 1); u16(22, 1); u32(24, sr); u32(28, sr * 2); u16(32, 2); u16(34, 16)
      w(36, "data"); u32(40, dataLen)
    }
    return data
  }
}

final class VoiceInput {
  private let engine = AVAudioEngine()

  func start(_ send: @escaping (Data) -> Void) throws {
    let node = engine.inputNode
    let format = node.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0,
          let out = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24000, channels: 1, interleaved: false),
          let conv = AVAudioConverter(from: format, to: out) else {
      throw AppError("无法初始化麦克风输入。")
    }
    node.installTap(onBus: 0, bufferSize: 960, format: format) { buffer, _ in
      let cap = AVAudioFrameCount(ceil(Double(buffer.frameLength) * out.sampleRate / format.sampleRate) + 32)
      guard let res = AVAudioPCMBuffer(pcmFormat: out, frameCapacity: cap) else { return }
      var used = false, err: NSError?
      conv.convert(to: res, error: &err) { _, st in
        if used { st.pointee = .noDataNow; return nil }
        used = true; st.pointee = .haveData; return buffer
      }
      guard err == nil, let ch = res.int16ChannelData, res.frameLength > 0 else { return }
      send(Data(bytes: ch[0], count: Int(res.frameLength) * 2))
    }
    engine.prepare()
    try engine.start()
  }

  func stop() {
    engine.stop()
    engine.inputNode.removeTap(onBus: 0)
  }
}
