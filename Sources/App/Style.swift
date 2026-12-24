import SwiftUI

extension Color {
  /// Starts things, and lets them go on.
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
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.scaleEffect(configuration.isPressed ? 0.93 : 1).animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
      .onChange(of: configuration.isPressed) { if $0 { UIImpactFeedbackGenerator(style: .soft).impactOccurred() } }
  }
}

/// The big round control. It sits among the clouds to start a dive, and moves down to the other controls to end it.
struct Handle: View {
  let symbol: String, colour: Color, size: CGFloat
  let action: () -> Void

  var body: some View {
    Button {
      UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
      action()
    } label: {
      Image(systemName: symbol).font(.system(size: size * 0.36, weight: .semibold)).foregroundColor(.white).frame(width: size, height: size)
        .background(Circle().fill(colour.gradient).shadow(color: .black.opacity(0.28), radius: 18, y: 10))
        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
    }
    .buttonStyle(Pressable())
  }
}

/// Fades in by itself, so that the handle next to it stays solid while it moves.
private struct Arrival: ViewModifier {
  @State private var isHere = false
  func body(content: Content) -> some View { content.opacity(isHere ? 1 : 0).onAppear { withAnimation(.easeOut(duration: 0.4)) { isHere = true } } }
}

extension View {
  func arrives() -> some View { modifier(Arrival()) }

  /// A pane to put words on when there is sky behind them.
  func pane(_ radius: CGFloat = 22) -> some View { background(Color.pane.opacity(0.94), in: RoundedRectangle(cornerRadius: radius, style: .continuous)) }
}
