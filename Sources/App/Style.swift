import SwiftUI

extension Color {
  /// Lets things go on.
  static let azure = Color(0x1F78F2)
  /// Ends them, and marks what needs the user's attention. Never the other way round.
  static let ripcord = Color(0xFF5A1F)

  // These follow the appearance of the phone. Anything on the bare sky is white instead.
  static let words = Color(0x0B1636, dark: 0xFFFFFF)
  static let pane = Color(0xFFFFFF, dark: 0x14224A)
  static let page = Color(0xEDF3FA, dark: 0x0A1230)

  init(_ hex: UInt32, dark: UInt32? = nil) {
    self.init(UIColor {
      let hex = $0.userInterfaceStyle == .dark ? dark ?? hex : hex
      return UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    })
  }
}

/// Gives way under the finger.
struct Pressable: ButtonStyle {
  var onChange: (Bool) -> Void = { _ in }

  func makeBody(configuration: Configuration) -> some View {
    configuration.label.scaleEffect(configuration.isPressed ? 0.93 : 1).animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
      .onChange(of: configuration.isPressed) {
        if $0 { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
        onChange($0)
      }
  }
}

/// Fades in by itself.
private struct Arrival: ViewModifier {
  let delay: Double
  @State private var isHere = false
  func body(content: Content) -> some View { content.opacity(isHere ? 1 : 0).onAppear { withAnimation(.easeOut(duration: 0.4).delay(delay)) { isHere = true } } }
}

extension View {
  func arrives(after delay: Double = 0) -> some View { modifier(Arrival(delay: delay)) }

  /// A pane to put words on when there is sky behind them.
  func pane(_ radius: CGFloat = 22) -> some View { background(Color.pane, in: RoundedRectangle(cornerRadius: radius, style: .continuous)) }
}
