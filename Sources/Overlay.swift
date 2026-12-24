import UIKit

/// The pass-through layer above every app: a status pill, tap ripples and the annotation canvas.
@MainActor final class GlobalOverlay {
  private static let level = 10_000_010.0
  private let screen: PhoneScreen
  private let window: UIWindow
  private let canvas: InkCanvas
  private let dot = UIView(frame: CGRect(x: 10, y: 11, width: 6, height: 6))
  private let label = UILabel()
  private var contextID: UInt32 = 0

  init(screen: PhoneScreen) {
    self.screen = screen
    window = SVCreateSystemOverlayWindow(screen.bounds, Self.level)
    canvas = InkCanvas(frame: screen.bounds)
    let root = UIViewController()
    root.view.backgroundColor = .clear
    root.view.isUserInteractionEnabled = false
    window.rootViewController = root
    root.view.addSubview(canvas)

    // Sits just below the Dynamic Island / notch.
    let pill = UIView()
    pill.backgroundColor = UIColor(red: 0.08, green: 0.11, blue: 0.18, alpha: 0.88)
    pill.layer.cornerRadius = 14
    pill.layer.borderWidth = 0.8
    pill.layer.borderColor = UIColor.white.withAlphaComponent(0.25).cgColor
    dot.layer.cornerRadius = 3
    label.font = .systemFont(ofSize: 11.5, weight: .semibold)
    label.textColor = .white
    pill.addSubview(dot)
    pill.addSubview(label)
    root.view.addSubview(pill)
    pill.translatesAutoresizingMaskIntoConstraints = false
    label.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      pill.topAnchor.constraint(equalTo: root.view.topAnchor, constant: 60),
      pill.centerXAnchor.constraint(equalTo: root.view.centerXAnchor),
      pill.heightAnchor.constraint(equalToConstant: 28),
      pill.widthAnchor.constraint(lessThanOrEqualToConstant: screen.bounds.width - 40),
      label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 22),
      label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -12),
      label.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
    ])
    window.isHidden = false
    contextID = SVRegisterSystemOverlayWindow(window, Self.level)
    appLog.notice("OVERLAY context=\(self.contextID)")
  }

  func updateStatus(_ text: String, dotColor: UIColor) {
    label.text = text
    dot.backgroundColor = dotColor
  }

  /// Marks where a touch lands, in video pixels.
  func showRipple(at point: CGPoint, color: UIColor) {
    let ring = CAShapeLayer()
    ring.path = UIBezierPath(ovalIn: CGRect(x: -34, y: -34, width: 68, height: 68)).cgPath
    ring.position = screen.point(point)
    ring.fillColor = color.withAlphaComponent(0.22).cgColor
    ring.strokeColor = color.cgColor
    ring.lineWidth = 2.5
    ring.opacity = 0
    window.layer.addSublayer(ring)
    let grow = CABasicAnimation(keyPath: "transform.scale"), fade = CABasicAnimation(keyPath: "opacity")
    (grow.fromValue, grow.toValue) = (0.24, 1)
    (fade.fromValue, fade.toValue) = (1, 0)
    let group = CAAnimationGroup()
    group.animations = [grow, fade]
    group.duration = 0.42
    CATransaction.begin()
    CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
    ring.add(group, forKey: nil)
    CATransaction.commit()
  }

  func annotate(_ cmd: Message, id: String, preview: Bool = false) -> Bool {
    let ok = canvas.apply(cmd, id: id, screen: screen, preview: preview)
    if !preview {
      appLog.notice("INK tool=\(cmd["tool"] as? String ?? "-", privacy: .public) gesture=\(cmd["gesture"] as? String ?? "-", privacy: .public) ok=\(ok) marks=\(self.canvas.marks.count)")
    }
    return ok
  }

  func discardDraft(_ id: String) { canvas.discardDraft(id) }
  func clearAnnotations() { canvas.clear() }

  func hide() {
    SVUnregisterSystemOverlayWindow(contextID)
    window.isHidden = true
  }
}
