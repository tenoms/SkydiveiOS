import SwiftUI

/// The dive in progress: what is being said and done, with the controls within reach of the thumb.
struct LiveView: View {
  @ObservedObject var session: Session
  let places: Namespace.ID
  private var quiet: Bool { session.dive?.entries.isEmpty != false }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header.arrives()
      if quiet { hints.arrives() } else if let dive = session.dive { conversation(dive) }
      if let question = session.question { ask(question.text) }
      VoiceView(ear: session.ear, status: session.status, height: quiet ? 84 : 40).opacity(session.ready ? 1 : 0).padding(.horizontal, 24).padding(.top, 12)
      controls
    }
    .foregroundColor(.words)
    .background(Color.page.opacity(quiet ? 0.25 : 0.8).ignoresSafeArea())
    .animation(.spring(response: 0.5, dampingFraction: 0.85), value: session.dive?.entries.count)
    .animation(.spring(response: 0.5, dampingFraction: 0.85), value: session.question?.id)
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(session.status).font(.system(size: quiet ? 36 : 24, weight: .bold)).lineLimit(2).id(session.status).transition(.asymmetric(insertion: .opacity, removal: .identity))
      HStack(spacing: 14) {
        if let dive = session.dive { Text(dive.start, style: .timer) }
        if let delay = session.rttMs { Text("延迟 \(Int(delay)) 毫秒") }
        if !session.controlEnabled { Text("只看不动手") }
      }
      .font(.footnote).monospacedDigit().foregroundColor(.words.opacity(0.7))
    }
    .animation(.easeOut(duration: 0.25), value: session.status)
    .padding(.horizontal, 24).padding(.top, quiet ? 64 : 20).padding(.bottom, 14)
  }

  private var hints: some View {
    VStack(alignment: .leading, spacing: 10) {
      if session.ready {
        Text("可以这样说").font(.subheadline).foregroundColor(.words.opacity(0.7))
        ForEach(["打开设置，看看电池还剩多少", "把明早的闹钟调到七点", "这个页面在讲什么？"], id: \.self) { Text($0).font(.title3.weight(.medium)) }
      }
      Spacer()
    }
    .padding(.horizontal, 24).padding(.top, 24)
  }

  private func conversation(_ dive: Dive) -> some View {
    ScrollViewReader { reader in
      ScrollView(showsIndicators: false) {
        Transcript(dive: dive, isLive: true).padding(.vertical, 32)
        Color.clear.frame(height: 1).id("now")
      }
      .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.05), .init(color: .black, location: 0.95), .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom))
      .onChange(of: dive.entries.count) { _ in withAnimation { reader.scrollTo("now") } }
      .onChange(of: session.question?.id) { _ in after(0.2) { withAnimation { reader.scrollTo("now") } } }  // the pane has taken some of the room
      .onAppear { reader.scrollTo("now") }
    }
  }

  private func ask(_ question: String) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(question).font(.headline)
      HStack(spacing: 10) {
        answer("拒绝并结束", .words.opacity(0.1), .words) { session.carryOut(.refuse) }
        answer("允许", .azure, .white) { session.carryOut(.allow) }
      }
    }
    .padding(18).pane().padding(.horizontal, 16).transition(.move(edge: .bottom).combined(with: .opacity))
  }

  private func answer(_ title: String, _ colour: Color, _ words: Color, action: @escaping () -> Void) -> some View {
    Button(action: action) { Text(title).font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48).foregroundColor(words).background(colour, in: Capsule()) }.buttonStyle(Pressable())
  }

  private var controls: some View {
    HStack {
      Group {
        control(session.muted ? "打开麦克风" : "静音", session.muted ? "mic.slash.fill" : "mic.fill", isOff: session.muted) { session.carryOut(session.muted ? .unmute : .mute) }
          .disabled(!session.ready)
        Spacer()
        control(session.speaksReplies ? "关闭朗读" : "打开朗读", session.speaksReplies ? "speaker.wave.2.fill" : "speaker.slash.fill", isOff: !session.speaksReplies) { session.speaksReplies.toggle() }
        Spacer()
        control("擦掉标注", "eraser.fill") { session.carryOut(.wipe) }
      }
      .arrives()
      Spacer()
      Handle(symbol: "stop.fill", colour: .ripcord, size: 72) { session.carryOut(.stop) }.matchedGeometryEffect(id: "handle", in: places).accessibilityLabel("结束")
    }
    .padding(.horizontal, 24).padding(.vertical, 14)
  }

  /// Turned off, a control lights up, as in a phone call.
  private func control(_ name: String, _ symbol: String, isOff: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol).font(.title3.weight(.medium)).foregroundColor(isOff ? .pane : .words).frame(width: 58, height: 58)
        .background(isOff ? Color.words : .pane.opacity(0.85), in: Circle()).overlay(Circle().strokeBorder(Color.words.opacity(0.16)))
    }
    .buttonStyle(Pressable()).accessibilityLabel(name)
  }
}
