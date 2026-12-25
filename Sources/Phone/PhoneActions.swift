import UIKit

/// Plays the assistant's commands back as touches and keystrokes, strictly one after another.
@MainActor final class PhoneActions {
  /// Raw values are the result statuses the service expects.
  enum Outcome: String { case done = "succeeded", invalid = "failed", stale = "skipped" }

  /// What the finger is doing, for whoever shows it. It travels above the screen, and touches it from pressing to lifting.
  enum Hand: Equatable { case travels(TimeInterval), presses, slides, lifts, hides }

  /// How fast the finger gets to where it touches next. That is all it may change: on a Mac the pointer can take its time with anything, but here
  /// a slower swipe is another gesture. The formula and the balanced rate are those of the original, in points a second at a distance of 600.
  /// A phone is about half as large as the screens those were made for, so each point counts double. Deliberate is half as fast as there, because
  /// a finger that comes out of nowhere has to be noticed before anybody can step in.
  enum Speed: String, CaseIterable {
    case deliberate, balanced, fast
    var name: String { [.deliberate: "从容", .balanced: "均衡", .fast: "快速"][self]! }
    func travel(_ distance: Double) -> TimeInterval {
      let rate: [Speed: Double] = [.deliberate: 1300, .balanced: 5200]
      return rate[self].map { 600 * log1p(distance * 2 / 100) / log(7) / $0 } ?? 0
    }
  }

  var onInterruption: (() -> Void)?, onHand: ((Hand, CGPoint) -> Void)?
  var heldModifiers: [String] { held.compactMap { [0xE0: "ctrl", 0xE1: "shift", 0xE2: "option", 0xE3: "cmd"][$0] } }
  /// Seconds until everything queued so far has finished playing.
  var remaining: TimeInterval { max(0, busyUntil - ProcessInfo.processInfo.systemUptime) }

  /// When it turns, whatever was under way was meant for another picture.
  var screen: PhoneScreen {
    willSet { letGo() }
    didSet { (pointer, finger) = (nil, screen.middle) }
  }
  private(set) var pointer: CGPoint?  // where the last command left it, in video pixels
  private let enabled: Bool, speed: Speed
  private var finger: CGPoint  // where it will be once everything queued has played
  private var dragging = false, held = [UInt32]()
  private var fingerDown: CGPoint?, keysDown = [UInt32]()  // what the system currently sees pressed
  private var busyUntil: TimeInterval = 0, generation = 0, lastUserTouch: TimeInterval = 0
  private var pause: TimeInterval = 0  // what the app needs to catch up with the last command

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

  init(_ screen: PhoneScreen, enabled: Bool, speed: Speed = .fast) {
    (self.screen, self.enabled, self.speed, finger) = (screen, enabled, speed, screen.middle)
    if enabled { HID.watchUser { [weak self] in self?.yieldToUser() } }
  }

  func stop() {
    releaseAll()
    HID.watchUser(nil)
  }

  /// Returns at once whether the command makes sense. `report` hears what became of it: played, or dropped because the user stepped in.
  /// `captured` is when the frame the assistant was looking at was taken.
  func execute(_ command: Message, captured: TimeInterval, report: @escaping (Outcome) -> Void = { _ in }) -> Outcome {
    pause = 0
    let outcome = queue(command, captured)
    var result = outcome == .done ? .stale : outcome
    if outcome == .done { play(0) { result = .done } }  // goes the way of the steps before it
    play(pause)
    after(remaining + 0.01) { report(result) }
    return outcome
  }

  private func queue(_ command: Message, _ captured: TimeInterval) -> Outcome {
    let kind = command.kind, target = target(command)
    switch kind {
    case "sleep", "wait": play(max(0, min(5, (command.num("ms") ?? 0) / 1000)))
    case _ where !enabled: return .invalid
    case "release": release(command["key"] as? String)
    case _ where captured <= lastUserTouch: return .stale
    case "move":
      guard let target else { return .invalid }
      if dragging { slide(finger, target, steps: 10, over: 0.18) } else { travel(target) }
      pointer = target
    case "click", "drag":
      guard let p = target ?? pointer else { return .invalid }
      pointer = p
      travel(p)
      if kind == "drag" {  // finger down; move and release follow
        dragging = true
        touch(.down, p, for: 0.02)
        break
      }
      let long = ["right", "secondary"].contains(command.text("button")), double = (command.num("count") ?? command.num("clicks") ?? 1) >= 2
      for i in 0..<(double && !long ? 2 : 1) {
        play(i == 0 ? 0 : 0.08)
        touch(.down, p, for: long ? 0.75 : 0.06)
        touch(.up, p)
      }
      pause = 0.08
    case "scroll":
      let dx = command.num("dx") ?? 0, dy = command.num("dy") ?? 0, w = screen.video.width, h = screen.video.height
      guard dx != 0 || dy != 0 else { return .invalid }
      let from = target ?? pointer ?? CGPoint(x: w * 0.5, y: h * 0.52), reach = { max(-0.42, min(0.42, $0 / 450 * 0.35)) }
      let to = CGPoint(x: max(w * 0.08, min(w * 0.92, from.x - reach(dx) * w)), y: max(h * 0.12, min(h * 0.88, from.y - reach(dy) * h)))
      travel(from)
      touch(.down, from, for: 0.016)
      slide(from, to, steps: 17, over: 0.28) { $0 * $0 * (3 - 2 * $0) }
      touch(.up, to)
      pause = 0.02
    case "text":
      guard held.isEmpty, !command.text("text").isEmpty else { return .invalid }
      show(.hides)
      paste(command.text("text"))
    case "press", "hotkey", "symbolic_hotkey":
      guard let name = command.key else { return .invalid }
      if let place = Destination(named: name) { leave(for: 0.4) { [screen] in SpringBoard.go(to: place, on: screen) } } else if !press(name) { return .invalid }
    case "open":
      guard let app = SpringBoard.app(named: command.text("text").trimmed) else { return .invalid }
      leave(for: 0.65) { SpringBoard.open(app) }
    case "hold":
      guard let key = Self.modifiers[command.text("key").lowercased()] else { return .invalid }
      if held.contains(key) { break }
      held.append(key)
      play(0.03) { [self] in send([key], down: true) }  // no pause: the key it is held for comes next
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

  private func letGo() {
    releaseAll()
    onHand?(.hides, finger)
  }

  private func yieldToUser() {
    lastUserTouch = Date().timeIntervalSince1970
    letGo()
    onInterruption?()
  }

  private func release(_ name: String?) {
    let keys = name.map { name in held.filter { $0 == Self.modifiers[name.lowercased()] } } ?? held
    held.removeAll(where: keys.contains)
    if name == nil, dragging, let pointer {
      dragging = false
      touch(.up, pointer)
      pause = 0.03
    }
    if !keys.isEmpty {
      play(0) { [self] in send(keys.reversed(), down: false) }
      pause = 0.03
    }
  }

  /// Each coordinate is a plain number, {"absolute": n} or {"relative": n}.
  private func target(_ command: Message) -> CGPoint? {
    func axis(_ key: String, from current: CGFloat) -> CGFloat? {
      guard let parts = command[key] as? Message else { return command.num(key).map { CGFloat($0) } }
      return parts.num("absolute").map { CGFloat($0) } ?? parts.num("relative").map { current + $0 }
    }
    let from = pointer ?? screen.middle
    guard let x = axis("x", from: from.x), let y = axis("y", from: from.y) else { return nil }
    return CGPoint(x: x, y: y)
  }

  private func touchNow(_ phase: HID.Phase, _ p: CGPoint) {
    HID.touch(phase, screen.place(p))
    fingerDown = phase == .up ? nil : p
    onHand?(phase == .down ? .presses : phase == .move ? .slides : .lifts, p)
  }
  private func touch(_ phase: HID.Phase, _ p: CGPoint, for seconds: TimeInterval = 0) { play(seconds) { [self] in touchNow(phase, p) } }
  private func show(_ hand: Hand, for seconds: TimeInterval = 0) { play(seconds) { [self, finger] in onHand?(hand, finger) } }

  /// Brings the finger above the place it is about to touch, unless it is there already.
  private func travel(_ p: CGPoint) {
    let seconds = speed.travel(hypot(p.x - finger.x, p.y - finger.y))
    finger = p
    show(.travels(seconds), for: seconds)
  }

  private func slide(_ a: CGPoint, _ b: CGPoint, steps: Int, over seconds: TimeInterval, easing: (CGFloat) -> CGFloat = { $0 }) {
    finger = b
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
    play(0) { [self] in send([key] + modifiers.reversed(), down: false) }
    pause = 0.03
  }

  private func paste(_ text: String) {
    play(0.08) { UIPasteboard.general.string = text }
    stroke(Self.keys["v"]!, with: [Self.modifiers["cmd"]!])
    pause = 0.28  // let the app read the clipboard before anything else is typed
  }

  /// A key name, a single character, or a combination such as "cmd+a".
  private func press(_ name: String) -> Bool {
    let parts = name.count == 1 ? [name] : name.split(separator: "+").map(String.init), last = parts.last ?? ""
    var modifiers = parts.dropLast().compactMap { Self.modifiers[$0.lowercased()] }
    guard modifiers.count + 1 == parts.count else { return false }
    if let key = Self.keys[last.lowercased()] {
      if last.count == 1, last != last.lowercased() { modifiers.append(Self.modifiers["shift"]!) }
      stroke(key, with: modifiers.filter { !held.contains($0) })
    } else if last.count == 1, modifiers.isEmpty, held.isEmpty {
      paste(last)  // symbols without a key of their own ("!", "，") go in like any other text
    } else { return false }
    return true
  }

  /// Goes somewhere else on the phone, which takes a while to be seen. One app fades into another more slowly than anything else.
  private func leave(for seconds: TimeInterval, _ step: @escaping () -> Void) {
    show(.hides)
    play(0, step)
    pause = seconds
  }
}
