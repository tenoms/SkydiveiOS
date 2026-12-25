import Foundation

/// Touches and keys sent as if by the hardware, and a watch for the user's own touches.
enum HID {
  enum Phase { case down, move, up }

  static var isAvailable: Bool { client != nil }
  private static let client = IOHIDEventSystemClientCreate(nil), queue = DispatchQueue(label: "io.github.tenoms.skydive-ios.hid")
  private static let ourselves: UInt64 = 0x8000_0008_1731_9371  // the sender iOS 16.3.1 is known to accept
  private static var lastSent: UInt64 = 0, watcher: IOHIDEventSystemClient?, onUserTouch: (() -> Void)?

  /// One finger, at a place on the panel.
  static func touch(_ phase: Phase, _ place: CGPoint) {
    let time = mach_absolute_time(), down: boolean_t = phase == .up ? 0 : 1, moving = phase == .move
    // What changed: 1 range, 2 touch, 4 position, 32 identity, 64 attribute.
    let hand = IOHIDEventCreateDigitizerEvent(nil, time, 3, 0, 0, moving ? 4 | 64 : 2 | 32, 0, 0, 0, 0, 0, 0, 0, down, 0)
    IOHIDEventSetIntegerValue(hand, 4, 1)  // built in
    IOHIDEventSetIntegerValue(hand, 11 << 16 | 25, 1)  // part of the display
    let finger = IOHIDEventCreateDigitizerFingerEvent(nil, time, 0, 2, moving ? 4 : 1 | 2, max(0, min(1, place.x)), max(0, min(1, place.y)), 0, 0, 0, down, down, 0)
    for radius: UInt32 in [20, 21] { IOHIDEventSetFloatValue(finger, 11 << 16 | radius, 5 * Double(down)) }
    IOHIDEventAppendEvent(hand, finger, 0)
    send(hand)
  }

  /// One key going down or up, by default on the keyboard page.
  static func key(_ usage: UInt32, down: Bool, page: UInt32 = 0x07) {
    send(IOHIDEventCreateKeyboardEvent(nil, mach_absolute_time(), page, usage, down ? 1 : 0, 0))
  }

  private static func send(_ event: IOHIDEvent) {
    guard let client else { return }
    lastSent = DispatchTime.now().uptimeNanoseconds
    IOHIDEventSetSenderID(event, ourselves)
    queue.async { IOHIDEventSystemClientDispatchEvent(client, event) }
  }

  static func pressHome() {
    key(0x40, down: true, page: 0x0C)
    after(0.07) { key(0x40, down: false, page: 0x0C) }
  }

  /// Swipes up from the bottom edge and lets go, which leads from the app switcher to the Home Screen.
  static func flickUp(on screen: PhoneScreen) {
    let place = { (height: Double) in screen.place(CGPoint(x: screen.middle.x, y: screen.video.height * height)) }
    touch(.down, place(0.997))
    for i in 1...7 { after(0.008 * Double(i)) { touch(.move, place(0.997 - 0.057 * Double(i))) } }
    after(0.06) { touch(.up, place(0.598)) }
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
