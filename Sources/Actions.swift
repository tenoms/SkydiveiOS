import Foundation
import UIKit

@MainActor final class PhoneActions {
  let screen: PhoneScreen
  let enabled: Bool
  let overlay: GlobalOverlay?
  var onInterruption: (() -> Void)?
  private(set) var lastUserTouchTime: TimeInterval = 0
  private(set) var interrupted = false

  init(screen: PhoneScreen, control: Bool, overlay: GlobalOverlay?) {
    self.screen = screen
    self.enabled = control
    self.overlay = overlay
    if control {
      SVStartTouchMonitor { [weak self] _, _, isDown in
        guard isDown else { return }
        DispatchQueue.main.async {
          guard let self else { return }
          self.lastUserTouchTime = ProcessInfo.processInfo.systemUptime
          self.interrupted = true
          self.onInterruption?()
        }
      }
    }
  }

  func beginTask() { interrupted = false }
  func stop() { SVStopTouchMonitor() }

  func execute(_ cmd: Message, captured: Double) -> Bool {
    guard enabled, let kind = cmd["type"] as? String else { return false }
    // Drop stale commands if user touched screen since the screenshot was captured.
    let nowWall = Date().timeIntervalSince1970
    let age = nowWall - captured
    if age > 0 && lastUserTouchTime > 0 && (ProcessInfo.processInfo.systemUptime - lastUserTouchTime) < age {
      interrupted = true
      return false
    }
    interrupted = false

    switch kind {
    case "computer.release":
      return true

    case "computer.move":
      if let pt = extractPoint(cmd) {
        let p = screen.screenPoint(x: pt.0, y: pt.1)
        overlay?.showRipple(at: p, color: .systemCyan)
      }
      return true

    case "computer.click":
      guard let pt = extractPoint(cmd) else { return false }
      let norm = screen.normalizedPoint(x: pt.0, y: pt.1)
      overlay?.showRipple(at: screen.screenPoint(x: pt.0, y: pt.1), color: .systemBlue)
      let clicks = Int(cmd.num("count") ?? cmd.num("clicks") ?? 1)
      let button = (cmd["button"] as? String ?? "left").lowercased()
      if button == "right" || button == "secondary" {
        SVLongPressNormalized(norm.nx, norm.ny, 0.75)
      } else if clicks >= 2 {
        SVDoubleTapNormalized(norm.nx, norm.ny)
      } else {
        SVTapNormalized(norm.nx, norm.ny, 0.06)
      }
      return true

    case "computer.drag":
      guard let from = extractPoint(cmd, xKey: "from_x", yKey: "from_y", nested: "start") ?? extractFirstPathPoint(cmd),
            let to = extractPoint(cmd, xKey: "to_x", yKey: "to_y", nested: "end") ?? extractLastPathPoint(cmd) else { return false }
      let p1 = screen.normalizedPoint(x: from.0, y: from.1)
      let p2 = screen.normalizedPoint(x: to.0, y: to.1)
      let dur = max(0.18, min(1.8, (cmd.num("duration_ms") ?? 380) / 1000.0))
      SVSwipeNormalized(p1.nx, p1.ny, p2.nx, p2.ny, dur)
      overlay?.showRipple(at: screen.screenPoint(x: to.0, y: to.1), color: .systemPurple)
      return true

    case "computer.scroll":
      let pt = extractPoint(cmd) ?? (Double(screen.videoWidth) * 0.5, Double(screen.videoHeight) * 0.52)
      let dy = cmd.num("delta_y") ?? cmd.num("dy") ?? cmd.num("y_delta") ?? 0
      let dx = cmd.num("delta_x") ?? cmd.num("dx") ?? cmd.num("x_delta") ?? 0
      let start = screen.normalizedPoint(x: pt.0, y: pt.1)
      // Natural finger direction: positive scroll-down moves finger UP (smaller y).
      let stepY = max(-0.42, min(0.42, (dy == 0 && dx == 0) ? -0.32 : (dy / 450.0) * 0.35))
      let stepX = max(-0.42, min(0.42, (dx / 450.0) * 0.35))
      let endX = max(0.08, min(0.92, start.nx - stepX))
      let endY = max(0.12, min(0.88, start.ny - stepY))
      SVSwipeNormalized(start.nx, start.ny, endX, endY, 0.28)
      return true

    case "computer.text":
      guard let text = cmd["text"] as? String, !text.isEmpty else { return false }
      UIPasteboard.general.string = text
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
        SVSendPasteShortcut()
      }
      return true

    case "computer.hotkey", "computer.press", "computer.symbolic_hotkey":
      let key = ((cmd["key"] as? String) ?? (cmd["name"] as? String) ?? "").lowercased()
      let keys = (cmd["keys"] as? [String])?.map { $0.lowercased() } ?? []
      let joined = ([key] + keys).joined(separator: "+")
      if joined.contains("home") || key == "escape" || key == "esc" || joined.contains("show_desktop") {
        SVPressHome(); return true
      }
      if joined.contains("mission_control") || joined.contains("switcher") || joined.contains("app_switcher") {
        SVOpenAppSwitcher(); return true
      }
      if joined.contains("lock") { SVPressLock(); return true }
      if joined.contains("volume_up") { SVPressVolume(true); return true }
      if joined.contains("volume_down") { SVPressVolume(false); return true }
      if (keys.contains("command") || keys.contains("cmd") || keys.contains("meta")) && keys.contains("v") {
        SVSendPasteShortcut(); return true
      }
      if key == "enter" || key == "return" { SVSendASCIIKey(0x28, false); return true }
      if key == "backspace" || key == "delete" { SVSendASCIIKey(0x2A, false); return true }
      if key == "tab" { SVSendASCIIKey(0x2B, false); return true }
      if key == "space" { SVSendASCIIKey(0x2C, false); return true }
      if key.count == 1, let ch = key.unicodeScalars.first {
        return sendSingleChar(ch)
      }
      return false

    default:
      return false
    }
  }

  private func extractPoint(_ cmd: Message, xKey: String = "x", yKey: String = "y", nested: String = "point") -> (Double, Double)? {
    if let x = cmd.num(xKey), let y = cmd.num(yKey) { return (x, y) }
    if let d = cmd[nested] as? Message, let x = d.num("x"), let y = d.num("y") { return (x, y) }
    if let arr = cmd[nested] as? [Any], arr.count >= 2,
       let x = (arr[0] as? NSNumber)?.doubleValue, let y = (arr[1] as? NSNumber)?.doubleValue {
      return (x, y)
    }
    if let o = cmd["origin"] as? Message, let x = o.num("x"), let y = o.num("y") { return (x, y) }
    return nil
  }

  private func extractFirstPathPoint(_ cmd: Message) -> (Double, Double)? {
    guard let pts = cmd["points"] as? [Any], let first = pts.first else { return nil }
    if let d = first as? Message, let x = d.num("x"), let y = d.num("y") { return (x, y) }
    if let a = first as? [Any], a.count >= 2,
       let x = (a[0] as? NSNumber)?.doubleValue, let y = (a[1] as? NSNumber)?.doubleValue { return (x, y) }
    return nil
  }

  private func extractLastPathPoint(_ cmd: Message) -> (Double, Double)? {
    guard let pts = cmd["points"] as? [Any], let last = pts.last else { return nil }
    if let d = last as? Message, let x = d.num("x"), let y = d.num("y") { return (x, y) }
    if let a = last as? [Any], a.count >= 2,
       let x = (a[0] as? NSNumber)?.doubleValue, let y = (a[1] as? NSNumber)?.doubleValue { return (x, y) }
    return nil
  }

  private func sendSingleChar(_ scalar: UnicodeScalar) -> Bool {
    let v = scalar.value
    if v >= 97 && v <= 122 { SVSendASCIIKey(0x04 + (v - 97), false); return true }
    if v >= 65 && v <= 90 { SVSendASCIIKey(0x04 + (v - 65), true); return true }
    if v >= 49 && v <= 57 { SVSendASCIIKey(0x1E + (v - 49), false); return true }
    if v == 48 { SVSendASCIIKey(0x27, false); return true }
    return false
  }
}
