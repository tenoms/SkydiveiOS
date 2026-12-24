import UIKit

/// Plays the assistant's commands back as touches and keystrokes, strictly one after another.
@MainActor final class PhoneActions {
  /// Raw values are the result statuses the service expects.
  enum Outcome: String { case done = "succeeded", invalid = "failed", stale = "skipped" }

  var onInterruption: (() -> Void)?
  var heldModifiers: [String] { held.compactMap { Self.modifierNames[$0] } }
  /// Seconds until everything queued so far has finished playing.
  var remaining: TimeInterval { max(0, busyUntil - ProcessInfo.processInfo.systemUptime) }

  private let screen: PhoneScreen
  private let enabled: Bool
  private let overlay: GlobalOverlay?
  private var pointer: CGPoint?  // video pixels
  private var dragging = false
  private var held = [UInt32]()
  private var fingerDown: CGPoint?, keysDown = [UInt32]()  // what the system currently sees pressed
  private var busyUntil: TimeInterval = 0
  private var generation = 0
  private var lastUserTouch: TimeInterval = 0

  /// USB HID keyboard usages. Lock and volume keys are left out on purpose: together they can trigger Emergency SOS.
  private static let keys: [String: UInt32] = {
    var map: [String: UInt32] = [
      "enter": 0x28, "return": 0x28, "backspace": 0x2A, "delete": 0x2A, "tab": 0x2B, "space": 0x2C, " ": 0x2C,
      "pageup": 0x4B, "end": 0x4D, "pagedown": 0x4E, "right": 0x4F, "left": 0x50, "down": 0x51, "up": 0x52,
    ]
    for (i, c) in "abcdefghijklmnopqrstuvwxyz1234567890".enumerated() { map[String(c)] = 0x04 + UInt32(i) }
    for (i, c) in "-=[]\\".enumerated() { map[String(c)] = 0x2D + UInt32(i) }
    for (i, c) in ";'`,./".enumerated() { map[String(c)] = 0x33 + UInt32(i) }
    return map
  }()
  private static let shift: UInt32 = 0xE1, command: UInt32 = 0xE3
  private static let modifiers: [String: UInt32] = [
    "ctrl": 0xE0, "control": 0xE0, "shift": shift, "option": 0xE2, "alt": 0xE2, "cmd": command, "command": command, "meta": command,
  ]
  private static let modifierNames: [UInt32: String] = [0xE0: "ctrl", shift: "shift", 0xE2: "option", command: "cmd"]

  init(screen: PhoneScreen, control: Bool, overlay: GlobalOverlay?) {
    self.screen = screen
    self.enabled = control
    self.overlay = overlay
    if control {
      SVStartTouchMonitor { [weak self] in
        DispatchQueue.main.async { self?.yieldToUser() }
      }
    }
  }

  func stop() {
    releaseAll()
    SVStopTouchMonitor()
  }

  /// `captured` is when the frame the assistant was looking at was taken.
  func execute(_ cmd: Message, captured: TimeInterval) -> Outcome {
    let kind = cmd["type"] as? String ?? ""
    if kind == "computer.sleep" || kind == "computer.wait" {
      play(max(0, min(5000, cmd.num("ms") ?? 0)) / 1000)
      return .done
    }
    guard enabled else { return .invalid }
    if kind == "computer.release" {
      release(cmd["key"] as? String)
      return .done
    }
    guard captured > lastUserTouch else { return .stale }

    switch kind {
    case "computer.move":
      guard let to = target(cmd) else { return .invalid }
      if dragging, let from = pointer {
        slide(from: from, to: to, steps: 10, over: 0.18)
      } else {
        ripple(at: to, .systemCyan)
      }
      pointer = to

    case "computer.click":
      guard let p = target(cmd) ?? pointer else { return .invalid }
      pointer = p
      ripple(at: p, .systemBlue)
      if ["right", "secondary"].contains(cmd["button"] as? String) {
        tap(p, hold: 0.75)
      } else {
        for _ in 0..<((cmd.num("count") ?? cmd.num("clicks") ?? 1) >= 2 ? 2 : 1) { tap(p, hold: 0.06) }
      }

    case "computer.drag":  // finger down; move and release follow
      guard let p = target(cmd) ?? pointer else { return .invalid }
      pointer = p
      dragging = true
      ripple(at: p, .systemPurple)
      play(0.02) { [self] in touch(.down, p) }

    case "computer.scroll":
      let dx = cmd.num("dx") ?? 0, dy = cmd.num("dy") ?? 0
      guard dx != 0 || dy != 0 else { return .invalid }
      let w = CGFloat(screen.videoWidth), h = CGFloat(screen.videoHeight)
      let from = target(cmd) ?? pointer ?? CGPoint(x: w * 0.5, y: h * 0.52)
      let reach = { (delta: Double) in CGFloat(max(-0.42, min(0.42, delta / 450 * 0.35))) }
      let to = CGPoint(x: max(w * 0.08, min(w * 0.92, from.x - reach(dx) * w)), y: max(h * 0.12, min(h * 0.88, from.y - reach(dy) * h)))
      play(0.016) { [self] in touch(.down, from) }
      slide(from: from, to: to, steps: 17, over: 0.28, eased: true)
      play(0.02) { [self] in touch(.up, to) }

    case "computer.text":
      guard held.isEmpty, let text = cmd["text"] as? String, !text.isEmpty else { return .invalid }
      paste(text)

    case "computer.press", "computer.hotkey", "computer.symbolic_hotkey":
      guard let name = (cmd["key"] ?? cmd["character"] ?? cmd["name"]) as? String, press(name) else { return .invalid }

    case "computer.hold":
      guard let name = cmd["key"] as? String, let usage = Self.modifiers[name.lowercased()] else { return .invalid }
      if !held.contains(usage) {
        held.append(usage)
        play(0.03) { [self] in key(usage, down: true) }
      }

    default: return .invalid
    }
    return .done
  }

  // MARK: Playback

  /// Queues one step behind everything already queued, so commands that arrive together never overlap or overtake each other.
  private func play(_ seconds: TimeInterval, _ step: @escaping () -> Void = {}) {
    let delay = remaining, turn = generation
    busyUntil = ProcessInfo.processInfo.systemUptime + delay + seconds
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
      if self?.generation == turn { step() }
    }
  }

  /// Cancels queued steps and lifts whatever is still pressed.
  private func releaseAll() {
    generation += 1
    busyUntil = 0
    dragging = false
    held.removeAll()
    if let fingerDown { touch(.up, fingerDown) }
    keysDown.reversed().forEach { key($0, down: false) }
  }

  private func yieldToUser() {
    lastUserTouch = Date().timeIntervalSince1970
    releaseAll()
    onInterruption?()
  }

  private func release(_ name: String?) {
    let keys = name.map { [Self.modifiers[$0.lowercased()]].compactMap { $0 } } ?? held
    held.removeAll { keys.contains($0) }
    if name == nil, dragging, let p = pointer {
      dragging = false
      play(0.03) { [self] in touch(.up, p) }
    }
    if !keys.isEmpty { play(0.03) { [self] in keys.reversed().forEach { key($0, down: false) } } }
  }

  // MARK: Touches

  private func target(_ cmd: Message) -> CGPoint? {
    let from = pointer ?? CGPoint(x: screen.videoWidth / 2, y: screen.videoHeight / 2)
    guard let x = cmd.axis("x", from: from.x), let y = cmd.axis("y", from: from.y) else { return nil }
    return CGPoint(x: x, y: y)
  }

  private func touch(_ phase: SVTouchPhase, _ p: CGPoint) {
    let n = screen.normalized(p)
    SVSendTouch(phase, n.x, n.y)
    fingerDown = phase == .up ? nil : p
  }

  private func tap(_ p: CGPoint, hold: TimeInterval) {
    play(hold) { [self] in touch(.down, p) }
    play(0.08) { [self] in touch(.up, p) }
  }

  private func slide(from a: CGPoint, to b: CGPoint, steps: Int, over seconds: TimeInterval, eased: Bool = false) {
    for i in 1...steps {
      let t = CGFloat(i) / CGFloat(steps), k = eased ? t * t * (3 - 2 * t) : t
      play(seconds / Double(steps)) { [self] in touch(.move, CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)) }
    }
  }

  private func ripple(at p: CGPoint, _ color: UIColor) {
    play(0) { [self] in overlay?.showRipple(at: p, color: color) }
  }

  // MARK: Keys

  private func key(_ usage: UInt32, down: Bool) {
    SVSendKey(usage, down)
    keysDown.removeAll { $0 == usage }
    if down { keysDown.append(usage) }
  }

  private func stroke(_ usage: UInt32, with mods: [UInt32]) {
    play(0.025) { [self] in mods.forEach { key($0, down: true) } }
    play(0.045) { [self] in key(usage, down: true) }
    play(0.03) { [self] in
      key(usage, down: false)
      mods.reversed().forEach { key($0, down: false) }
    }
  }

  private func paste(_ text: String) {
    play(0.08) { UIPasteboard.general.string = text }
    stroke(Self.keys["v"]!, with: [Self.command])
    play(0.25)  // let the app read the clipboard before anything else is typed
  }

  /// A key name, a single character, or a combination such as "cmd+a".
  private func press(_ name: String) -> Bool {
    switch name.lowercased() {
    case "home", "escape", "esc", "show_desktop":
      play(0.3) { SVPressHome() }
      return true
    case "mission_control", "app_switcher":
      play(0.7) { SVOpenAppSwitcher() }
      return true
    default: break
    }
    var parts = name.count == 1 ? [name] : name.split(separator: "+").map(String.init)
    guard let last = parts.popLast() else { return false }
    var mods = parts.compactMap { Self.modifiers[$0.lowercased()] }
    guard mods.count == parts.count else { return false }
    if let usage = Self.keys[last.lowercased()] {
      if last.count == 1, last != last.lowercased() { mods.append(Self.shift) }
      stroke(usage, with: mods.filter { !held.contains($0) })
      return true
    }
    // Symbols without a key of their own ("!", "，") are pasted like any other text.
    guard last.count == 1, mods.isEmpty, held.isEmpty else { return false }
    paste(last)
    return true
  }
}
