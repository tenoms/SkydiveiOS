import UIKit

/// How a call is going. A quiet status can do without words where there is light, and the details are for where there is room.
struct Status { var text: String, color: UIColor, details: String?, isWorking = false, isQuiet = false }

/// Shows it while another app is in front.
@MainActor protocol Beacon: UIView {
  func show(_ status: Status)
  func hear(_ loudness: Float)
  func reveal(_ isAway: Bool)
}

/// The status in words at the top of the screen, for phones without a Dynamic Island.
final class Pill: UIView, Beacon {
  private let dot = UIView(frame: CGRect(x: 13, y: 13, width: 8, height: 8)), label = UILabel()

  init() {
    super.init(frame: .zero)
    (alpha, backgroundColor) = (0, UIColor(white: 0, alpha: 0.92))
    (layer.cornerRadius, layer.borderWidth, layer.borderColor) = (17, 0.5, UIColor.white.withAlphaComponent(0.18).cgColor)
    (dot.layer.cornerRadius, label.font, label.textColor) = (4, .systemFont(ofSize: 13, weight: .semibold), .white)
    [dot, label].forEach(addSubview)
    [self, label].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
  }
  required init?(coder: NSCoder) { nil }

  override func didMoveToSuperview() {
    guard let superview else { return }
    NSLayoutConstraint.activate([
      topAnchor.constraint(equalTo: superview.topAnchor, constant: 54), centerXAnchor.constraint(equalTo: superview.centerXAnchor),
      heightAnchor.constraint(equalToConstant: 34), widthAnchor.constraint(lessThanOrEqualTo: superview.widthAnchor, constant: -40),
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 29), label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -15),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  func show(_ status: Status) {
    UIView.transition(with: label, duration: 0.25, options: .transitionCrossDissolve) { self.label.text = status.text }
    UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0) {
      self.dot.backgroundColor = status.color
      self.superview?.layoutIfNeeded()
    }
  }

  func hear(_ loudness: Float) {}
  func reveal(_ isAway: Bool) { UIView.animate(withDuration: 0.3) { self.alpha = isAway ? 1 : 0 } }
}
