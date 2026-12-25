import UIKit

/// The assistant's finger, as the user sees it. It takes the place of the pointer on a Mac: gliding to where it is about to touch, pressing,
/// sliding along and lifting off again.
final class Fingertip: UIView {
  init(at place: CGPoint) {
    super.init(frame: CGRect(x: place.x - 19, y: place.y - 19, width: 38, height: 38))
    (alpha, backgroundColor, isUserInteractionEnabled) = (0, Self.resting, false)
    (layer.cornerRadius, layer.borderWidth, layer.borderColor) = (19, 2, UIColor.white.withAlphaComponent(0.95).cgColor)
    // Only the rim casts a shadow. It keeps the finger from getting lost on a white page, and what is under it clear.
    let rim = UIBezierPath(ovalIn: bounds).cgPath.copy(strokingWithWidth: 2, lineCap: .round, lineJoin: .round, miterLimit: 1)
    (layer.shadowOpacity, layer.shadowRadius, layer.shadowOffset, layer.shadowPath) = (0.55, 3, .zero, rim)
  }
  required init?(coder: NSCoder) { nil }

  private static let resting = UIColor.white.withAlphaComponent(0.3), pressing = UIColor(red: 0.12, green: 0.47, blue: 0.95, alpha: 0.6)
  private var turn = 0  // counts what it did, so that it only fades if nothing else came up

  func follow(_ hand: PhoneActions.Hand, to place: CGPoint) {
    let start = layer.presentation()?.position ?? center
    turn += 1
    layer.removeAnimation(forKey: "glide")
    if hand != .hides { center = place }
    switch hand {
    case .travels(let seconds):
      fade(to: 1, over: 0.12)
      guard seconds > 0 else { break }
      // A critically damped spring, which is the curve of the original: off at once, and gently in.
      let glide = CASpringAnimation(keyPath: "position"), pace = 7 / seconds
      (glide.fromValue, glide.toValue, glide.mass, glide.stiffness, glide.damping) = (start, place, 1, pace * pace, 2 * pace)
      glide.duration = glide.settlingDuration
      layer.add(glide, forKey: "glide")
    case .presses:
      fade(to: 1, over: 0.05)
      shape(CGAffineTransform(scaleX: 0.78, y: 0.78), Self.pressing, over: 0.08)
    case .slides(let seconds):
      let slide = CABasicAnimation(keyPath: "position")
      (slide.fromValue, slide.duration, slide.timingFunction) = (start, seconds, .init(name: .easeInEaseOut))
      layer.add(slide, forKey: "glide")
    case .lifts:
      shape(.identity, Self.resting, over: 0.25)
      after(0.6) { [weak self, turn] in if let self, self.turn == turn { self.fade(to: 0, over: 0.3) } }
    case .hides: fade(to: 0, over: 0.15)
    }
  }

  private func fade(to alpha: CGFloat, over seconds: Double) { UIView.animate(withDuration: seconds, delay: 0, options: .beginFromCurrentState) { self.alpha = alpha } }
  private func shape(_ transform: CGAffineTransform, _ colour: UIColor, over seconds: Double) {
    UIView.animate(withDuration: seconds, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) { (self.transform, self.backgroundColor) = (transform, colour) }
  }
}
