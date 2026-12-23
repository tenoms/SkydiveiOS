import Foundation
import UIKit

typealias Message = [String: Any]

struct AppError: LocalizedError {
  let text: String
  init(_ text: String) { self.text = text }
  var errorDescription: String? { text }
}

struct PhoneScreen {
  let bounds: CGRect
  let videoWidth: Int
  let videoHeight: Int

  init(maxLongEdge: CGFloat = 960) {
    let b = UIScreen.main.bounds
    self.bounds = b
    let longest = max(b.width, b.height, 1)
    let scale = min(1.0, maxLongEdge / longest)
    self.videoWidth = max(16, Int((b.width * scale) / 16) * 16)
    self.videoHeight = max(16, Int((b.height * scale) / 16) * 16)
  }

  func normalizedPoint(x: Double, y: Double) -> (nx: Double, ny: Double) {
    let nx = max(0, min(1, x / Double(max(1, videoWidth))))
    let ny = max(0, min(1, y / Double(max(1, videoHeight))))
    return (nx, ny)
  }

  func screenPoint(x: Double, y: Double) -> CGPoint {
    let p = normalizedPoint(x: x, y: y)
    return CGPoint(x: p.nx * bounds.width, y: p.ny * bounds.height)
  }
}

struct Activity: Equatable {
  private(set) var title = "", previousTitle = "", active = false
  private(set) var queued = 0, paused = 0, completed = 0
  private(set) var queuedTitles: [String] = []
  private var fallback = ""
  var visible: Bool { active || !fallback.isEmpty }
  var displayTitle: String { !title.isEmpty ? title : (fallback.isEmpty ? "正在处理任务" : fallback) }

  mutating func update(_ value: String, active: Bool, queued: Int = 0, paused: Int = 0,
                       completed: Int = 0, previousTitle: String = "", queuedTitles: [String] = []) {
    self.active = active
    let clean = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    if !self.title.isEmpty && clean != self.title { self.previousTitle = self.title }
    else if !previousTitle.isEmpty { self.previousTitle = previousTitle }
    title = active ? clean : ""
    self.queued = queued
    self.paused = paused
    self.completed = completed
    self.queuedTitles = queuedTitles
    fallback = ""
  }

  mutating func expireFallback() { fallback = "" }

  mutating func observe(_ command: Message) {
    guard title.isEmpty, let kind = command["type"] as? String else { return }
    switch kind {
    case "computer.click": fallback = "正在点击"
    case "computer.drag": fallback = "正在拖动"
    case "computer.scroll": fallback = "正在滑动"
    case "computer.text": fallback = "正在输入文字"
    case "computer.hotkey", "computer.press", "computer.symbolic_hotkey": fallback = "正在按键"
    case "computer.annotations.clear": fallback = "正在清除标注"
    default:
      if kind.hasPrefix("computer.ink") || kind == "computer.label" { fallback = "正在标注屏幕" }
      else { fallback = "正在操作手机" }
    }
  }
}

extension Message {
  func num(_ key: String) -> Double? {
    guard let raw = self[key] else { return nil }
    return Self.decodeNumber(raw)
  }

  static func decodeNumber(_ raw: Any) -> Double? {
    if let n = raw as? NSNumber { return n.doubleValue }
    if let s = raw as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
    if let d = raw as? [String: Any] {
      if let abs = d["absolute"] { return decodeNumber(abs) }
      if let rel = d["relative"] { return decodeNumber(rel) }
    }
    return nil
  }

  static func decodePoint(_ raw: Any) -> (Double, Double)? {
    if let d = raw as? [String: Any], let x = d["x"].flatMap(decodeNumber), let y = d["y"].flatMap(decodeNumber) {
      return (x, y)
    }
    if let a = raw as? [Any], a.count >= 2, let x = decodeNumber(a[0]), let y = decodeNumber(a[1]) {
      return (x, y)
    }
    if let s = raw as? String {
      let parts = s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      if parts.count >= 2, let x = Double(parts[0]), let y = Double(parts[1]) {
        return (x, y)
      }
    }
    return nil
  }
}
