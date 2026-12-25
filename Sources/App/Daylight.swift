import SwiftUI

/// The light outside at some moment: always on the way from one of these to the next.
struct Daylight {
  /// Straight up, at the horizon and straight down, the sunny and the shady side of a cloud, and the stars.
  enum Light {
    case dawn, day, dusk, night
    var palette: [SIMD3<Float>] { Self.palettes[self]! }
    private static let palettes = [
      dawn: rgb(0x24386F, 0xF0A58F, 0xE8C6CF, 0xFFE9DC, 0x9C93BE, 0), day: rgb(0x0F4FAE, 0x8CC8F2, 0x7DBDF0, 0xFFFFFF, 0x8FB4DE, 0),
      dusk: rgb(0x231F58, 0xEE8465, 0xF0A98C, 0xFFD2AE, 0x8A6A9C, 0), night: rgb(0x050A20, 0x2A4684, 0x070E28, 0x7083BC, 0x162248, 0xFFFFFF),
    ]
    private static func rgb(_ hex: UInt32...) -> [SIMD3<Float>] { hex.map { SIMD3(Float($0 >> 16 & 255), Float($0 >> 8 & 255), Float($0 & 255)) / 255 } }
  }
  private static let hours: [(Double, Light)] = [(4.5, .dusk), (6.5, .dawn), (8.5, .day), (16.5, .day), (18.5, .dusk)]

  let from: Light, to: Light, share: Double

  /// Night whenever the phone is set to dark. Otherwise by the clock, with a sunset that lasts until morning.
  init(isDark: Bool, at date: Date = Date()) {
    let hour = date.timeIntervalSince(Calendar.current.startOfDay(for: date)) / 3600, hours = Self.hours
    if !isDark, let next = hours.firstIndex(where: { $0.0 > hour }), next > 0 {
      (from, to, share) = (hours[next - 1].1, hours[next].1, (hour - hours[next - 1].0) / (hours[next].0 - hours[next - 1].0))
    } else {
      (from, to, share) = isDark ? (.night, .night, 0) : (.dusk, .dusk, 0)
    }
  }

  var palette: [SIMD3<Float>] { zip(from.palette, to.palette).map { $0 + ($1 - $0) * Float(share) } }

  /// The same for the interface, by its place in the list.
  func colour(_ i: Int) -> Color {
    let c = palette[i]
    return Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z))
  }
}
