import Foundation

/// Touches and keys sent as if by the hardware, and a watch for the user's own touches.
enum HID {
  private enum Phase { case down, move, up }

  static var isAvailable: Bool { client != nil }
  private static let client = IOHIDEventSystemClientCreate(nil), queue = DispatchQueue(label: "io.github.tenoms.skydive-ios.hid", qos: .userInteractive)
  private static let ourselves: UInt64 = 0x8000_0008_1731_9371  // the sender iOS 16.3.1 is known to accept
  private static var lastSent: UInt64 = 0, watcher: IOHIDEventSystemClient?, onUserTouch: (() -> Void)?
  private static var fingers = [CGPoint](), edge: UInt32 = 0  // where they are down, on the panel from 0 to 1. Both belong to the queue
  private static var turn = 0  // counts how often everything was let go

  static func press(_ places: [CGPoint]) {
    queue.async { [turn] in
      guard turn == Self.turn else { return }
      // Hardware marks a finger that comes in over the edge. Without the mark no app goes back, and the bottom edge does not switch apps.
      edge = places.contains { min($0.x, $0.y, 1 - $0.x, 1 - $0.y) < 0.012 } ? 0x800 : 0
      touch(.down, places)
    }
  }

  /// Slides the fingers that are down along a straight line. The pace says how far along they are, 120 times a second.
  static func slide(to places: [CGPoint], pace: [Double]) {
    queue.async { [turn] in
      let from = fingers, start = mach_absolute_time()
      guard from.count == places.count else { return }
      for (i, way) in pace.enumerated() where turn == Self.turn {
        mach_wait_until(start + UInt64(Double(i + 1) / 120 / secondsPerTick))  // timers bunch up, and a bunch of touches looks like a fling
        touch(.move, zip(from, places).map { CGPoint(x: $0.x + ($1.x - $0.x) * way, y: $0.y + ($1.y - $0.y) * way) })
      }
    }
  }

  static func lift() { queue.async { if !fingers.isEmpty { touch(.up, fingers) } } }

  /// Drops what is still to come and lifts whatever is down.
  static func letGo() {
    turn += 1
    lift()
  }

  private static let secondsPerTick: Double = {
    var base = mach_timebase_info()
    mach_timebase_info(&base)
    return Double(base.numer) / Double(base.denom) / 1e9
  }()

  private static func touch(_ phase: Phase, _ places: [CGPoint]) {
    let time = mach_absolute_time(), down: boolean_t = phase == .up ? 0 : 1, moving = phase == .move
    fingers = phase == .up ? [] : places
    // What changed: 1 range, 2 touch, 4 position, 32 identity, 64 attribute.
    let hand = IOHIDEventCreateDigitizerEvent(nil, time, 3, 0, 0, (moving ? 4 | 64 : 2 | 32) | edge, 0, 0, 0, 0, 0, 0, 0, down, 0)
    IOHIDEventSetIntegerValue(hand, 4, 1)  // built in
    IOHIDEventSetIntegerValue(hand, 11 << 16 | 25, 1)  // part of the display
    for (i, place) in places.enumerated() {
      let finger = IOHIDEventCreateDigitizerFingerEvent(nil, time, UInt32(i), UInt32(i + 2), (moving ? 4 : 1 | 2) | edge, max(0, min(1, place.x)), max(0, min(1, place.y)), 0, 0, 0, down, down, 0)
      for radius: UInt32 in [20, 21] { IOHIDEventSetFloatValue(finger, 11 << 16 | radius, 5 * Double(down)) }
      IOHIDEventAppendEvent(hand, finger, 0)
    }
    send(hand)
  }

  /// One key going down or up, by default on the keyboard page.
  static func key(_ usage: UInt32, down: Bool, page: UInt32 = 0x07) {
    queue.async { send(IOHIDEventCreateKeyboardEvent(nil, mach_absolute_time(), page, usage, down ? 1 : 0, 0)) }
  }

  private static func send(_ event: IOHIDEvent) {
    guard let client else { return }
    lastSent = DispatchTime.now().uptimeNanoseconds
    IOHIDEventSetSenderID(event, ourselves)
    IOHIDEventSystemClientDispatchEvent(client, event)
  }

  static func pressHome() {
    key(0x40, down: true, page: 0x0C)
    after(0.07) { key(0x40, down: false, page: 0x0C) }
  }

  /// Calls back whenever a real finger lands on the screen, until given nil.
  static func watchUser(_ callback: (() -> Void)?) {
    let loop = CFRunLoopGetMain()!, modes = CFRunLoopMode.commonModes.rawValue
    if let watcher {
      IOHIDEventSystemClientUnregisterEventCallback(watcher, observe, nil, nil)
      IOHIDEventSystemClientUnscheduleWithRunLoop(watcher, loop, modes)
    }
    (onUserTouch, watcher) = (callback, callback == nil ? nil : IOHIDEventSystemClientCreate(nil))
    guard let watcher else { return }
    IOHIDEventSystemClientRegisterEventCallback(watcher, observe, nil, nil)
    IOHIDEventSystemClientScheduleWithRunLoop(watcher, loop, modes)
  }

  private static let observe: IOHIDEventCallback = { _, _, _, event in
    if IOHIDEventGetType(event) == 11, IOHIDEventGetSenderID(event) != ourselves, IOHIDEventGetIntegerValue(event, 11 << 16 | 9) != 0,
       DispatchTime.now().uptimeNanoseconds - lastSent > 350_000_000 { onUserTouch?() }
  }
}
