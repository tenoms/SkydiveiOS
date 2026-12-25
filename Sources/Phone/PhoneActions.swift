import UIKit
import UniformTypeIdentifiers

/// Plays the assistant's commands back as touches and keystrokes, strictly one after another.
@MainActor final class PhoneActions {
  /// Raw values are the result statuses the service expects.
  enum Outcome: String { case done = "succeeded", invalid = "failed", stale = "skipped" }

  /// What the finger is doing, for whoever shows it. It travels above the screen, and touches it from pressing to lifting.
  enum Hand: Equatable { case travels(TimeInterval), presses, slides(TimeInterval), lifts, hides }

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
  private(set) var held = [String]()  // modifiers for the keys that follow
  private var isDragging = false, keysDown = [UInt32]()  // what the system currently sees pressed
  static var board = UIPasteboard.general
  private var clipboard: [[String: Any]]?  // what the user had in it, while a text goes through
  private var busyUntil: TimeInterval = 0, generation = 0, lastUserTouch: TimeInterval = 0
  private var pause: TimeInterval = 0  // what the app needs to catch up with the last command

  /// USB HID keyboard usages. Lock and volume keys are left out on purpose: together they can trigger Emergency SOS.
  private static let keys: [String: UInt32] = {
    var map: [String: UInt32] = ["enter": 0x28, "return": 0x28, "escape": 0x29, "esc": 0x29, "backspace": 0x2A, "delete": 0x2A, "tab": 0x2B, "space": 0x2C, " ": 0x2C,
                                 "pageup": 0x4B, "end": 0x4D, "pagedown": 0x4E, "right": 0x4F, "left": 0x50, "down": 0x51, "up": 0x52]
    for (first, characters) in [(0x04, "abcdefghijklmnopqrstuvwxyz1234567890"), (0x2D, "-=[]\\"), (0x33, ";'`,./")] {
      for (i, character) in characters.enumerated() { map[String(character)] = UInt32(first + i) }
    }
    return map
  }()
  private static let modifiers: [String: UInt32] = ["ctrl": 0xE0, "shift": 0xE1, "option": 0xE2, "cmd": 0xE3]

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
    case "release":
      if isDragging { play(0) { [self, finger] in lift(finger) } }
      (isDragging, held) = (false, [])
    case "hold":
      guard Self.modifiers[command.text("key")] != nil else { return .invalid }
      held.append(command.text("key"))
    case _ where captured <= lastUserTouch: return .stale
    case "move":
      guard let target else { return .invalid }
      if isDragging { slide(to: target) } else { travel(target) }
      pointer = target
    case "click", "drag":
      guard let p = target ?? pointer else { return .invalid }
      pointer = p
      travel(p)
      let isLong = ["right", "secondary"].contains(command.text("button")), isDouble = (command.num("count") ?? command.num("clicks") ?? 1) >= 2
      if kind == "drag" {  // the finger stays down; move and release follow
        isDragging = true
        play(isLong ? 0.65 : 0.02) { [self] in press(p) }
        break
      }
      for i in 0..<(isDouble && !isLong ? 2 : 1) {
        play(i == 0 ? 0 : 0.08)
        play(isLong ? 0.65 : 0.05) { [self] in press(p) }
        play(0) { [self] in lift(p) }
      }
      pause = 0.04
    case "scroll":
      let dx = command.num("dx") ?? 0, dy = command.num("dy") ?? 0
      guard dx != 0 || dy != 0 else { return .invalid }
      pointer = target ?? pointer
      if abs(dx) > abs(dy) { perform(dx > 0 ? .swipeLeft : .swipeRight) } else { scroll(dy) }
    case "text":
      guard !command.text("text").isEmpty else { return .invalid }
      show(.hides)
      paste(command.text("text"))
    case "press", "hotkey", "symbolic_hotkey":
      guard let name = command.key else { return .invalid }
      if let gesture = Gesture(rawValue: name) { perform(gesture) } else if let place = Destination(named: name) { leave { SpringBoard.go(to: place) } } else if !type(name) { return .invalid }
    case "open":
      guard let app = SpringBoard.app(named: command.text("text").trimmed) else { return .invalid }
      leave { SpringBoard.open(app) }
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
    (generation, busyUntil, isDragging, held) = (generation + 1, 0, false, [])
    HID.letGo()
    send(keysDown.reversed(), down: false)
    giveBack()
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

  private func press(_ p: CGPoint) {
    HID.press([screen.place(p)])
    onHand?(.presses, p)
  }
  private func lift(_ p: CGPoint) {
    HID.lift()
    onHand?(.lifts, p)
  }
  private func show(_ hand: Hand, for seconds: TimeInterval = 0) { play(seconds) { [self, finger] in onHand?(hand, finger) } }

  /// Brings the finger above the place it is about to touch, unless it is there already.
  private func travel(_ p: CGPoint) {
    let seconds = speed.travel(hypot(p.x - finger.x, p.y - finger.y))
    finger = p
    show(.travels(seconds), for: seconds)
  }

  /// Slides fast and comes to rest, so that what the finger moves stops where it stops. iOS takes the first pixels for trembling and only notices after
  /// a few events that a finger moves, or that it has stopped. Measured on lists: exact to 2 pixels, whatever the distance.
  private static let trembling = 12.0
  private static func gently(_ length: Double, steps: Int) -> [Double] {
    let creep = min(0.02, 0.4 / length), start = min(0.4, trembling / length), end = 1 - 4 * creep
    var pace = (0..<4).map { start + creep * Double($0) }
    let from = pace[3]
    for step in 1...steps {
      let t = Double(step) / Double(steps)
      pace.append(from + (end - from) * t * t * (3 - 2 * t))
    }
    return pace + (1...4).map { end + creep * Double($0) }
  }
  /// Lets go in full motion, which turns a page.
  private static func fling(_ steps: Int) -> [Double] { (1...steps).map { Double($0) / Double(steps) } }

  private func slide(to p: CGPoint) {
    let pace = Self.gently(max(1, hypot(p.x - finger.x, p.y - finger.y)), steps: 24), seconds = Double(pace.count) / 120
    finger = p
    play(seconds + 0.01) { [self] in
      HID.slide(to: [screen.place(p)], pace: pace)
      onHand?(.slides(seconds), p)
    }
  }

  /// Down, along and up again, with one finger or two. Only the first is shown.
  private func stroke(_ from: [CGPoint], _ to: [CGPoint], _ pace: [Double]) {
    let seconds = Double(pace.count) / 120
    finger = to[0]
    play(seconds + 0.025) { [self] in
      HID.press(from.map(screen.place))
      HID.slide(to: to.map(screen.place), pace: pace)
      HID.lift()
      onHand?(.presses, from[0])
      onHand?(.slides(seconds), to[0])
    }
    show(.lifts)
  }

  /// Moves a list by exactly this many pixels, in several strokes if the screen is too short for one.
  private func scroll(_ dy: Double) {
    let h = screen.video.height, at = pointer ?? screen.middle, way = dy > 0 ? -1.0 : 1
    let start = CGPoint(x: at.x, y: dy > 0 ? max(at.y, h * 0.5) : min(at.y, h * 0.5)), room = (dy > 0 ? start.y - h * 0.12 : h * 0.88 - start.y) - Self.trembling
    travel(start)
    for done in stride(from: 0, to: min(abs(dy), 8 * room), by: room) {
      let length = min(room, abs(dy) - done) + Self.trembling
      stroke([start], [CGPoint(x: start.x, y: start.y + way * length)], Self.gently(length, steps: 11))
    }
  }

  private func perform(_ gesture: Gesture) {
    let w = screen.video.width, h = screen.video.height, at = pointer ?? screen.middle
    func swipe(_ x: CGFloat, _ y: CGFloat, by dx: CGFloat, _ dy: CGFloat, _ steps: Int = 9) {
      travel(CGPoint(x: x, y: y))
      stroke([CGPoint(x: x, y: y)], [CGPoint(x: x + dx * w, y: y + dy * h)], Self.fling(steps))
    }
    func pinch(from near: CGFloat, to far: CGFloat) {
      let middle = CGPoint(x: max(w * 0.3, min(w * 0.7, at.x)), y: max(h * 0.3, min(h * 0.7, at.y)))
      let fingers = { (reach: CGFloat) in [1, -1].map { CGPoint(x: middle.x + $0 * reach * 0.6, y: middle.y - $0 * reach * 0.8) } }
      stroke(fingers(near), fingers(far), Self.gently(abs(far - near), steps: 24))
    }
    switch gesture {
    case .back: swipe(1, h * 0.5, by: 0.8, 0, 18)
    case .previousApp: swipe(w * 0.3, h * 0.997, by: 0.5, 0, 15)
    case .swipeLeft: swipe(max(at.x, w * 0.75), at.y, by: -0.6, 0)
    case .swipeRight: swipe(min(at.x, w * 0.25), at.y, by: 0.6, 0)
    case .swipeUp: swipe(at.x, max(at.y, h * 0.6), by: 0, -0.4)
    case .swipeDown: swipe(at.x, min(at.y, h * 0.5), by: 0, 0.4)
    case .zoomIn: pinch(from: 30, to: 130)
    case .zoomOut: pinch(from: 130, to: 30)
    }
    pause = 0.04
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

  /// Pastes, as no keyboard has every character. The text stays on this phone, and what the user had copied comes back.
  private func paste(_ text: String) {
    play(0.05) { [self] in
      clipboard = clipboard ?? Self.board.items
      Self.board.setItems([[UTType.utf8PlainText.identifier: text]], options: [.localOnly: true])
    }
    stroke(Self.keys["v"]!, with: [Self.modifiers["cmd"]!])
    play(0.22)  // the app reads it only now
    play(0) { [self] in giveBack() }
  }

  private func giveBack() {
    if let clipboard { Self.board.items = clipboard }
    clipboard = nil
  }

  /// A key name, a single character, or a combination such as "cmd+a".
  private func type(_ name: String) -> Bool {
    let parts = name.count == 1 ? [name] : name.split(separator: "+").map(String.init), last = parts.last ?? ""
    var modifiers = (held + parts.dropLast()).compactMap { Self.modifiers[$0.lowercased()] }
    guard modifiers.count + 1 == held.count + parts.count else { return false }
    if let key = Self.keys[last.lowercased()] {
      if last.count == 1, last != last.lowercased() { modifiers.append(Self.modifiers["shift"]!) }
      stroke(key, with: modifiers)
    } else if last.count == 1, modifiers.isEmpty {
      paste(last)  // symbols without a key of their own ("!", "，") go in like any other text
    } else { return false }
    return true
  }

  /// Has the system show something else.
  private func leave(_ step: @escaping () -> Void) {
    show(.hides)
    play(0, step)
    pause = 0.1
  }
}
