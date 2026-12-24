import UIKit

/// One finished or in-progress annotation, in overlay points.
struct Mark {
  let id: String, anchor: CGPoint
  let path: UIBezierPath  // the drawn shape, or the background box of a label
  var stroke: UIColor?, fill: UIColor?, text: NSAttributedString?, erases = false

  static let textOptions: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading], padding = CGSize(width: 9, height: 4)
  var bounds: CGRect { path.bounds.insetBy(dx: -path.lineWidth / 2, dy: -path.lineWidth / 2) }

  func draw() {
    if erases { return path.stroke(with: .clear, alpha: 1) }
    if let fill {
      fill.setFill()
      path.fill()
    }
    if let stroke {
      if text == nil, stroke.cgColor.alpha > 0.75 {
        // A thin contrasting edge keeps the line readable on any app background.
        let halo = path.copy() as! UIBezierPath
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
    return (0..<9).filter { area.contains(CGPoint(x: bounds.minX + bounds.width * (CGFloat($0) + 0.5) / 9, y: bounds.midY)) }.count > 4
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
    if count == 1 { addLine(to: CGPoint(x: points[0].x + 0.01, y: points[0].y)) }  // a dot

    func direction(_ a: CGPoint, _ b: CGPoint) -> CGVector {
      let length = hypot(b.x - a.x, b.y - a.y)
      return length > 0 ? CGVector(dx: (b.x - a.x) / length, dy: (b.y - a.y) / length) : .zero
    }
    let tangents: [CGVector] = points.indices.map { i in
      guard closed || (i > 0 && i < count - 1) else { return .zero }
      let before = points[(i + count - 1) % count], after = points[(i + 1) % count], u = direction(before, points[i]), v = direction(points[i], after)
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
  convenience init?(ink name: String) {
    let name = name.trimmed.lowercased(), hex = name.hasPrefix("#") ? String(name.dropFirst()) : name
    if let color = Self.named[name] {
      self.init(cgColor: color.cgColor)
    } else if [6, 8].contains(hex.count), let bits = UInt32(hex.count == 6 ? hex + "ff" : hex, radix: 16) {
      let channel = { (shift: UInt32) in CGFloat(bits >> shift & 0xFF) / 255 }
      self.init(red: channel(24), green: channel(16), blue: channel(8), alpha: channel(0))
    } else { return nil }
  }

  /// Near-black or near-white, whichever reads better against this colour.
  var contrasting: UIColor {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
    getRed(&r, green: &g, blue: &b, alpha: nil)
    return r * 0.299 + g * 0.587 + b * 0.114 > 0.48 ? UIColor(red: 0.055, green: 0.073, blue: 0.12, alpha: 0.94) : UIColor(white: 1, alpha: 0.96)
  }
}
