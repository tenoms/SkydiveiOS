import LiveKitWebRTC

/// The connection to the service: screen and voice go out, messages go both ways.
final class Peer: NSObject, LKRTCDataChannelDelegate {
  enum Event { case opened, closed, message(String) }

  var onEvent: (Event) -> Void = { _ in }  // on the main queue
  let clock = FrameClock(), voice = PCMSource()
  private let factory: LKRTCPeerConnectionFactory, connection: LKRTCPeerConnection, channel: LKRTCDataChannel, video: LKRTCVideoSource

  init(stun: String = "stun:stun.l.google.com:19302") throws {
    factory = LKRTCPeerConnectionFactory(encoderFactory: TimedEncoderFactory(clock), decoderFactory: LKRTCVideoDecoderFactoryH264(), audioDevice: voice)
    video = factory.videoSource(forScreenCast: true)
    let configuration = LKRTCConfiguration(), messages = LKRTCDataChannelConfiguration()
    configuration.iceServers = [LKRTCIceServer(urlStrings: [stun])]
    (configuration.bundlePolicy, configuration.sdpSemantics) = (.maxBundle, .unifiedPlan)
    (messages.isNegotiated, messages.channelId) = (true, 0)
    let plain = LKRTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
    guard let connection = factory.peerConnection(with: configuration, constraints: plain, delegate: nil),
          let channel = connection.dataChannel(forLabel: "", configuration: messages) else { throw issue("无法初始化 WebRTC 连接。") }
    connection.add(factory.audioTrack(with: factory.audioSource(with: nil), trackId: "audio0"), streamIds: ["stream0"])
    connection.add(factory.videoTrack(with: video, trackId: "video0"), streamIds: ["stream0"])
    (self.connection, self.channel) = (connection, channel)
    super.init()
    channel.delegate = self
  }

  /// An offer listing the network candidates found within 3.5 seconds.
  func offer() async throws -> String {
    let offer = try await connection.offer(for: .init(mandatoryConstraints: ["OfferToReceiveAudio": "true", "OfferToReceiveVideo": "false"], optionalConstraints: nil))
    try await connection.setLocalDescription(offer)
    for _ in 0..<70 where connection.iceGatheringState != .complete { try await Task.sleep(nanoseconds: 50_000_000) }
    return connection.localDescription?.sdp ?? offer.sdp
  }

  func accept(_ answer: String) async throws {
    try await connection.setRemoteDescription(.init(type: .answer, sdp: answer))
    connection.setBweMinBitrateBps(150_000, currentBitrateBps: 800_000, maxBitrateBps: 2_500_000)
  }

  func show(_ frame: CVPixelBuffer) {
    let time = Int64(DispatchTime.now().uptimeNanoseconds)
    video.capturer(.init(), didCapture: LKRTCVideoFrame(buffer: LKRTCCVPixelBuffer(pixelBuffer: frame), rotation: ._0, timeStampNs: time))
  }

  func send(_ json: Data) { if channel.readyState == .open { channel.sendData(.init(data: json, isBinary: false)) } }
  var isLost: Bool { connection.connectionState == .failed }

  /// Milliseconds to the service and back.
  func roundTrip() async -> Double? {
    await connection.statistics().statistics.values
      .filter { $0.type == "candidate-pair" && $0.values["state"] as? String == "succeeded" }
      .lazy.compactMap { $0.values["currentRoundTripTime"] as? Double }.first.map { ($0 * 10_000).rounded() / 10 }
  }

  /// Leaves a moment for the last messages to go out.
  func close() {
    onEvent = { _ in }
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25) { [self] in
      _ = voice.terminateDevice()
      channel.close()
      connection.close()
    }
  }

  private func report(_ event: Event) { DispatchQueue.main.async { self.onEvent(event) } }
  func dataChannel(_ channel: LKRTCDataChannel, didReceiveMessageWith buffer: LKRTCDataBuffer) { report(.message(String(decoding: buffer.data, as: UTF8.self))) }
  func dataChannelDidChangeState(_ channel: LKRTCDataChannel) {
    if channel.readyState == .open { report(.opened) } else if channel.readyState == .closed { report(.closed) }
  }
}
