import AVFoundation

/// Every touch, key press and outgoing message, in the order the app produced them.
var events = [String]()

enum HID {
  static let isAvailable = true
  static var onUserTouch: (() -> Void)?
  private static var fingers = [CGPoint]()
  private static func note(_ what: String) { events.append(what + fingers.map { String(format: " %.2f,%.2f", $0.x, $0.y) }.joined()) }
  static func press(_ places: [CGPoint]) { fingers = places; note("down") }
  static func slide(to places: [CGPoint], pace: [Double]) {
    precondition(places.count == fingers.count && pace.last == 1 && zip(pace, pace.dropFirst()).allSatisfy { $0 <= $1 }, "\(pace)")
    fingers = places
    note("move")
  }
  static func lift() {
    if !fingers.isEmpty { note("up") }
    fingers = []
  }
  static func letGo() { lift() }
  static func key(_ usage: UInt32, down: Bool) { events.append(String(format: "key%@%02X", down ? "+" : "-", usage)) }
  static func watchUser(_ callback: (() -> Void)?) { onUserTouch = callback }
}

/// A phone with a single app.
enum SpringBoard {
  static func go(to place: Destination) { events.append(place.rawValue) }
  static func open(_ app: String) { events.append("open \(app)") }
  static func app(named name: String) -> String? { name == "设置" ? "com.apple.Preferences" : nil }
}

/// What the hand would have felt.
enum Pulse {
  case tick, thump, alarm
  static var felt = [Pulse]()
  func play() { Self.felt.append(self) }
}

final class FrameClock {
  var count = 1, needsRestart = false
  func remembers(_ captured: UInt64) -> Bool { captured > 1 }  // 1 stands for a forgotten frame
  func forget() {}
}

/// A service that never answers our offer, but whose messages the test makes up.
final class Peer {
  enum Event { case opened, closed, message(String) }
  final class Voice {
    var isHeld = false, isOpen = false
    func push(_ data: Data) {}
    func clear() {}
    func hold() { isHeld = true }
    func open() { isOpen = true }
  }
  static weak var current: Peer?
  let voice = Voice(), isLost = false
  var onEvent: (Event) -> Void = { _ in }

  init(_ clock: FrameClock) throws { Self.current = self }
  func offer() async throws -> String { try await Task.sleep(nanoseconds: 3_600_000_000_000); return "" }
  func accept(_ answer: String) async throws {}
  func show(_ frame: CVPixelBuffer) {}
  func send(_ json: Data) { events.append(String(decoding: json, as: UTF8.self)) }
  struct Health { var delay: Double?, packets = 0, isConfirmed = false }
  func health() async -> Health { Health() }
  func close() {}
}

/// A microphone that records whatever the test says.
final class Microphone {
  static var send: ((Data) -> Void)?
  static func isAllowed() async -> Bool { true }
  func start(_ send: @escaping (Data) -> Void) throws { Self.send = send }
  func mute() { Self.send = nil }
  func stop() { Self.send = nil }

  /// A tenth of a second of 24 kHz speech with this peak, from 0 to 1, or of an almost silent room.
  static func sound(_ peak: Double = 0.0006) -> Data {
    (0..<2400).map { Int16(sin(Double($0) * 0.05) * peak * 32767) }.withUnsafeBytes { Data($0) }
  }
}

/// The latest sentence handed to Siri, waiting for the test to play the speech service.
final class SiriSentence {
  static var text = "", onAudio: (AVAudioBuffer) -> Void = { _ in }, onFinish: (Error?, Bool) -> Void = { _, _ in }
  init(_ text: String, language: String, onAudio: @escaping (AVAudioBuffer) -> Void, onFinish: @escaping (Error?, Bool) -> Void) {
    (Self.text, Self.onAudio, Self.onFinish) = (text, onAudio, onFinish)
  }
  func cancel() {}
}
