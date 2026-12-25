import SwiftUI

/// Holds the interface, and keeps the clock readable: white over the bare sky, elsewhere as the phone has it.
final class HomeController: UIHostingController<HomeView> {
  private var isOnSky = true { didSet { setNeedsStatusBarAppearanceUpdate() } }
  override var childForStatusBarStyle: UIViewController? { nil }
  override var preferredStatusBarStyle: UIStatusBarStyle { isOnSky ? .lightContent : .default }

  init() {
    super.init(rootView: HomeView { _ in })
    rootView = HomeView { [weak self] in self?.isOnSky = $0 }
  }
  required init?(coder: NSCoder) { nil }
}

struct HomeView: View {
  let onSky: (Bool) -> Void
  @StateObject private var session = Session.shared
  @State private var path = [Dive]()
  @State private var settings: SettingsView.Page?
  @State private var isReading = false  // the list has been pulled up to the clock
  @State private var isTouched = false  // the ball of glass
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    NavigationStack(path: $path) {
      ZStack {
        LinearGradient(colors: [colour(0), colour(1)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()  // until the sky is there
        Sky(pace: !session.active ? .floating : session.ready ? .gliding : .falling, isCovered: isReading || !path.isEmpty || settings != nil, isTouched: isTouched) { [weak session] in session?.ear.loudness ?? 0 }
          .ignoresSafeArea().allowsHitTesting(false)  // a UIKit view that reaches past the safe area takes synthetic touches along the top, the gear's among them
        if session.active {
          LiveView(session: session).transition(.asymmetric(insertion: .identity, removal: .opacity))
        } else {
          ground.transition(.asymmetric(insertion: .identity, removal: .opacity))
        }
      }
      .animation(.spring(response: 0.7, dampingFraction: 0.82), value: session.active)
      .toolbar(.hidden, for: .navigationBar)
      .navigationDestination(for: Dive.self) { dive in DiveView(dive: dive) { session.delete(dive) } }
    }
    .tint(.words)
    .sheet(item: $settings) { SettingsView(session: session, start: $0) }
    .onAppear { if !session.isAway { arrive() } }  // or a shortcut has opened the app, and nobody sees it
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in arrive() }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in session.isAway = true }
    .onChange(of: path.isEmpty && !session.active && !isReading, perform: onSky)
  }

  private func arrive() {
    session.isAway = false
    session.join()
    session.refreshQuotas()
  }

  private func colour(_ i: Int) -> Color { Daylight(isDark: scheme == .dark).colour(i) }

  /// Before the jump: the ball above the clouds, and past dives below it.
  private var ground: some View {
    GeometryReader { screen in
      ScrollView(showsIndicators: false) {
        VStack(spacing: 0) {
          GeometryReader { place in
            let shift = -Double(place.frame(in: .named("ground")).minY), pulled = max(0, shift), edge = screen.safeAreaInsets
            let ball = Sky.ball(in: CGSize(width: screen.size.width, height: edge.top + screen.size.height + edge.bottom))
            takeoff.opacity(1 - pulled / 320).offset(y: pulled * 0.45).onChange(of: pulled + 12 > place.size.height) { isReading = $0 }
            jump.frame(width: ball.width, height: ball.height).position(x: ball.midX, y: ball.midY - edge.top + shift)  // the sky does not scroll
          }
          .frame(height: max(420, screen.size.height - 164))
          DiveList(session: session).frame(minHeight: screen.size.height, alignment: .top)
            .pane(34).arrives()
            .padding(.bottom, -screen.safeAreaInsets.bottom - 34)
        }
      }
      .coordinateSpace(name: "ground")
      .overlay(alignment: .top) {
        LinearGradient(colors: [.pane, .pane.opacity(0)], startPoint: .center, endPoint: .bottom)
          .frame(height: screen.safeAreaInsets.top).ignoresSafeArea().allowsHitTesting(false).opacity(isReading ? 1 : 0)
      }
    }
  }

  /// Where to go for a sign-in that works, if there is none.
  private var missing: SettingsView.Page? {
    guard let account = session.account else { return .accounts }
    return account.isExpired ? .account(account) : nil
  }

  private var takeoff: some View {
    VStack(alignment: .leading, spacing: 0) {
      Group {
        HStack {
          AccountMenu(session: session) { settings = .accounts }
          Spacer()
          Button { settings = .overview } label: { Image(systemName: "gearshape.fill").font(.title3).frame(width: 44, height: 44) }
            .foregroundColor(.white.opacity(0.9)).accessibilityLabel("设置")
        }
        Text(session.account == nil ? "先导入账号，\n就能开始" : "\(Date().greeting)，\n想让手机做什么？")
          .font(.system(size: 36, weight: .bold)).lineSpacing(4).padding(.top, 20)
        if let warning = session.failure ?? session.account.flatMap({ session.problems[$0.id] }) ?? (HID.isAvailable ? nil : "没有检测到 TrollStore 权限，助手能说话，但不能操作手机。") {
          Label(warning, systemImage: "exclamationmark.circle.fill").font(.subheadline).foregroundColor(.words).padding(14).pane(18).padding(.top, 18)
            .onTapGesture {
              session.failure = nil
              session.refreshQuotas()
            }
        }
      }
      .arrives()
    }
    .foregroundColor(.white).padding(.horizontal, 24)
  }

  /// The ball of glass. The sky draws what is seen through it, this adds the edge, which has to be sharp.
  private var jump: some View {
    Button {
      UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
      if let missing { settings = missing } else { session.start() }
    } label: {
      Circle().strokeBorder(LinearGradient(colors: [.white, .white.opacity(0.35), .white.opacity(0.9)], startPoint: .topTrailing, endPoint: .bottomLeading), lineWidth: 1.5)
        .contentShape(Circle()).arrives(after: 1.4)  // once the ball has its size, at the end of a dive
    }
    .buttonStyle(Pressable { isTouched = $0 }).accessibilityLabel(session.account == nil ? "导入账号" : missing != nil ? "更新登录" : "开始说话")
  }
}

/// Past dives by day, each with what was asked, how it went and what the screen looked like.
private struct DiveList: View {
  @ObservedObject var session: Session

  var body: some View {
    LazyVStack(alignment: .leading, spacing: 0) {
      Text("记录").font(.title2.bold()).foregroundColor(.words).padding(.vertical, 22)
      if session.dives.isEmpty {
        Text(session.keepsDives ? "每次从开始到结束，做过的事都会记在这里。" : "记录已关闭，做过的事不会留下来。").foregroundColor(.words.opacity(0.7))
        if !session.keepsDives { Button("打开记录") { session.keepsDives = true }.font(.body.weight(.semibold)).padding(.top, 12) }
      }
      ForEach(session.dives.split(keeping: { Calendar.current.isDate($0.start, inSameDayAs: $1.start) }), id: \.first!.id) { day in
        Text(day[0].start.dayName).font(.subheadline.weight(.medium)).foregroundColor(.words.opacity(0.6)).padding(.bottom, 4)
        ForEach(day) { dive in
          NavigationLink(value: dive) { row(dive) }.buttonStyle(Pressable())
            .contextMenu { Button("删除", role: .destructive) { withAnimation { session.delete(dive) } } }
        }
        Spacer().frame(height: 24)
      }
    }
    .padding(.horizontal, 24)
  }

  private func row(_ dive: Dive) -> some View {
    HStack(spacing: 14) {
      VStack(alignment: .leading, spacing: 5) {
        Text(dive.title).font(.body.weight(.semibold)).lineLimit(2)
        if let outcome = dive.outcome, outcome != dive.title { Text(outcome).font(.subheadline).foregroundColor(.words.opacity(0.72)).lineLimit(2) }
        DiveFacts(dive: dive)
      }
      .multilineTextAlignment(.leading)
      Spacer(minLength: 0)
      if !dive.pictured.isEmpty { prints(dive) }
    }
    .foregroundColor(.words).padding(.vertical, 8).contentShape(Rectangle())
  }

  /// The last few screens, fanned out like photographs on a table.
  private func prints(_ dive: Dive) -> some View {
    ZStack {
      ForEach(Array(dive.pictured.suffix(3).enumerated()), id: \.element.id) { i, step in
        let place = Double(i) - Double(min(3, dive.pictured.count) - 1) / 2
        Shot(url: dive.picture(of: step), width: 38).rotationEffect(.degrees(place * 7)).offset(x: place * 17)
      }
    }
    .frame(width: 80, height: 88)
  }
}

/// When it began, how long it took and how much was done.
struct DiveFacts: View {
  let dive: Dive

  var body: some View {
    HStack(spacing: 12) {
      Text(dive.start, style: .time)
      Text(Duration.seconds(dive.end.timeIntervalSince(dive.start).rounded()).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow)))
      if !dive.steps.isEmpty { Text("\(dive.steps.count) 步") }
    }
    .font(.footnote).monospacedDigit().foregroundColor(.words.opacity(0.6))
  }
}

private extension Date {
  var greeting: String {
    switch Calendar.current.component(.hour, from: self) {
    case 5..<9: "早上好"
    case 9..<18: "你好"
    default: "晚上好"
    }
  }

  /// "今天", "昨天", or the date.
  var dayName: String {
    let format = DateFormatter()
    (format.dateStyle, format.doesRelativeDateFormatting) = (.long, true)
    return format.string(from: self)
  }
}
