import UIKit

/// Draws the assistant's ink, shapes and labels in arrival order.
final class InkCanvas: UIView {
  private(set) var marks = [Mark]() { didSet { setNeedsDisplay() } }
  /// When it turns, the marks no longer lie on what they were drawn for.
  var screen: PhoneScreen {
    didSet {
      clear()
      (bounds, transform) = (screen.bounds, screen.rotation)
    }
  }
  private var drafts = [String: Mark]() { didSet { setNeedsDisplay() } }
  private var lasso: CGRect?, labelBackground = true

  static let commands: Set = ["ink", "label", "annotations.clear", "line", "arrow", "polyline", "circle", "arc", "box", "rect", "fill", "platter"]
  private static let pens: [String: (width: CGFloat, alpha: CGFloat)] = [
    "pen": (4, 1), "pen1": (4, 1), "pen2": (4, 1), "pen3": (4, 1), "pen4": (7, 0.92), "pen5": (12, 0.42), "pen6": (20, 0.3), "pen7": (3.5, 0.95),
    "bg": (14, 0.36), "marker": (14, 0.36), "highlighter": (14, 0.36), "eraser": (24, 1),
  ]

  init(_ screen: PhoneScreen) {
    self.screen = screen
    super.init(frame: screen.bounds)
    backgroundColor = .clear
  }
  required init?(coder: NSCoder) { nil }

  override func draw(_ rect: CGRect) { (marks + drafts.values).forEach { $0.draw() } }

  func clear() { (marks, drafts, lasso) = ([], [:], nil) }
  func discardDraft(_ id: String) { drafts[id] = nil }

  /// Draws one command, or reports that it makes no sense. A preview stays only until the command itself arrives.
  func apply(_ command: Message, id: String, preview: Bool = false) -> Bool {
    let tool = (command.kind == "ink" ? command["tool"] as? String ?? "pen" : command.kind).lowercased(), gesture = command.text("gesture").lowercased()
    if !preview { drafts[id] = nil }

    switch (tool, gesture) {
    case ("annotations.clear", _), ("selection", _), ("bg", "on"), ("bg", "off"), ("bg", "system"):
      if preview { return true }  // these leave nothing to see
      if tool == "bg" { labelBackground = gesture != "off" } else if tool != "selection" { clear() } else { return select(command, gesture) }
    default:
      guard let mark = mark(command, tool, id: command["drawing_id"] as? String ?? id) else { return false }
      if preview { drafts[id] = mark } else {
        // The same id, or a label written on the same spot, replaces the earlier one. Pixels are erased as they are
        // painted, but a label that is mostly rubbed out goes away entirely.
        marks.removeAll { $0.id == mark.id || $0.text != nil && (mark.text != nil && $0.anchor == mark.anchor || mark.erases && $0.isCovered(by: mark)) }
        marks.append(mark)
      }
    }
    return true
  }

  /// The lasso is never drawn: it only tells a following `cut` which marks to remove.
  private func select(_ command: Message, _ gesture: String) -> Bool {
    if gesture.isEmpty || gesture == "stroke" {
      guard let points = points(command), points.count > 1 else { return false }
      lasso = UIBezierPath(polyline: points).bounds
      return true
    }
    guard gesture == "cut" && lasso != nil || gesture == "clear" || gesture == "cancel" else { return false }
    if gesture == "cut" { marks.removeAll { !$0.erases && lasso!.contains(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY)) } }
    lasso = nil
    return true
  }

  /// Points come as "x,y" strings in video pixels. A signed component is relative to the previous point.
  private func points(_ command: Message) -> [CGPoint]? {
    var raw = command["points"] as? [Any] ?? []
    if raw.isEmpty { raw = ["from", "to"].compactMap { command[$0] } }
    if raw.isEmpty { raw = [command["origin"] ?? command["center"] ?? command["point"]].compactMap { $0 } }
    var points = [CGPoint]()
    for item in raw {
      let pair = (item as? String)?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } ?? (item as? [NSNumber])?.map(\.stringValue) ?? []
      guard pair.count == 2, let x = Double(pair[0]), let y = Double(pair[1]), x.isFinite, y.isFinite else { return nil }
      let signed = pair.map { item is String && "+-".contains($0.prefix(1)) }, last = points.last ?? .zero
      points.append(CGPoint(x: signed[0] ? last.x + x : x, y: signed[1] ? last.y + y : y))
    }
    return points.isEmpty ? nil : points.map(screen.point)
  }

  private func mark(_ command: Message, _ tool: String, id: String) -> Mark? {
    guard let points = points(command), let start = points.first, let end = points.last else { return nil }
    let color = UIColor(ink: command.text("color")), size = (command.num("size") ?? command.num("width")).map { CGFloat($0) }
    if ["text1", "text", "label"].contains(tool) {
      let text = command.text("text")
      return text.trimmed.isEmpty ? nil : label(text, id: id, at: start, color ?? .white, size: size ?? 16)
    }

    let scale = screen.bounds.width / screen.video.width, pen = Self.pens[tool], ink = color ?? .systemRed, path: UIBezierPath
    var stroke: UIColor? = ink.withAlphaComponent(pen?.alpha ?? 1), fill = UIColor(ink: command.text("fill"))
    switch tool {
    case "circle", "arc":
      guard let radius = command.num("radius"), radius > 0 else { return nil }
      let angle = { (key: String, normal: Double) in (command.num(key) ?? normal) * .pi / 180 }
      path = UIBezierPath(arcCenter: start, radius: radius * scale, startAngle: angle("start_degrees", 0), endAngle: angle("end_degrees", 360), clockwise: true)
    case "box", "rect", "fill", "platter":
      guard start != end else { return nil }
      let rect = CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).standardized
      path = UIBezierPath(roundedRect: rect, cornerRadius: (command.num("radius") ?? (tool == "platter" ? 8 : 0)) * scale)
      if tool == "fill" || tool == "platter" { (fill, stroke) = (fill ?? ink.withAlphaComponent(tool == "fill" ? 1 : 0.25), nil) }
    case "line", "polyline", "arrow":
      path = UIBezierPath(polyline: points)
      let angle = atan2(end.y - start.y, end.x - start.x), arm = max(11, (size ?? 4) * 3) * scale
      for side in tool == "arrow" ? [-0.51, 0.51] : [] {
        path.move(to: end)
        path.addLine(to: CGPoint(x: end.x - arm * cos(angle + side), y: end.y - arm * sin(angle + side)))
      }
    default:
      guard pen != nil else { return nil }  // never guess: an unknown tool drawn as a pen leaves stray lines
      path = UIBezierPath(smoothing: points)
    }
    path.lineWidth = min(240, max(1.6, (size ?? pen?.width ?? 4) * scale))
    (path.lineCapStyle, path.lineJoinStyle) = (.round, .round)
    return Mark(id: id, anchor: start, path: path, stroke: stroke, fill: fill, erases: tool == "eraser")
  }

  private func label(_ value: String, id: String, at anchor: CGPoint, _ color: UIColor, size: CGFloat) -> Mark {
    var style: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: min(40, max(10, size)), weight: .semibold), .foregroundColor: color]
    if !labelBackground { (style[.strokeColor], style[.strokeWidth]) = (color.contrasting, -3) }
    let text = NSAttributedString(string: value, attributes: style), pad = Mark.padding
    // Stay on screen and clear of the status, which is at the side while the phone lies.
    let (top, side) = screen.turns % 2 == 0 ? (92.0, 8.0) : (8, 60), area = bounds.inset(by: UIEdgeInsets(top: top, left: side, bottom: 24, right: side))
    let need = text.boundingRect(with: CGSize(width: area.width - 2 * pad.width, height: area.height), options: Mark.textOptions, context: nil).integral.size
    var box = CGRect(origin: anchor, size: need).insetBy(dx: -pad.width, dy: -pad.height)
    box.origin = CGPoint(x: max(area.minX, min(box.minX, area.maxX - box.width)), y: max(area.minY, min(box.minY, area.maxY - box.height)))
    // Text wraps sooner on a phone than the service expects, so step below any label it would cover.
    var free = box
    while let hit = marks.first(where: { $0.text != nil && $0.id != id && $0.anchor != anchor && $0.path.bounds.intersects(free) }) {
      free.origin.y = hit.path.bounds.maxY + 2
    }
    return Mark(id: id, anchor: anchor, path: UIBezierPath(roundedRect: free.maxY <= area.maxY ? free : box, cornerRadius: 9),
                stroke: labelBackground ? color.withAlphaComponent(0.34) : nil, fill: labelBackground ? color.contrasting : nil, text: text)
  }
}
