import os
import UIKit

typealias Message = [String: Any]

let appLog = Logger(subsystem: "io.github.tenoms.skydive-ios", category: "app")

struct AppError: LocalizedError {
  let text: String
  init(_ text: String) { self.text = text }
  var errorDescription: String? { text }
}

/// The portrait screen in points, and the size of the video sent to the service. Commands use video pixels.
struct PhoneScreen {
  let bounds: CGRect
  let videoWidth: Int
  let videoHeight: Int

  init(bounds: CGRect = UIScreen.main.fixedCoordinateSpace.bounds, maxLongEdge: CGFloat = 960) {
    self.bounds = bounds
    let scale = min(1, maxLongEdge / max(bounds.width, bounds.height, 1))
    videoWidth = max(16, Int(bounds.width * scale / 16) * 16)
    videoHeight = max(16, Int(bounds.height * scale / 16) * 16)
  }

  /// Video pixels to overlay points. Not clamped, so shapes may run off the edge without being distorted.
  func point(_ p: CGPoint) -> CGPoint {
    CGPoint(x: p.x * bounds.width / CGFloat(videoWidth), y: p.y * bounds.height / CGFloat(videoHeight))
  }

  /// Video pixels to the 0...1 range touch events use.
  func normalized(_ p: CGPoint) -> CGPoint {
    CGPoint(x: max(0, min(1, p.x / CGFloat(videoWidth))), y: max(0, min(1, p.y / CGFloat(videoHeight))))
  }
}

extension Message {
  /// A finite number, sent either as a number or as text.
  func num(_ key: String) -> Double? { Self.number(self[key]) }

  /// A pointer coordinate: a plain number, {"absolute": n} or {"relative": n}.
  func axis(_ key: String, from current: CGFloat) -> CGFloat? {
    guard let parts = self[key] as? Message else { return num(key).map { CGFloat($0) } }
    return parts.num("absolute").map { CGFloat($0) } ?? parts.num("relative").map { current + CGFloat($0) }
  }

  private static func number(_ raw: Any?) -> Double? {
    let value = (raw as? NSNumber)?.doubleValue ?? (raw as? String).flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    return value?.isFinite == true ? value : nil
  }
}
