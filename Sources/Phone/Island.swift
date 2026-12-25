import UIKit

/// The call as part of the Dynamic Island. A ring of light around it tells how things stand: it circles while the assistant works, and
/// glows with the user's voice. News comes out below in words and goes back in once read. Wherever the system takes its island, for
/// music or a phone call, the ring goes along.
final class Island: UIView, Beacon {
  private let cutout: CGRect, screen: CGRect, light = UIView(), ring = UIView(), sweep = Sweep(), label = UILabel()
  private let monitor = systemClass("SBSSystemApertureLayoutMonitor", in: "SpringBoardServices", as: LayoutMonitor.Type.self)?.init()
  private var home: CGRect { didSet { if home != oldValue { settle() } } }  // where the system has its island now
  private var isAway = false, isTelling = false, told = "", turn = 0

  /// Nil on a phone without one.
  init?(on screen: CGRect) {
    guard let cutout = UIScreen.main.cutout, cutout.minY > 0 else { return nil }  // a notch hangs from the edge
    (self.cutout, self.screen, home) = (cutout, screen, cutout)
    super.init(frame: cutout)
    backgroundColor = .black
    (layer.cornerCurve, layer.shadowOffset, layer.shadowRadius) = (.continuous, .zero, 9)
    (ring.layer.cornerCurve, ring.layer.borderWidth, light.mask, light.alpha) = (.continuous, 2, ring, 0)
    (label.font, label.textColor, label.textAlignment, label.numberOfLines) = (.systemFont(ofSize: 14, weight: .semibold), .white, .center, 3)
    light.addSubview(sweep)
    [light, label].forEach(addSubview)
    UIView.performWithoutAnimation(settle)  // it may have to show itself right away
    monitor?.addObserver(self)
  }
  required init?(coder: NSCoder) { nil }
  deinit { monitor?.invalidate() }

  /// Comes from the system, at once and then whenever its island changes.
  @objc private func systemApertureLayoutDidChange(_ frames: [NSValue]) {
    home = frames.map(\.cgRectValue).first { $0.contains(CGPoint(x: cutout.midX, y: cutout.midY)) } ?? cutout
  }

  func show(_ status: Status) {
    let color = status.color == .white ? .systemCyan : status.color, words = status.details ?? status.text  // white is lost on a white page
    sweep.shine(color, circling: status.isWorking)
    layer.shadowColor = color.cgColor
    hear(0)  // until the microphone says otherwise
    let isUrgent = color == .systemOrange, isNews = !status.isQuiet && (isUrgent || words != told)
    guard isNews || status.isQuiet else { return }  // it has been told, or is still being
    if isNews { (label.text, label.alpha, told) = (words, 0, words) }
    tell(isNews)
    if isNews, !isUrgent { after(3) { [weak self, turn] in if let self, self.turn == turn { self.tell(false) } } }
  }

  private func tell(_ isTelling: Bool) {
    (self.isTelling, turn) = (isTelling, turn + 1)
    settle()
  }

  func hear(_ loudness: Float) {
    guard layer.shadowOpacity != loudness else { return }
    let swell = CGFloat(loudness) * 5
    UIView.animate(withDuration: 0.15, delay: 0, options: .beginFromCurrentState) { [self] in
      layer.shadowOpacity = loudness
      transform = CGAffineTransform(scaleX: 1 + swell / bounds.width, y: 1 + swell / bounds.height)
    }
  }

  func reveal(_ isAway: Bool) {
    self.isAway = isAway
    settle()
  }

  /// Takes the shape that fits: gone behind the system's island, a rim around it, or with words below.
  private func settle() {
    let isTelling = isTelling && isAway
    var shape = isAway ? home.insetBy(dx: -5, dy: -5) : home
    let widest = screen.width - 2 * shape.minY, words = label.sizeThatFits(CGSize(width: widest - 40, height: .infinity))
    var corner = home.height / 2 + 5  // runs in parallel with the system's
    if isTelling {
      // Few words fit between the clock and the signal. More of them take the whole row, as a large island of the system does.
      let few = max(shape.width, words.width + 32), width = few <= max(shape.width, 166) ? few : widest
      shape = CGRect(x: home.midX - width / 2, y: shape.minY, width: width, height: home.maxY + words.height + 14 - shape.minY)
      if width == widest { corner = 48 }  // and here with the screen's
    }
    corner = min(corner, shape.height / 2, 48)
    label.bounds.size = words
    UIView.animate(withDuration: 0.55, delay: 0, usingSpringWithDamping: 0.76, initialSpringVelocity: 0, options: .beginFromCurrentState) { [self] in
      (bounds.size, center) = (shape.size, CGPoint(x: shape.midX, y: shape.midY))
      (light.frame, ring.frame, sweep.center) = (bounds, bounds.insetBy(dx: 1.5, dy: 1.5), CGPoint(x: bounds.midX, y: bounds.midY))
      (layer.cornerRadius, ring.layer.cornerRadius) = (corner, corner - 1.5)
      label.center = CGPoint(x: bounds.midX, y: home.maxY - shape.minY + words.height * (isTelling ? 0.5 : -0.5) + 3)
      light.alpha = isAway ? 1 : 0
    }
    UIView.animate(withDuration: isTelling ? 0.35 : 0.1, delay: 0, options: .beginFromCurrentState) { self.label.alpha = isTelling ? 1 : 0 }  // gone before the room is
  }
}

/// Light that lies evenly, or circles with a tail behind it. Only the ring lets it through.
private final class Sweep: UIView {
  override class var layerClass: AnyClass { CAGradientLayer.self }
  private var gradient: CAGradientLayer { layer as! CAGradientLayer }

  init() {
    super.init(frame: CGRect(x: 0, y: 0, width: 1200, height: 1200))  // wide enough at any angle
    (gradient.type, gradient.startPoint, gradient.endPoint) = (.conic, CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.5, y: 0))
    gradient.locations = [0, 0.45, 0.97, 1]
  }
  required init?(coder: NSCoder) { nil }

  func shine(_ color: UIColor, circling: Bool) {
    let fade = CABasicAnimation(keyPath: "colors"), turn = CABasicAnimation(keyPath: "transform.rotation")
    fade.fromValue = gradient.presentation()?.colors
    gradient.colors = (circling ? [0.15, 0.15, 1, 0.15] : [0.7, 0.7, 0.7, 0.7]).map { color.withAlphaComponent($0).cgColor }
    fade.duration = 0.4
    gradient.add(fade, forKey: "fade")
    guard circling else { return gradient.removeAnimation(forKey: "turn") }  // light that lies still costs nothing
    guard gradient.animation(forKey: "turn") == nil else { return }
    (turn.toValue, turn.duration, turn.repeatCount, turn.isRemovedOnCompletion) = (2 * Double.pi, 2.4, .infinity, false)
    turn.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 40, preferred: 30)
    gradient.add(turn, forKey: "turn")
  }
}

/// Tells where the system has its island. It takes the entitlement `com.apple.springboard.system-component-layout-monitoring`.
@objc private protocol LayoutMonitor {
  init()
  func addObserver(_ observer: AnyObject)
  func invalidate()
}

private extension UIScreen {
  /// Where the camera is.
  var cutout: CGRect? {
    let area = responds(to: Selector(("_exclusionArea"))) ? value(forKey: "_exclusionArea") as? NSObject : nil
    return area?.value(forKey: "rect") as? CGRect
  }
}
