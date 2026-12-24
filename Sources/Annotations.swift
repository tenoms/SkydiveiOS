import UIKit

/// One finished or in-progress annotation, in overlay points.
struct Mark {
  let id: String
  let anchor: CGPoint
  let path: UIBezierPath  // the drawn shape, or the background box of a label
  var stroke: UIColor?
  var fill: UIColor?
  var text: NSAttributedString?
  var erases = false

  static let textOptions: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
  static let padding = CGSize(width: 9, height: 4)
  var bounds: CGRect { path.bounds.insetBy(dx: -path.lineWidth / 2, dy: -path.lineWidth / 2) }

  func draw() {
    if erases { return path.stroke(with: .clear, alpha: 1) }
    if let fill { fill.setFill(); path.fill() }
    if let stroke {
      if text == nil, stroke.cgColor.alpha > 0.75, let halo = path.copy() as? UIBezierPath {
        // A thin contrasting edge keeps the line readable on any app background.
        halo.lineWidth += 2.5
        stroke.contrasting.withAlphaComponent(0.6).setStroke()
        halo.stroke()
      }
      stroke.setStroke()
      path.stroke()
    }
    text?.draw(with: path.bounds.insetBy(dx: Self.padding.width, dy: Self.padding.height), options: Self.textOptions, context: nil)
  }

  /// Whether an eraser stroke runs over most of this label.
  func isCovered(by eraser: Mark) -> Bool {
    let area = eraser.path.cgPath.copy(strokingWithWidth: eraser.path.lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 10)
    let samples = (0..<9).map { CGPoint(x: bounds.minX + bounds.width * (CGFloat($0) + 0.5) / 9, y: bounds.midY) }
    return samples.filter { area.contains($0) }.count > 4
  }
}

/// Draws the assistant's ink, shapes and labels in arrival order.
final class InkCanvas: UIView {
  private(set) var marks = [Mark]()
  private var drafts = [String: Mark]()
  private var selection: CGRect?
  private var labelBackground = true

  private static let pens: [String: (width: CGFloat, alpha: CGFloat)] = [
    "pen": (4, 1), "pen1": (4, 1), "pen2": (4, 1), "pen3": (4, 1), "pen4": (7, 0.92), "pen5": (12, 0.42), "pen6": (20, 0.3), "pen7": (3.5, 0.95),
    "bg": (14, 0.36), "marker": (14, 0.36), "highlighter": (14, 0.36), "eraser": (24, 1),
  ]
  private nonisolated static let shapes: Set = ["line", "arrow", "polyline", "circle", "arc", "box", "rect", "fill", "platter"]

  nonisolated static func handles(_ kind: String) -> Bool {
    ["computer.ink", "computer.label", "computer.annotations.clear"].contains(kind) || shapes.contains(String(kind.dropFirst(9)))
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear
    isUserInteractionEnabled = false
    isHidden = true
    autoresizingMask = [.flexibleWidth, .flexibleHeight]
  }
  required init?(coder: NSCoder) { nil }

  override func draw(_ rect: CGRect) {
    marks.forEach { $0.draw() }
    drafts.values.forEach { $0.draw() }
  }

  func clear() {
    marks.removeAll()
    drafts.removeAll()
    selection = nil
    refresh()
  }

  func discardDraft(_ id: String) {
    if drafts.removeValue(forKey: id) != nil { refresh() }
  }

  func apply(_ cmd: Message, id: String, screen: PhoneScreen, preview: Bool = false) -> Bool {
    guard let kind = cmd["type"] as? String else { return false }
    let tool = (kind == "computer.ink" ? cmd["tool"] as? String ?? "pen" : String(kind.dropFirst(9))).lowercased()
    let gesture = (cmd["gesture"] as? String ?? "").lowercased()
    defer { refresh() }
    if !preview { drafts[id] = nil }

    switch tool {
    case "annotations.clear":
      if !preview { clear() }
      return true
    case "selection":
      return preview || select(cmd, gesture: gesture, screen: screen)
    case "bg" where ["on", "off", "system"].contains(gesture):
      if !preview { labelBackground = gesture != "off" }
      return true
    default: break
    }

    guard let mark = makeMark(cmd, tool: tool, id: cmd["drawing_id"] as? String ?? id, screen: screen) else { return false }
    if preview {
      drafts[id] = mark
      return true
    }
    // The same id, or a label written on the same spot, replaces the earlier one.
    marks.removeAll { $0.id == mark.id || ($0.text != nil && mark.text != nil && $0.anchor == mark.anchor) }
    // Pixels are erased as they are painted; a label that is mostly rubbed out goes away entirely.
    if mark.erases { marks.removeAll { $0.text != nil && $0.isCovered(by: mark) } }
    marks.append(mark)
    return true
  }

  private func refresh() {
    while marks.first?.erases == true { marks.removeFirst() }  // nothing beneath it left to erase
    isHidden = marks.isEmpty && drafts.isEmpty
    setNeedsDisplay()
  }

  /// The lasso is never drawn: it only tells a following `cut` which marks to remove.
  private func select(_ cmd: Message, gesture: String, screen: PhoneScreen) -> Bool {
    switch gesture {
    case "cut":
      guard let area = selection else { return false }
      marks.removeAll { !$0.erases && area.contains(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY)) }
      selection = nil
    case "clear", "cancel":
      selection = nil
    case "", "stroke":
      guard let points = points(cmd, screen: screen), points.count > 1 else { return false }
      selection = UIBezierPath(polyline: points).bounds
    default:
      return false
    }
    return true
  }

  /// Points come as "x,y" strings in video pixels. A signed component is relative to the previous point.
  private func points(_ cmd: Message, screen: PhoneScreen) -> [CGPoint]? {
    var raw = cmd["points"] as? [Any] ?? []
    if raw.isEmpty { raw = [cmd["from"], cmd["to"]].compactMap { $0 } }
    if raw.isEmpty { raw = [cmd["origin"] ?? cmd["center"] ?? cmd["point"]].compactMap { $0 } }
    var last: CGPoint?, out = [CGPoint]()
    for item in raw {
      let pair = (item as? String)?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        ?? (item as? [NSNumber])?.map(\.stringValue) ?? []
      guard pair.count == 2, var x = Double(pair[0]), var y = Double(pair[1]), x.isFinite, y.isFinite else { return nil }
      if let last, item is String {
        if "+-".contains(pair[0].prefix(1)) { x += last.x }
        if "+-".contains(pair[1].prefix(1)) { y += last.y }
      }
      last = CGPoint(x: x, y: y)
      out.append(screen.point(CGPoint(x: x, y: y)))
    }
    return out.isEmpty ? nil : out
  }

  private func makeMark(_ cmd: Message, tool: String, id: String, screen: PhoneScreen) -> Mark? {
    guard let points = points(cmd, screen: screen), let start = points.first, let end = points.last else { return nil }
    let color = UIColor(ink: cmd["color"]), size = (cmd.num("size") ?? cmd.num("width")).map { CGFloat($0) }
    if ["text1", "text", "label"].contains(tool) {
      guard let text = cmd["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
      return makeLabel(text, id: id, at: start, color: color ?? .white, size: size ?? 16)
    }

    let scale = screen.bounds.width / CGFloat(screen.videoWidth), pen = Self.pens[tool]
    let ink = color ?? .systemRed
    let path: UIBezierPath
    var stroke: UIColor? = ink.withAlphaComponent(pen?.alpha ?? 1), fill = UIColor(ink: cmd["fill"])
    switch tool {
    case "circle", "arc":
      guard let radius = cmd.num("radius"), radius > 0 else { return nil }
      path = UIBezierPath(arcCenter: start, radius: CGFloat(radius) * scale,
                          startAngle: CGFloat(cmd.num("start_degrees") ?? 0) * .pi / 180,
                          endAngle: CGFloat(cmd.num("end_degrees") ?? 360) * .pi / 180, clockwise: true)
    case "box", "rect", "fill", "platter":
      guard start != end else { return nil }
      let rect = CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).standardized
      path = UIBezierPath(roundedRect: rect, cornerRadius: CGFloat(cmd.num("radius") ?? (tool == "platter" ? 8 : 0)) * scale)
      if tool == "fill" || tool == "platter" { (fill, stroke) = (fill ?? ink.withAlphaComponent(tool == "fill" ? 1 : 0.25), nil) }
    case "line", "polyline":
      path = UIBezierPath(polyline: points)
    case "arrow":
      path = UIBezierPath(polyline: points)
      let angle = atan2(end.y - start.y, end.x - start.x), arm = max(11, (size ?? 4) * 3) * scale
      for side in [-0.51, 0.51] {
        path.move(to: end)
        path.addLine(to: CGPoint(x: end.x - arm * cos(angle + side), y: end.y - arm * sin(angle + side)))
      }
    default:
      guard pen != nil else { return nil }  // never guess: an unknown tool drawn as a pen leaves stray lines
      path = UIBezierPath(smoothing: points)
    }
    path.lineWidth = min(240, max(1.6, (size ?? pen?.width ?? 4) * scale))
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    return Mark(id: id, anchor: start, path: path, stroke: stroke, fill: fill, erases: tool == "eraser")
  }

  private func makeLabel(_ value: String, id: String, at anchor: CGPoint, color: UIColor, size: CGFloat) -> Mark {
    var style: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: min(40, max(10, size)), weight: .semibold), .foregroundColor: color]
    if !labelBackground { style.merge([.strokeColor: color.contrasting, .strokeWidth: -3]) { $1 } }
    let text = NSAttributedString(string: value, attributes: style), pad = Mark.padding
    // Stay on screen and clear of the status pill.
    let area = bounds.inset(by: UIEdgeInsets(top: 92, left: 8, bottom: 24, right: 8))
    let need = text.boundingRect(with: CGSize(width: area.width - 2 * pad.width, height: area.height), options: Mark.textOptions, context: nil).integral.size
    var box = CGRect(origin: anchor, size: need).insetBy(dx: -pad.width, dy: -pad.height)
    box.origin.x = max(area.minX, min(box.minX, area.maxX - box.width))
    box.origin.y = max(area.minY, min(box.minY, area.maxY - box.height))
    // Text wraps sooner on a phone than the service expects, so step below any label it would cover.
    var free = box
    while let hit = marks.first(where: { $0.text != nil && $0.id != id && $0.anchor != anchor && $0.path.bounds.intersects(free) }) {
      free.origin.y = hit.path.bounds.maxY + 2
    }
    if free.maxY <= area.maxY { box = free }
    return Mark(id: id, anchor: anchor, path: UIBezierPath(roundedRect: box, cornerRadius: 9),
                stroke: labelBackground ? color.withAlphaComponent(0.34) : nil, fill: labelBackground ? color.contrasting : nil, text: text)
  }
}

extension UIBezierPath {
  convenience init(polyline points: [CGPoint]) {
    self.init()
    move(to: points[0])
    points.dropFirst().forEach(addLine)
  }

  /// Threads a curve through sampled pen points. Gentle turns become round, so a circle sent as a dozen points looks like one;
  /// sharper turns stay corners, so a hand-drawn box stays a box.
  convenience init(smoothing raw: [CGPoint]) {
    self.init()
    var points = raw.reduce(into: [CGPoint]()) { if $0.last != $1 { $0.append($1) } }
    let closed = points.count > 3 && points.first == points.last
    if closed { points.removeLast() }
    let count = points.count
    move(to: points[0])
    guard count > 1 else {
      addLine(to: CGPoint(x: points[0].x + 0.01, y: points[0].y))  // a dot
      return
    }

    func direction(_ a: CGPoint, _ b: CGPoint) -> CGVector {
      let length = hypot(b.x - a.x, b.y - a.y)
      return length > 0 ? CGVector(dx: (b.x - a.x) / length, dy: (b.y - a.y) / length) : .zero
    }
    let tangents: [CGVector] = points.indices.map { i in
      guard closed || (i > 0 && i < count - 1) else { return .zero }
      let before = points[(i + count - 1) % count], after = points[(i + 1) % count]
      let u = direction(before, points[i]), v = direction(points[i], after)
      return u.dx * v.dx + u.dy * v.dy > 0.55 ? direction(before, after) : .zero  // turns under about 57°
    }
    for i in 0..<(closed ? count : count - 1) {
      let j = (i + 1) % count, a = points[i], b = points[j], reach = hypot(b.x - a.x, b.y - a.y) / 3
      addCurve(to: b, controlPoint1: CGPoint(x: a.x + tangents[i].dx * reach, y: a.y + tangents[i].dy * reach),
               controlPoint2: CGPoint(x: b.x - tangents[j].dx * reach, y: b.y - tangents[j].dy * reach))
    }
    if closed { close() }
  }
}

extension UIColor {
  private static let named: [String: UIColor] = [
    "red": .systemRed, "orange": .systemOrange, "yellow": .systemYellow, "green": .systemGreen, "mint": .systemMint, "teal": .systemTeal,
    "cyan": .systemCyan, "blue": .systemBlue, "indigo": .systemIndigo, "purple": .systemPurple, "pink": .systemPink, "magenta": .magenta,
    "brown": .systemBrown, "gray": .systemGray, "grey": .systemGray, "white": .white, "black": .black,
  ]

  /// A colour name, #RRGGBB or #RRGGBBAA.
  convenience init?(ink raw: Any?) {
    guard let name = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
    if let color = Self.named[name] {
      self.init(cgColor: color.cgColor)
      return
    }
    let hex = name.hasPrefix("#") ? String(name.dropFirst()) : name
    guard [6, 8].contains(hex.count), let bits = UInt32(hex, radix: 16) else { return nil }
    let rgba = hex.count == 6 ? bits << 8 | 0xFF : bits
    let channel = { (shift: UInt32) in CGFloat(rgba >> shift & 0xFF) / 255 }
    self.init(red: channel(24), green: channel(16), blue: channel(8), alpha: channel(0))
  }

  /// Near-black or near-white, whichever reads better against this colour.
  var contrasting: UIColor {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
    getRed(&r, green: &g, blue: &b, alpha: nil)
    return r * 0.299 + g * 0.587 + b * 0.114 > 0.48 ? UIColor(red: 0.055, green: 0.073, blue: 0.12, alpha: 0.94) : UIColor(white: 1, alpha: 0.96)
  }
}
