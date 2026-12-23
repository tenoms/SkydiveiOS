import UIKit
import os.log

private let ovLog = OSLog(subsystem: "io.github.tenoms.skydive-ios", category: "overlay")

@MainActor final class GlobalOverlay {
  private var window: UIWindow?
  private var registeredContextID: UInt32 = 0
  private var canvas: AnnotationCanvasView?
  private var pillLabel: UILabel?
  private var pillContainer: UIView?
  private var rippleLayer: CAShapeLayer?
  private let screen: PhoneScreen
  private static let overlayLevel: Double = 10_000_010.0

  init(screen: PhoneScreen) {
    self.screen = screen
  }

  func show() {
    guard window == nil else { return }
    let w = SVCreateSystemOverlayWindow(UIScreen.main.bounds, Self.overlayLevel)
    let vc = UIViewController()
    vc.view.backgroundColor = .clear
    vc.view.isUserInteractionEnabled = false
    w.rootViewController = vc

    let c = AnnotationCanvasView(frame: w.bounds)
    c.backgroundColor = .clear
    c.isUserInteractionEnabled = false
    c.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    vc.view.addSubview(c)
    canvas = c

    // Compact non-blocking status pill tucked cleanly below Dynamic Island / notch.
    let pill = UIView()
    pill.backgroundColor = UIColor(red: 0.08, green: 0.11, blue: 0.18, alpha: 0.88)
    pill.layer.cornerRadius = 14
    pill.layer.borderWidth = 0.8
    pill.layer.borderColor = UIColor.white.withAlphaComponent(0.25).cgColor
    pill.isUserInteractionEnabled = false

    let dot = UIView(frame: CGRect(x: 10, y: 11, width: 6, height: 6))
    dot.layer.cornerRadius = 3
    dot.backgroundColor = .systemCyan
    dot.tag = 99
    pill.addSubview(dot)

    let label = UILabel()
    label.font = .systemFont(ofSize: 11.5, weight: .semibold)
    label.textColor = .white
    label.text = "Skydive 就绪"
    label.lineBreakMode = .byTruncatingTail
    label.translatesAutoresizingMaskIntoConstraints = false
    pill.addSubview(label)
    pill.translatesAutoresizingMaskIntoConstraints = false
    vc.view.addSubview(pill)

    NSLayoutConstraint.activate([
      pill.topAnchor.constraint(equalTo: vc.view.topAnchor, constant: 60),
      pill.centerXAnchor.constraint(equalTo: vc.view.centerXAnchor),
      pill.heightAnchor.constraint(equalToConstant: 28),
      pill.widthAnchor.constraint(lessThanOrEqualToConstant: w.bounds.width - 40),
      label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 22),
      label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -12),
      label.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
    ])

    pillLabel = label
    pillContainer = pill
    w.isHidden = false
    let ctxID = SVRegisterSystemOverlayWindow(w, Self.overlayLevel)
    registeredContextID = ctxID
    window = w
    os_log("[SkydiveiOS] OVERLAY_SHOW frame=%{public}@ ctxId=%u level=%.0f", log: ovLog, type: .default,
           NSCoder.string(for: w.frame), ctxID, Self.overlayLevel)
  }

  func updateStatus(_ text: String, dotColor: UIColor = .systemCyan) {
    pillLabel?.text = text
    (pillContainer?.viewWithTag(99))?.backgroundColor = dotColor
  }

  func showRipple(at point: CGPoint, color: UIColor = .systemCyan) {
    guard let window else { return }
    rippleLayer?.removeFromSuperlayer()
    let layer = CAShapeLayer()
    let start = UIBezierPath(arcCenter: point, radius: 8, startAngle: 0, endAngle: .pi * 2, clockwise: true)
    let end = UIBezierPath(arcCenter: point, radius: 34, startAngle: 0, endAngle: .pi * 2, clockwise: true)
    layer.path = start.cgPath
    layer.fillColor = color.withAlphaComponent(0.22).cgColor
    layer.strokeColor = color.cgColor
    layer.lineWidth = 2.5
    window.layer.addSublayer(layer)
    rippleLayer = layer

    let pAnim = CABasicAnimation(keyPath: "path")
    pAnim.fromValue = start.cgPath
    pAnim.toValue = end.cgPath
    let oAnim = CABasicAnimation(keyPath: "opacity")
    oAnim.fromValue = 1.0
    oAnim.toValue = 0.0
    let group = CAAnimationGroup()
    group.animations = [pAnim, oAnim]
    group.duration = 0.42
    group.fillMode = .forwards
    group.isRemovedOnCompletion = false
    layer.add(group, forKey: "ripple")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak layer] in
      layer?.removeFromSuperlayer()
    }
  }

  func applyAnnotation(_ cmd: Message, id: String, preview: Bool = false) -> Bool {
    guard let canvas else { return false }
    let ok = canvas.apply(cmd, id: id, screen: screen, preview: preview)
    return ok
  }

  func discardAnnotation(_ id: String) {
    canvas?.discard(id)
  }

  func clearAnnotations() {
    canvas?.clear()
  }

  func hide() {
    if registeredContextID != 0 {
      SVUnregisterSystemOverlayWindow(registeredContextID)
      registeredContextID = 0
    }
    window?.isHidden = true
    window = nil
    canvas = nil
    pillLabel = nil
    pillContainer = nil
  }
}

private final class AnnotationCanvasView: UIView {
  private var layerMap: [String: CALayer] = [:]
  private var viewMap: [String: UIView] = [:]

  func clear() {
    layerMap.values.forEach { $0.removeFromSuperlayer() }
    layerMap.removeAll()
    viewMap.values.forEach { $0.removeFromSuperview() }
    viewMap.removeAll()
  }

  func discard(_ id: String) {
    layerMap.removeValue(forKey: id)?.removeFromSuperlayer()
    viewMap.removeValue(forKey: id)?.removeFromSuperview()
  }

  func apply(_ cmd: Message, id: String, screen: PhoneScreen, preview: Bool) -> Bool {
    let type = (cmd["type"] as? String ?? "").lowercased()
    if type == "computer.annotations.clear" || type == "computer.clear" {
      clear()
      return true
    }
    let color = parseColor(cmd["color"] as? String ?? cmd["stroke_color"] as? String ?? cmd["stroke"] as? String) ?? .systemRed
    let lineWidth = CGFloat(max(2.0, min(16, cmd.num("width") ?? cmd.num("stroke_width") ?? cmd.num("thickness") ?? cmd.num("size") ?? 4.0)))
    let drawID = (cmd["drawing_id"] as? String) ?? id
    let tool = (cmd["shape"] as? String ?? cmd["tool"] as? String ?? "pen").lowercased()

    // Remove previous version of same drawing_id (preview -> ready replacement).
    discard(drawID)

    if type == "computer.label" || tool == "text" || tool == "text1" || cmd["text"] != nil {
      guard let text = cmd["text"] as? String, !text.isEmpty else { return false }
      let pt = extractPoint(cmd, screen: screen) ?? extractPoints(cmd, screen: screen).first ?? CGPoint(x: 20, y: 100)
      let fsize = CGFloat(max(12, min(26, cmd.num("font_size") ?? cmd.num("size") ?? 16)))

      let label = UILabel()
      label.text = text
      label.font = .systemFont(ofSize: fsize, weight: .semibold)
      label.numberOfLines = 0
      label.lineBreakMode = .byWordWrapping
      // Ensure contrast: white text uses dark translucent pill; colored text uses dark pill with matching border.
      let isWhite = (color == .white)
      label.textColor = isWhite ? .white : .white
      let box = UIView()
      box.backgroundColor = isWhite
        ? UIColor(red: 0.08, green: 0.11, blue: 0.18, alpha: preview ? 0.65 : 0.88)
        : color.withAlphaComponent(preview ? 0.65 : 0.90)
      box.layer.cornerRadius = 10
      box.layer.borderWidth = 1
      box.layer.borderColor = UIColor.white.withAlphaComponent(0.28).cgColor
      box.isUserInteractionEnabled = false

      let maxW = max(120, bounds.width - 32)
      let measured = label.sizeThatFits(CGSize(width: maxW - 20, height: 300))
      let w = min(maxW, measured.width + 20)
      let h = measured.height + 12
      let x = max(12, min(bounds.width - w - 12, pt.x))
      let y = max(92, min(bounds.height - h - 24, pt.y))
      box.frame = CGRect(x: x, y: y, width: w, height: h)
      label.frame = CGRect(x: 10, y: 6, width: w - 20, height: h - 12)
      box.addSubview(label)
      addSubview(box)
      viewMap[drawID] = box
      return true
    }

    var bezier: UIBezierPath?
    if tool == "circle" || type == "computer.circle" {
      if let center = extractPoint(cmd, screen: screen, keys: ["center", "point", "origin"]),
         let r = cmd.num("radius") {
        let rx = CGFloat(r) * (bounds.width / CGFloat(max(1, screen.videoWidth)))
        bezier = UIBezierPath(ovalIn: CGRect(x: center.x - rx, y: center.y - rx, width: rx * 2, height: rx * 2))
      }
    }
    if bezier == nil {
      let pts = extractPoints(cmd, screen: screen)
      if pts.count >= 2 {
        let p = UIBezierPath()
        if tool == "circle" || tool == "oval" || tool == "ellipse" || type == "computer.circle" {
          p.append(UIBezierPath(ovalIn: rectFrom(pts[0], pts.last!)))
        } else if tool == "rect" || tool == "rectangle" || tool == "box" || type == "computer.rect" || type == "computer.box" {
          p.append(UIBezierPath(roundedRect: rectFrom(pts[0], pts.last!), cornerRadius: 8))
        } else {
          p.move(to: pts[0])
          for q in pts.dropFirst() { p.addLine(to: q) }
        }
        bezier = p
      } else if let x = cmd.num("x"), let y = cmd.num("y"),
                let w = cmd.num("width") ?? cmd.num("w"), let h = cmd.num("height") ?? cmd.num("h") {
        let tl = screen.screenPoint(x: x, y: y)
        let br = screen.screenPoint(x: x + w, y: y + h)
        bezier = UIBezierPath(roundedRect: rectFrom(tl, br), cornerRadius: 8)
      }
    }

    guard let path = bezier else { return false }
    let shapeLayer = CAShapeLayer()
    shapeLayer.path = path.cgPath
    shapeLayer.strokeColor = color.withAlphaComponent(preview ? 0.65 : 0.96).cgColor
    shapeLayer.fillColor = UIColor.clear.cgColor
    shapeLayer.lineWidth = lineWidth
    shapeLayer.lineCap = .round
    shapeLayer.lineJoin = .round
    layer.addSublayer(shapeLayer)
    layerMap[drawID] = shapeLayer
    os_log("[SkydiveiOS] OVERLAY_SHAPE id=%{public}@ tool=%{public}@ preview=%d bounds=%{public}@",
           log: ovLog, type: .default, drawID, tool, preview ? 1 : 0, NSCoder.string(for: path.bounds))
    return true
  }

  private func rectFrom(_ a: CGPoint, _ b: CGPoint) -> CGRect {
    CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
  }

  private func extractPoint(_ cmd: Message, screen: PhoneScreen, keys: [String] = ["origin", "point", "center"]) -> CGPoint? {
    if let x = cmd.num("x"), let y = cmd.num("y") { return screen.screenPoint(x: x, y: y) }
    for key in keys {
      if let raw = cmd[key], let p = Message.decodePoint(raw) { return screen.screenPoint(x: p.0, y: p.1) }
    }
    return nil
  }

  private func extractPoints(_ cmd: Message, screen: PhoneScreen) -> [CGPoint] {
    if let raw = cmd["points"] as? [Any] {
      return raw.compactMap { e in
        Message.decodePoint(e).map { screen.screenPoint(x: $0.0, y: $0.1) }
      }
    }
    if let a = extractPoint(cmd, screen: screen, keys: ["start", "from"]),
       let b = extractPoint(cmd, screen: screen, keys: ["end", "to"]) {
      return [a, b]
    }
    return []
  }

  private func parseColor(_ raw: String?) -> UIColor? {
    guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !s.isEmpty else { return nil }
    switch s {
    case "red": return .systemRed
    case "blue": return .systemBlue
    case "green": return .systemGreen
    case "yellow": return .systemYellow
    case "orange": return .systemOrange
    case "purple": return .systemPurple
    case "pink": return .systemPink
    case "cyan": return .systemCyan
    case "white": return .white
    case "black": return .black
    default:
      var hex = s
      if hex.hasPrefix("#") { hex.removeFirst() }
      guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
      return UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
  }
}
