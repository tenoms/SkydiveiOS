import UIKit

/// Plays the assistant's commands back as touches and keystrokes, strictly one after another.
@MainActor final class PhoneActions {
  /// Raw values are the result statuses the service expects.
  enum Outcome: String { case done = "succeeded", invalid = "failed", stale = "skipped" }

  var onInterruption: (() -> Void)?, onTouch: ((CGPoint, UIColor) -> Void)?
  var heldModifiers: [String] { held.compactMap { [0xE0: "ctrl", 0xE1: "shift", 0xE2: "option", 0xE3: "cmd"][$0] } }
  /// Seconds until everything queued so far has finished playing.
  var remaining: TimeInterval { max(0, busyUntil - ProcessInfo.processInfo.systemUptime) }

  private let video: CGSize, enabled: Bool
  private var pointer: CGPoint?, dragging = false, held = [UInt32]()
  private var fingerDown: CGPoint?, keysDown = [UInt32]()  // what the system currently sees pressed
  private var busyUntil: TimeInterval = 0, generation = 0, lastUserTouch: TimeInterval = 0

  /// USB HID keyboard usages. Lock and volume keys are left out on purpose: together they can trigger Emergency SOS.
  private static let keys: [String: UInt32] = {
    var map: [String: UInt32] = ["enter": 0x28, "return": 0x28, "backspace": 0x2A, "delete": 0x2A, "tab": 0x2B, "space": 0x2C, " ": 0x2C,
                                 "pageup": 0x4B, "end": 0x4D, "pagedown": 0x4E, "right": 0x4F, "left": 0x50, "down": 0x51, "up": 0x52]
    for (first, characters) in [(0x04, "abcdefghijklmnopqrstuvwxyz1234567890"), (0x2D, "-=[]\\"), (0x33, ";'`,./")] {
      for (i, character) in characters.enumerated() { map[String(character)] = UInt32(first + i) }
    }
    return map
  }()
  private static let modifiers: [String: UInt32] = ["ctrl": 0xE0, "control": 0xE0, "shift": 0xE1, "option": 0xE2, "alt": 0xE2, "cmd": 0xE3, "command": 0xE3, "meta": 0xE3]

  init(video: CGSize, enabled: Bool) {
    (self.video, self.enabled) = (video, enabled)
    if enabled { HID.watchUser { [weak self] in self?.yieldToUser() } }
  }

  func stop() {
    releaseAll()
    HID.watchUser(nil)
  }

  /// `captured` is when the frame the assistant was looking at was taken.
  func execute(_ command: Message, captured: TimeInterval) -> Outcome {
    let kind = command.kind, target = target(command)
    switch kind {
    case "sleep", "wait": play(max(0, min(5, (command.num("ms") ?? 0) / 1000)))
    case _ where !enabled: return .invalid
    case "release": release(command["key"] as? String)
    case _ where captured <= lastUserTouch: return .stale
    case "move":
      guard let target else { return .invalid }
      if dragging, let pointer { slide(pointer, target, steps: 10, over: 0.18) } else { mark(target, .systemCyan) }
      pointer = target
    case "click", "drag":
      guard let p = target ?? pointer else { return .invalid }
      pointer = p
      mark(p, kind == "click" ? .systemBlue : .systemPurple)
      if kind == "drag" {  // finger down; move and release follow
        dragging = true
        touch(.down, p, for: 0.02)
        break
      }
      let long = ["right", "secondary"].contains(command.text("button")), double = (command.num("count") ?? command.num("clicks") ?? 1) >= 2
      for _ in 0..<(double && !long ? 2 : 1) {
        touch(.down, p, for: long ? 0.75 : 0.06)
        touch(.up, p, for: 0.08)
      }
    case "scroll":
      let dx = command.num("dx") ?? 0, dy = command.num("dy") ?? 0, w = video.width, h = video.height
      guard dx != 0 || dy != 0 else { return .invalid }
      let from = target ?? pointer ?? CGPoint(x: w * 0.5, y: h * 0.52), reach = { max(-0.42, min(0.42, $0 / 450 * 0.35)) }
      let to = CGPoint(x: max(w * 0.08, min(w * 0.92, from.x - reach(dx) * w)), y: max(h * 0.12, min(h * 0.88, from.y - reach(dy) * h)))
      touch(.down, from, for: 0.016)
      slide(from, to, steps: 17, over: 0.28) { $0 * $0 * (3 - 2 * $0) }
      touch(.up, to, for: 0.02)
    case "text":
      guard held.isEmpty, !command.text("text").isEmpty else { return .invalid }
      paste(command.text("text"))
    case "press", "hotkey", "symbolic_hotkey":
      guard let name = (command["key"] ?? command["character"] ?? command["name"]) as? String, press(name) else { return .invalid }
    case "hold":
      guard let key = Self.modifiers[command.text("key").lowercased()] else { return .invalid }
      if held.contains(key) { break }
      held.append(key)
      play(0.03) { [self] in send([key], down: true) }
    default: return .invalid
    }
    return .done
  }

  /// Queues one step behind everything already queued, so commands that arrive together never overlap or overtake each other.
  private func play(_ seconds: TimeInterval, _ step: @escaping () -> Void = {}) {
    let delay = remaining, turn = generation
    busyUntil = ProcessInfo.processInfo.systemUptime + delay + seconds
    after(delay) { [weak self] in if self?.generation == turn { step() } }
  }

  /// Cancels queued steps and lifts whatever is still pressed.
  private func releaseAll() {
    (generation, busyUntil, dragging, held) = (generation + 1, 0, false, [])
    if let fingerDown { touchNow(.up, fingerDown) }
    send(keysDown.reversed(), down: false)
  }

  private func yieldToUser() {
    lastUserTouch = Date().timeIntervalSince1970
    releaseAll()
    onInterruption?()
  }

  private func release(_ name: String?) {
    let keys = name.map { name in held.filter { $0 == Self.modifiers[name.lowercased()] } } ?? held
    held.removeAll(where: keys.contains)
    if name == nil, dragging, let pointer {
      dragging = false
      touch(.up, pointer, for: 0.03)
    }
    if !keys.isEmpty { play(0.03) { [self] in send(keys.reversed(), down: false) } }
  }

  /// Each coordinate is a plain number, {"absolute": n} or {"relative": n}.
  private func target(_ command: Message) -> CGPoint? {
    func axis(_ key: String, from current: CGFloat) -> CGFloat? {
      guard let parts = command[key] as? Message else { return command.num(key).map { CGFloat($0) } }
      return parts.num("absolute").map { CGFloat($0) } ?? parts.num("relative").map { current + $0 }
    }
    let from = pointer ?? CGPoint(x: video.width / 2, y: video.height / 2)
    guard let x = axis("x", from: from.x), let y = axis("y", from: from.y) else { return nil }
    return CGPoint(x: x, y: y)
  }

  private func touchNow(_ phase: HID.Phase, _ p: CGPoint) {
    HID.touch(phase, p.x / video.width, p.y / video.height)
    fingerDown = phase == .up ? nil : p
  }
  private func touch(_ phase: HID.Phase, _ p: CGPoint, for seconds: TimeInterval) { play(seconds) { [self] in touchNow(phase, p) } }
  private func mark(_ p: CGPoint, _ color: UIColor) { play(0) { [self] in onTouch?(p, color) } }

  private func slide(_ a: CGPoint, _ b: CGPoint, steps: Int, over seconds: TimeInterval, easing: (CGFloat) -> CGFloat = { $0 }) {
    for i in 1...steps {
      let t = easing(CGFloat(i) / CGFloat(steps))
      touch(.move, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), for: seconds / Double(steps))
    }
  }

  private func send(_ keys: [UInt32], down: Bool) {
    keys.forEach { HID.key($0, down: down) }
    keysDown = keysDown.filter { !keys.contains($0) } + (down ? keys : [])
  }

  private func stroke(_ key: UInt32, with modifiers: [UInt32]) {
    play(0.025) { [self] in send(modifiers, down: true) }
    play(0.045) { [self] in send([key], down: true) }
    play(0.03) { [self] in send([key] + modifiers.reversed(), down: false) }
  }

  private func paste(_ text: String) {
    play(0.08) { UIPasteboard.general.string = text }
    stroke(Self.keys["v"]!, with: [Self.modifiers["cmd"]!])
    play(0.25)  // let the app read the clipboard before anything else is typed
  }

  /// A key name, a single character, or a combination such as "cmd+a".
  private func press(_ name: String) -> Bool {
    switch name.lowercased() {
    case "home", "escape", "esc", "show_desktop": play(0.3, HID.pressHome)
    case "mission_control", "app_switcher": play(0.7, HID.openAppSwitcher)
    default:
      let parts = name.count == 1 ? [name] : name.split(separator: "+").map(String.init), last = parts.last ?? ""
      var modifiers = parts.dropLast().compactMap { Self.modifiers[$0.lowercased()] }
      guard modifiers.count + 1 == parts.count else { return false }
      if let key = Self.keys[last.lowercased()] {
        if last.count == 1, last != last.lowercased() { modifiers.append(Self.modifiers["shift"]!) }
        stroke(key, with: modifiers.filter { !held.contains($0) })
      } else if last.count == 1, modifiers.isEmpty, held.isEmpty {
        paste(last)  // symbols without a key of their own ("!", "，") go in like any other text
      } else { return false }
    }
    return true
  }
}
