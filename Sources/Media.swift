import AVFoundation
import CoreVideo
import Foundation
import os.log

private let mediaLog = OSLog(subsystem: "io.github.tenoms.skydive-ios", category: "media")

final class ScreenCapture {
  private let queue = DispatchQueue(label: "io.github.tenoms.skydive-ios.capture", qos: .userInitiated)
  private var timer: DispatchSourceTimer?
  private let screen: PhoneScreen
  private let fps: Int
  private let onPixelBuffer: (CVPixelBuffer) -> Void
  private var stopped = false
  private var lastEmitNs: UInt64 = 0
  private var emitted = 0
  private var missed = 0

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
      let forceEmit = (nowNs - self.lastEmitNs) > 1_000_000_000
      var dirty: Int = -1
      if let pb = SVCaptureScreenPixelBuffer(self.screen.videoWidth, self.screen.videoHeight, !forceEmit, &dirty) {
        self.lastEmitNs = nowNs
        self.emitted += 1
        if self.emitted == 1 || self.emitted % 20 == 0 {
          os_log("[SkydiveiOS] CAPTURE emitted=%d missed=%d dirty=%d size=%dx%d", log: mediaLog, type: .default,
                 self.emitted, self.missed, dirty, self.screen.videoWidth, self.screen.videoHeight)
        }
        self.onPixelBuffer(pb)
      } else {
        self.missed += 1
        if self.missed == 1 || self.missed % 20 == 0 {
          os_log("[SkydiveiOS] CAPTURE_SKIP emitted=%d missed=%d dirty=%d", log: mediaLog, type: .default,
                 self.emitted, self.missed, dirty)
        }
      }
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
  private var noiseFloor = 0.008, level = 0.0

  func start(_ send: @escaping (Data, Double) -> Void) throws {
    let node = engine.inputNode
    let format = node.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0,
          let out = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24000, channels: 1, interleaved: false),
          let conv = AVAudioConverter(from: format, to: out) else {
      throw AppError("无法初始化麦克风输入。")
    }
    node.installTap(onBus: 0, bufferSize: 960, format: format) { [weak self] buffer, _ in
      let cap = AVAudioFrameCount(ceil(Double(buffer.frameLength) * out.sampleRate / format.sampleRate) + 32)
      guard let res = AVAudioPCMBuffer(pcmFormat: out, frameCapacity: cap) else { return }
      var used = false, err: NSError?
      conv.convert(to: res, error: &err) { _, st in
        if used { st.pointee = .noDataNow; return nil }
        used = true; st.pointee = .haveData; return buffer
      }
      guard err == nil, let ch = res.int16ChannelData, res.frameLength > 0 else { return }
      let count = Int(res.frameLength)
      var sum = 0.0
      for i in 0..<count { let v = Double(ch[0][i]) / 32768.0; sum += v * v }
      let rms = sqrt(sum / Double(count))
      var env = min(1, rms * 10)
      if let self {
        self.noiseFloor = rms < self.noiseFloor ? self.noiseFloor * 0.92 + rms * 0.08 : min(0.05, self.noiseFloor * 0.998 + rms * 0.002)
        let target = min(1, max(0, (rms - self.noiseFloor * 1.4) * 14))
        self.level += (target - self.level) * (target > self.level ? 0.55 : 0.16)
        env = self.level
      }
      send(Data(bytes: ch[0], count: count * 2), env)
    }
    engine.prepare()
    try engine.start()
  }

  func stop() {
    engine.stop()
    engine.inputNode.removeTap(onBus: 0)
  }
}
