import SwiftUI

/// The user's voice, and what has become of it.
struct VoiceView: View {
  @ObservedObject var ear: Ear
  let status: String  // what the title already says
  let height: CGFloat

  var body: some View {
    let state = ear.state, note = state.advice ?? (state.text == status ? nil : state.text)
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        if state.needsAttention { Image(systemName: "exclamationmark.circle.fill").foregroundColor(.ripcord) }
        Text(note ?? " ").foregroundColor(.words.opacity(state.needsAttention ? 1 : 0.7))
      }
      .font(.footnote.weight(.medium)).id(note).transition(.opacity)
      Trace(ear: ear, state: state).frame(height: height)
    }
    .animation(.easeOut(duration: 0.25), value: note)
    .accessibilityElement().accessibilityLabel(state.text).accessibilityHint(state.advice ?? "")
  }
}

private struct Trace: UIViewRepresentable {
  let ear: Ear, state: Ear.State
  func makeUIView(context: Context) -> TraceView { TraceView(ear) }
  func updateUIView(_ view: TraceView, context: Context) { view.show(state) }
}

/// The last seconds of the voice, rising from the microphone button and drifting off to the right. Bars are words the phone has picked
/// up, dots that flow are a microphone at work, and dots that stand still one that is off. A wave runs along them while an answer is
/// awaited. A SwiftUI canvas would do too, but takes over three times the processor time to move as smoothly.
private final class TraceView: UIView {
  private let ear: Ear, pitch = 6.0, slices = 3
  private var bars = [UIView](), link: CADisplayLink?

  init(_ ear: Ear) {
    self.ear = ear
    super.init(frame: .zero)
    isUserInteractionEnabled = false
  }
  required init?(coder: NSCoder) { nil }

  func show(_ state: Ear.State) {
    bars.forEach { $0.backgroundColor = UIColor(state.needsAttention ? .ripcord : .words) }
    link?.isPaused = state == .closed || state == .deaf
    step()
  }

  override func didMoveToWindow() {
    link?.invalidate()
    link = window.map { _ in CADisplayLink(target: self, selector: #selector(step)) }
    link?.add(to: .main, forMode: .common)
  }

  override func layoutSubviews() {
    guard Double(bars.count) * pitch < bounds.width else { return }  // every bar that grows asks for a new layout
    while Double(bars.count) * pitch < bounds.width {
      let bar = UIView()
      bar.layer.cornerRadius = 1.5
      addSubview(bar)
      bars.append(bar)
    }
    show(ear.state)
  }

  @objc private func step() {
    let time = Date(), width = bounds.width, now = ear.position(at: time - 0.15) / Double(slices), newest = Int(now.rounded(.down))
    let wave = ear.state == .waiting ? (time.timeIntervalSinceReferenceDate / 1.6).truncatingRemainder(dividingBy: 1) * (width + 120) - 60 : nil
    for (i, bar) in bars.enumerated() {
      let x = (now - Double(newest) + Double(i)) * pitch, first = (newest - i) * slices
      let voice = Double(ear.level(first..<first + slices)) * min(1, x / 18), swell = wave.map { exp(-pow((x - $0) / 30, 2)) } ?? 0
      let tall = 3 + max(voice * (bounds.height - 3), swell * 9)
      bar.frame = CGRect(x: x, y: (bounds.height - tall) / 2, width: 3, height: tall)
      bar.alpha = (0.3 + 0.7 * min(1, max(voice * 5, swell))) * max(0, min(1, (1 - x / width) * 2.2))
    }
  }
}
