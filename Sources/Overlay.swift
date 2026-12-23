import UIKit

@MainActor final class GlobalOverlay {
  private var window: UIWindow?
  private var canvas: AnnotationCanvasView?
  private var pillLabel: UILabel?
  private var pillContainer: UIView?
  private var rippleLayer: CAShapeLayer?
  private let screen: PhoneScreen

  init(screen: PhoneScreen) {
    self.screen = screen
  }

  func show() {
    guard window == nil else { return }
    let w = UIWindow(frame: UIScreen.main.bounds)
    w.windowLevel = UIWindow.Level(rawValue: 2000)
    w.isUserInteractionEnabled = false
    w.backgroundColor = .clear

    let c = AnnotationCanvasView(frame: w.bounds)
    c.backgroundColor = .clear
    c.isUserInteractionEnabled = false
    c.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    w.addSubview(c)
    canvas = c

    // Compact non-blocking status pill tucked cleanly below Dynamic Island / notch.
    let pill = UIView()
    pill.backgroundColor = UIColor(red: 0.08, green: 0.11, blue: 0.18, alpha: 0.86)
    pill.layer.cornerRadius = 14
    pill.layer.borderWidth = 0.8
    pill.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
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
    w.addSubview(pill)

    NSLayoutConstraint.activate([
      pill.topAnchor.constraint(equalTo: w.topAnchor, constant: 60),
      pill.centerXAnchor.constraint(equalTo: w.centerXAnchor),
      pill.heightAnchor.constraint(equalToConstant: 28),
      pill.widthAnchor.constraint(lessThanOrEqualToConstant: w.bounds.width - 40),
      label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 22),
      label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -12),
      label.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
    ])

    pillLabel = label
    pillContainer = pill
    w.isHidden = false
    window = w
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
    window?.isHidden = true
    window = nil
    canvas = nil
    pillLabel = nil
    pillContainer = nil
  }
}

private final class AnnotationCanvasView: UIView {
  private struct Item {
    let id: String
    let path: UIBezierPath?
    let stroke: UIColor
    let fill: UIColor?
    let text: String?
    let origin: CGPoint?
    let fontSize: CGFloat
    let preview: Bool
  }

  private var items: [String: Item] = [:]

  func clear() {
    items.removeAll()
    setNeedsDisplay()
  }

  func discard(_ id: String) {
    if items.removeValue(forKey: id) != nil { setNeedsDisplay() }
  }

  func apply(_ cmd: Message, id: String, screen: PhoneScreen, preview: Bool) -> Bool {
    let type = (cmd["type"] as? String ?? "").lowercased()
    if type == "computer.annotations.clear" || type == "computer.clear" {
      clear()
      return true
    }
    let color = parseColor(cmd["color"] as? String ?? cmd["stroke_color"] as? String ?? cmd["stroke"] as? String) ?? .systemRed
    let lineWidth = CGFloat(max(1.5, min(14, cmd.num("width") ?? cmd.num("stroke_width") ?? cmd.num("thickness") ?? 3.5)))
    let drawID = (cmd["drawing_id"] as? String) ?? id
    let tool = (cmd["shape"] as? String ?? cmd["tool"] as? String ?? "pen").lowercased()

    if type == "computer.label" || tool == "text" || tool == "text1" || cmd["text"] != nil {
      guard let text = cmd["text"] as? String, !text.isEmpty else { return false }
      let pt = extractPoint(cmd, screen: screen) ?? CGPoint(x: bounds.midX - 40, y: 120)
      let fsize = CGFloat(max(12, min(32, cmd.num("font_size") ?? cmd.num("size") ?? 16)))
      items[drawID] = Item(id: drawID, path: nil, stroke: color, fill: nil, text: text, origin: pt, fontSize: fsize, preview: preview)
      setNeedsDisplay()
      return true
    }

    if tool == "circle" || type == "computer.circle" {
      if let center = extractPoint(cmd, screen: screen, keys: ["center", "point", "origin"]),
         let r = cmd.num("radius") {
        let rx = CGFloat(r) * (bounds.width / CGFloat(max(1, screen.videoWidth)))
        let rect = CGRect(x: center.x - rx, y: center.y - rx, width: rx * 2, height: rx * 2)
        let path = UIBezierPath(ovalIn: rect); path.lineWidth = lineWidth
        items[drawID] = Item(id: drawID, path: path, stroke: color, fill: nil, text: nil, origin: nil, fontSize: 15, preview: preview)
        setNeedsDisplay(); return true
      }
    }

    let pts = extractPoints(cmd, screen: screen)
    if pts.count >= 2 {
      let path = UIBezierPath()
      path.lineWidth = lineWidth
      path.lineCapStyle = .round
      path.lineJoinStyle = .round
      if tool == "circle" || tool == "oval" || tool == "ellipse" || type == "computer.circle" {
        let rect = rectFrom(pts[0], pts.last!)
        path.append(UIBezierPath(ovalIn: rect))
      } else if tool == "rect" || tool == "rectangle" || tool == "box" || type == "computer.rect" || type == "computer.box" {
        let rect = rectFrom(pts[0], pts.last!)
        path.append(UIBezierPath(roundedRect: rect, cornerRadius: 8))
      } else {
        path.move(to: pts[0])
        for p in pts.dropFirst() { path.addLine(to: p) }
      }
      items[drawID] = Item(id: drawID, path: path, stroke: color, fill: nil, text: nil, origin: nil, fontSize: 15, preview: preview)
      setNeedsDisplay()
      return true
    }

    if let x = cmd.num("x"), let y = cmd.num("y"), let w = cmd.num("width") ?? cmd.num("w"), let h = cmd.num("height") ?? cmd.num("h") {
      let tl = screen.screenPoint(x: x, y: y)
      let br = screen.screenPoint(x: x + w, y: y + h)
      let path = UIBezierPath(roundedRect: rectFrom(tl, br), cornerRadius: 8)
      path.lineWidth = lineWidth
      items[drawID] = Item(id: drawID, path: path, stroke: color, fill: nil, text: nil, origin: nil, fontSize: 15, preview: preview)
      setNeedsDisplay()
      return true
    }
    return false
  }

  override func draw(_ rect: CGRect) {
    for item in items.values {
      if let path = item.path {
        item.stroke.withAlphaComponent(item.preview ? 0.65 : 0.95).setStroke()
        path.stroke()
      }
      if let text = item.text, let origin = item.origin {
        let attrs: [NSAttributedString.Key: Any] = [
          .font: UIFont.systemFont(ofSize: item.fontSize, weight: .bold),
          .foregroundColor: UIColor.white,
        ]
        let s = (text as NSString).size(withAttributes: attrs)
        let padX: CGFloat = 10, padY: CGFloat = 5
        let x = max(8, min(bounds.width - s.width - padX * 2 - 8, origin.x))
        let y = max(50, min(bounds.height - s.height - padY * 2 - 8, origin.y))
        let bgRect = CGRect(x: x, y: y, width: s.width + padX * 2, height: s.height + padY * 2)
        let bg = UIBezierPath(roundedRect: bgRect, cornerRadius: 8)
        item.stroke.withAlphaComponent(item.preview ? 0.65 : 0.9).setFill()
        bg.fill()
        (text as NSString).draw(at: CGPoint(x: x + padX, y: y + padY), withAttributes: attrs)
      }
    }
  }

  private func rectFrom(_ a: CGPoint, _ b: CGPoint) -> CGRect {
    CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
  }

  private func extractPoint(_ cmd: Message, screen: PhoneScreen, keys: [String] = ["origin", "point", "center"]) -> CGPoint? {
    if let x = cmd.num("x"), let y = cmd.num("y") { return screen.screenPoint(x: x, y: y) }
    for key in keys {
      if let d = cmd[key] as? Message, let x = d.num("x"), let y = d.num("y") { return screen.screenPoint(x: x, y: y) }
      if let arr = cmd[key] as? [Any], arr.count >= 2,
         let x = (arr[0] as? NSNumber)?.doubleValue, let y = (arr[1] as? NSNumber)?.doubleValue {
        return screen.screenPoint(x: x, y: y)
      }
    }
    return nil
  }

  private func extractPoints(_ cmd: Message, screen: PhoneScreen) -> [CGPoint] {
    if let raw = cmd["points"] as? [Any] {
      return raw.compactMap { e in
        if let d = e as? Message, let x = d.num("x"), let y = d.num("y") { return screen.screenPoint(x: x, y: y) }
        if let a = e as? [Any], a.count >= 2,
           let x = (a[0] as? NSNumber)?.doubleValue, let y = (a[1] as? NSNumber)?.doubleValue {
          return screen.screenPoint(x: x, y: y)
        }
        return nil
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
