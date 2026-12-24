import AVFoundation

/// Every touch, key press and outgoing message, in the order the app produced them.
var events = [String]()

enum HID {
  enum Phase { case down, move, up }
  static var onUserTouch: (() -> Void)?
  static func touch(_ phase: Phase, _ x: Double, _ y: Double) { events.append("\(phase) " + String(format: "%.2f,%.2f", x, y)) }
  static func key(_ usage: UInt32, down: Bool) { events.append(String(format: "key%@%02X", down ? "+" : "-", usage)) }
  static func pressHome() { events.append("home") }
  static func openAppSwitcher() { events.append("switcher") }
  static func watchUser(_ callback: (() -> Void)?) { onUserTouch = callback }
}

/// A service that never answers our offer, but whose messages the test makes up.
final class Peer {
  enum Event { case opened, closed, message(String) }
  final class Clock {
    var count = 1, needsRestart = false
    func remembers(_ captured: UInt64) -> Bool { captured > 1 }  // 1 stands for a forgotten frame
  }
  final class Voice {
    func push(_ data: Data) {}
    func clear() {}
  }
  static weak var current: Peer?
  let clock = Clock(), voice = Voice(), isLost = false
  var onEvent: (Event) -> Void = { _ in }

  init() throws { Self.current = self }
  func offer() async throws -> String { try await Task.sleep(nanoseconds: 3_600_000_000_000); return "" }
  func accept(_ answer: String) async throws {}
  func show(_ frame: CVPixelBuffer) {}
  func send(_ json: Data) { events.append(String(decoding: json, as: UTF8.self)) }
  func roundTrip() async -> Double? { nil }
  func close() {}
}

final class Microphone {
  static func isAllowed() async -> Bool { true }
  func start(_ send: @escaping (Data) -> Void) throws {}
  func mute() {}
  func stop() {}
}

/// The latest sentence handed to Siri, waiting for the test to play the speech service.
final class SiriSentence {
  static var text = "", onAudio: (AVAudioBuffer) -> Void = { _ in }, onFinish: (Error?, Bool) -> Void = { _, _ in }
  init(_ text: String, language: String, onAudio: @escaping (AVAudioBuffer) -> Void, onFinish: @escaping (Error?, Bool) -> Void) {
    (Self.text, Self.onAudio, Self.onFinish) = (text, onAudio, onFinish)
  }
  func cancel() {}
}
