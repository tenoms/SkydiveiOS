import LiveKitWebRTC

/// Writes each frame's capture time into the video, so the assistant can say which picture a command answers.
final class FrameClock {
  var needsRestart = false  // asks the encoder to start over; if it notices one frame later, that does no harm
  private let lock = NSLock(), start = DispatchTime.now().uptimeNanoseconds
  private let base = UInt64(Date().timeIntervalSince1970 * 1000) + 2_208_988_800_000  // NTP counts from 1900
  private var total = 0, recent = [UInt64]()

  var count: Int { lock.withLock { total } }
  func remembers(_ captured: UInt64) -> Bool { lock.withLock { recent.contains(captured) } }
  func forget() { lock.withLock { recent = [] } }

  func stamp(_ frame: Data) -> Data {
    let elapsed = (DispatchTime.now().uptimeNanoseconds - start) / 1000
    let captured = lock.withLock {
      recent = recent.suffix(63) + [max((recent.last ?? 0) + 1, base + elapsed / 1000)]
      total += 1
      return recent.last!
    }
    // The message goes in front of the picture itself, after any parameter sets.
    let bytes = [UInt8](frame), codes = bytes.indices.dropLast(3).lazy.filter { bytes[$0] == 0 && bytes[$0 + 1] == 0 && bytes[$0 + 2] == 1 }
    guard let picture = codes.first(where: { (1...5).contains(bytes[$0 + 3] & 0x1F) }) else { return frame }
    var stamped = frame
    stamped.insert(contentsOf: Self.message(captured, elapsed), at: frame.startIndex + (picture > 0 && bytes[picture - 1] == 0 ? picture - 1 : picture))
    return stamped
  }

  /// An H.264 SEI message as the service expects it: a fixed id, "STIME", version 3, NTP time, microseconds and flags.
  static func message(_ ntp: UInt64, _ elapsed: UInt64) -> [UInt8] {
    var raw: [UInt8] = [0x05, 0x28, 0x76, 0x8B, 0xB5, 0x8B, 0x6D, 0x65, 0x47, 0x3F, 0xA6, 0x8D] + Array("STIME".utf8) + [3]
    for (value, bytes) in [(ntp / 1000, 4), (((ntp % 1000) << 32 + 999) / 1000, 4), (elapsed, 8), (1 << 63, 8)] {
      for shift in (0..<bytes).reversed() { raw.append(UInt8(truncatingIfNeeded: value >> UInt64(shift * 8))) }
    }
    // Two zeros must not be followed by a small byte, or they would read as the start of the next message.
    let escaped = raw.reduce(into: [UInt8]()) { out, byte in out += out.suffix(2) == [0, 0] && byte <= 3 ? [3, byte] : [byte] }
    return [0, 0, 0, 1, 6] + escaped + [0x80]
  }
}

/// The hardware encoder with capture times added. It restarts itself after three failures, or when asked to.
final class TimedEncoder: LKRTCVideoEncoderH264 {
  private let clock: FrameClock
  private var callback: RTCVideoEncoderCallback?, settings: LKRTCVideoEncoderSettings?, cores: Int32 = 1, failures = 0

  init(_ info: LKRTCVideoCodecInfo, _ clock: FrameClock) {
    self.clock = clock
    super.init(codecInfo: info)
  }

  override func setCallback(_ callback: RTCVideoEncoderCallback?) {
    self.callback = callback.map { [clock] deliver in { image, info in
      image.buffer = clock.stamp(image.buffer)
      return deliver(image, info)
    } }
    super.setCallback(self.callback)
  }

  override func startEncode(with settings: LKRTCVideoEncoderSettings, numberOfCores cores: Int32) -> Int {
    (self.settings, self.cores, clock.needsRestart, failures) = (settings, cores, false, 0)
    return super.startEncode(with: settings, numberOfCores: cores)
  }

  override func setBitrate(_ bitrate: UInt32, framerate: UInt32) -> Int32 {
    settings?.startBitrate = bitrate  // where a restart picks up
    settings?.maxFramerate = max(1, framerate)
    return super.setBitrate(bitrate, framerate: framerate)
  }

  override func encode(_ frame: LKRTCVideoFrame, codecSpecificInfo info: (any LKRTCCodecSpecificInfo)?, frameTypes: [NSNumber]) -> Int {
    if clock.needsRestart, let settings {
      _ = super.release()
      super.setCallback(callback)  // releasing the encoder also drops this
      appLog.error("Encoder restarted: \(self.startEncode(with: settings, numberOfCores: self.cores))")
    }
    let result = super.encode(frame, codecSpecificInfo: info, frameTypes: frameTypes)
    failures = result == 0 ? 0 : failures + 1
    if failures == 3 { (clock.needsRestart, failures) = (true, 0) }
    return result
  }
}

final class TimedEncoderFactory: LKRTCVideoEncoderFactoryH264 {
  private let clock: FrameClock
  init(_ clock: FrameClock) { self.clock = clock }
  override func createEncoder(_ info: LKRTCVideoCodecInfo) -> (any LKRTCVideoEncoder)? { TimedEncoder(info, clock) }
}
