import UIKit

/// The pass-through layer above every app: the annotation canvas, the assistant's finger, and the status around the island or in a pill.
@MainActor final class Overlay {
  let ink: InkCanvas
  let status: Beacon
  var screen: PhoneScreen { didSet { ink.screen = screen } }
  private let window: SystemWindow, finger: Fingertip
  private static let level = 10_000_001.0  // right below the system's island, which is at 10,000,002
  private static let host = systemClass("SBSAccessibilityWindowHostingController", in: "SpringBoardServices", as: WindowHost.Type.self)?.init()
  private var context: UInt32 { window.value(forKey: "_contextId") as? UInt32 ?? 0 }

  init(_ screen: PhoneScreen) {
    self.screen = screen
    window = SystemWindow(frame: screen.bounds)
    ink = InkCanvas(screen)
    finger = Fingertip(at: CGPoint(x: screen.bounds.midX, y: screen.bounds.midY))
    status = Island(on: screen.bounds) ?? Pill()
    (window.windowLevel, window.isUserInteractionEnabled) = (.init(Self.level), false)
    window.rootViewController = UIViewController()
    [ink, finger, status].forEach(window.rootViewController!.view.addSubview)
    [finger, status].forEach { Self.keepFromAssistant($0.layer) }
    window.isHidden = false
    Self.host?.registerWindow(withContextID: context, atLevel: Self.level)
  }

  /// Shows what the finger does at this place, in video pixels. A ring spreads from every touch.
  func follow(_ hand: PhoneActions.Hand, at place: CGPoint) {
    let place = ink.convert(screen.point(place), to: window)
    finger.follow(hand, to: place)
    guard hand == .presses else { return }
    let ring = CAShapeLayer(), grow = CABasicAnimation(keyPath: "transform.scale"), fade = CABasicAnimation(keyPath: "opacity"), both = CAAnimationGroup()
    ring.path = UIBezierPath(ovalIn: CGRect(x: -34, y: -34, width: 68, height: 68)).cgPath
    (ring.position, ring.fillColor, ring.strokeColor) = (place, UIColor.systemBlue.withAlphaComponent(0.2).cgColor, UIColor.systemBlue.cgColor)
    (ring.lineWidth, ring.opacity) = (2.5, 0)
    Self.keepFromAssistant(ring)
    finger.superview?.layer.insertSublayer(ring, below: finger.layer)
    (grow.fromValue, grow.toValue, fade.fromValue, fade.toValue) = (0.4, 1, 1, 0)
    (both.animations, both.duration) = ([grow, fade], 0.42)
    ring.add(both, forKey: nil)
    after(0.5, ring.removeFromSuperlayer)
  }

  /// Leaves a layer out of the pictures the assistant is sent. It would hide what lies below, and only the user has to see it.
  private static func keepFromAssistant(_ layer: CALayer) { layer.setValue(2, forKey: "disableUpdateMask") }

  func hide() {
    status.reveal(false)
    after(0.4) { [self] in
      Self.host?.unregisterWindow(withContextID: context)
      window.isHidden = true
    }
  }
}

/// SpringBoard keeps windows registered here above every app.
@objc private protocol WindowHost {
  init()
  func registerWindow(withContextID context: UInt32, atLevel level: Double)
  func unregisterWindow(withContextID context: UInt32)
}

/// UIKit asks a window these questions when it decides how to host it.
private final class SystemWindow: UIWindow {
  @objc class func _isSystemWindow() -> Bool { true }
  @objc func _isWindowServerHostingManaged() -> Bool { false }
  @objc func _ignoresHitTest() -> Bool { true }
  @objc func _isSecure() -> Bool { true }
  @objc func _shouldCreateContextAsSecure() -> Bool { true }
}
