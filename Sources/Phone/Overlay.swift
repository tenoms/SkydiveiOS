import UIKit

/// The pass-through layer above every app: a status pill, tap ripples and the annotation canvas.
@MainActor final class Overlay {
  let ink: InkCanvas
  private let screen: PhoneScreen, window: SystemWindow
  private let dot = UIView(frame: CGRect(x: 10, y: 11, width: 6, height: 6)), label = UILabel()
  private static let host = systemClass("SBSAccessibilityWindowHostingController", in: "SpringBoardServices", as: WindowHost.Type.self)?.init()
  private var context: UInt32 { window.value(forKey: "_contextId") as? UInt32 ?? 0 }

  init(_ screen: PhoneScreen) {
    self.screen = screen
    window = SystemWindow(frame: screen.bounds)
    ink = InkCanvas(screen)
    (window.windowLevel, window.isUserInteractionEnabled) = (.init(10_000_010), false)
    window.rootViewController = UIViewController()
    let root = window.rootViewController!.view!

    // Sits just below the Dynamic Island / notch.
    let pill = UIView()
    pill.backgroundColor = UIColor(red: 0.08, green: 0.11, blue: 0.18, alpha: 0.88)
    (pill.layer.cornerRadius, pill.layer.borderWidth, pill.layer.borderColor) = (14, 0.8, UIColor.white.withAlphaComponent(0.25).cgColor)
    (dot.layer.cornerRadius, label.font, label.textColor) = (3, .systemFont(ofSize: 11.5, weight: .semibold), .white)
    [ink, pill].forEach(root.addSubview)
    [dot, label].forEach(pill.addSubview)
    [pill, label].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
    NSLayoutConstraint.activate([
      pill.topAnchor.constraint(equalTo: root.topAnchor, constant: 60), pill.centerXAnchor.constraint(equalTo: root.centerXAnchor),
      pill.heightAnchor.constraint(equalToConstant: 28), pill.widthAnchor.constraint(lessThanOrEqualToConstant: screen.bounds.width - 40),
      label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 22), label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -12),
      label.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
    ])
    window.isHidden = false
    Self.host?.registerWindow(withContextID: context, atLevel: 10_000_010)
  }

  func show(_ text: String, _ color: UIColor) { (label.text, dot.backgroundColor) = (text, color) }

  /// Marks where a touch lands, in video pixels.
  func ripple(at point: CGPoint, _ color: UIColor) {
    let ring = CAShapeLayer(), grow = CABasicAnimation(keyPath: "transform.scale"), fade = CABasicAnimation(keyPath: "opacity"), both = CAAnimationGroup()
    ring.path = UIBezierPath(ovalIn: CGRect(x: -34, y: -34, width: 68, height: 68)).cgPath
    (ring.position, ring.fillColor, ring.strokeColor) = (screen.point(point), color.withAlphaComponent(0.22).cgColor, color.cgColor)
    (ring.lineWidth, ring.opacity) = (2.5, 0)
    window.layer.addSublayer(ring)
    (grow.fromValue, grow.toValue, fade.fromValue, fade.toValue) = (0.24, 1, 1, 0)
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
