import Combine
import UIKit

/// The pass-through layer above every app: a status pill, the assistant's finger and the annotation canvas.
@MainActor final class Overlay {
  let ink: InkCanvas
  private let screen: PhoneScreen, window: SystemWindow, finger: Fingertip
  private let dot = UIView(frame: CGRect(x: 13, y: 13, width: 8, height: 8)), label = UILabel()
  private var watches = Set<AnyCancellable>()
  private static let host = systemClass("SBSAccessibilityWindowHostingController", in: "SpringBoardServices", as: WindowHost.Type.self)?.init()
  private var context: UInt32 { window.value(forKey: "_contextId") as? UInt32 ?? 0 }

  init(_ screen: PhoneScreen) {
    self.screen = screen
    window = SystemWindow(frame: screen.bounds)
    ink = InkCanvas(screen)
    finger = Fingertip(at: CGPoint(x: screen.bounds.midX, y: screen.bounds.midY))
    (window.windowLevel, window.isUserInteractionEnabled) = (.init(10_000_010), false)
    window.rootViewController = UIViewController()
    let root = window.rootViewController!.view!

    // Sits just below the Dynamic Island / notch.
    let pill = UIView()
    pill.backgroundColor = UIColor(white: 0, alpha: 0.92)
    (pill.layer.cornerRadius, pill.layer.borderWidth, pill.layer.borderColor) = (17, 0.5, UIColor.white.withAlphaComponent(0.18).cgColor)
    (dot.layer.cornerRadius, label.font, label.textColor) = (4, .systemFont(ofSize: 13, weight: .semibold), .white)
    [ink, finger, pill].forEach(root.addSubview)
    [dot, label].forEach(pill.addSubview)
    [pill, label].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
    NSLayoutConstraint.activate([
      pill.topAnchor.constraint(equalTo: root.topAnchor, constant: 60), pill.centerXAnchor.constraint(equalTo: root.centerXAnchor),
      pill.heightAnchor.constraint(equalToConstant: 34), pill.widthAnchor.constraint(lessThanOrEqualToConstant: screen.bounds.width - 40),
      label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 29), label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -15),
      label.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
    ])
    // Over this app, where every dive begins, the pill would only repeat what is on the screen.
    pill.alpha = 0
    for (moment, alpha) in [(UIApplication.didEnterBackgroundNotification, 1.0), (UIApplication.willEnterForegroundNotification, 0)] {
      NotificationCenter.default.publisher(for: moment).sink { _ in UIView.animate(withDuration: 0.3) { pill.alpha = alpha } }.store(in: &watches)
    }
    window.isHidden = false
    Self.host?.registerWindow(withContextID: context, atLevel: 10_000_010)
  }

  func show(_ text: String, _ color: UIColor) {
    UIView.transition(with: label, duration: 0.25, options: .transitionCrossDissolve) { self.label.text = text }
    UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0) {
      self.dot.backgroundColor = color
      self.window.layoutIfNeeded()
    }
  }

  /// Shows what the finger does at this place, in video pixels. A ring spreads from every touch.
  func follow(_ hand: PhoneActions.Hand, at place: CGPoint) {
    let place = screen.point(place)
    finger.follow(hand, to: place)
    guard hand == .presses else { return }
    let ring = CAShapeLayer(), grow = CABasicAnimation(keyPath: "transform.scale"), fade = CABasicAnimation(keyPath: "opacity"), both = CAAnimationGroup()
    ring.path = UIBezierPath(ovalIn: CGRect(x: -34, y: -34, width: 68, height: 68)).cgPath
    (ring.position, ring.fillColor, ring.strokeColor) = (place, UIColor.systemBlue.withAlphaComponent(0.2).cgColor, UIColor.systemBlue.cgColor)
    (ring.lineWidth, ring.opacity) = (2.5, 0)
    finger.superview?.layer.insertSublayer(ring, below: finger.layer)
    (grow.fromValue, grow.toValue, fade.fromValue, fade.toValue) = (0.4, 1, 1, 0)
    (both.animations, both.duration) = ([grow, fade], 0.42)
    ring.add(both, forKey: nil)
    after(0.5, ring.removeFromSuperlayer)
  }

  func hide() {
    Self.host?.unregisterWindow(withContextID: context)
    window.isHidden = true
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
