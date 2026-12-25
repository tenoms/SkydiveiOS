import SwiftUI
import WidgetKit

/// The ball of glass on the Home Screen, and what is left of the account it would use. A tap starts a call, and another one ends it.
@main struct StartWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "start", provider: Clock()) { WidgetView(now: $0).widgetURL(.start) }
      .configurationDisplayName("开始说话").description("点一下开始，再点一下结束。")
      .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
      .contentMarginsDisabled()
  }
}

private struct Moment: TimelineEntry {
  let date = Date(), account = Accounts.load().current, isOnAir = OnAir.isOn
  var quota: Quota?

  static func now() async -> Moment {
    var now = Moment()
    guard let account = now.account, !account.isExpired else { return now }
    let known = UserDefaults.standard  // for when there is no connection
    now.quota = await Service.quota(account)
    if let quota = now.quota { known.set(try? JSONEncoder().encode(quota), forKey: account.id) } else { now.quota = known.data(forKey: account.id).flatMap { try? JSONDecoder().decode(Quota.self, from: $0) } }
    return now
  }
}

/// Looks at the account every half an hour. The app asks for more when something has changed.
private struct Clock: TimelineProvider {
  func placeholder(in context: Context) -> Moment { Moment() }
  func getSnapshot(in context: Context, completion: @escaping (Moment) -> Void) { Task { completion(await .now()) } }
  func getTimeline(in context: Context, completion: @escaping (Timeline<Moment>) -> Void) {
    Task { completion(Timeline(entries: [await .now()], policy: .after(Date(timeIntervalSinceNow: 1800)))) }
  }
}

private struct WidgetView: View {
  let now: Moment
  @Environment(\.widgetFamily) private var family
  @Environment(\.colorScheme) private var scheme

  @ViewBuilder var body: some View {
    let window = now.quota?.tightest
    switch family {
    case .accessoryInline: now.isOnAir ? Label("结束通话", systemImage: "stop.fill") : Label(["Skydive", window?.text].compactMap { $0 }.joined(separator: " "), systemImage: "mic.fill")
    case .accessoryCircular: Gauge(value: window?.left ?? 0) { now.isOnAir ? Text(Image(systemName: "stop.fill")) : Text(window?.percent ?? "–") }.gaugeStyle(.accessoryCircularCapacity)
    case .accessoryRectangular: if now.isOnAir { Label("结束通话", systemImage: "stop.fill").font(.headline) } else { label }
    default: home
    }
  }

  @ViewBuilder private var label: some View {
    if let account = now.account, family == .systemMedium, let quota = now.quota {
      HStack(spacing: 10) {
        AccountBadge(account: account, quota: quota)
        Text(account.plan).font(.footnote.weight(.semibold))
      }
    } else if let account = now.account {
      AccountLabel(account: account, quota: now.quota)
    } else {
      Text("先导入账号").font(.footnote.weight(.semibold))
    }
  }

  /// The ball is in the leading square. Next to it, a wider widget has room for every window of the plan.
  private var home: some View {
    HStack(spacing: 0) {
      label.lineLimit(1).minimumScaleFactor(0.6).foregroundColor(.white).padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      if family == .systemMedium, let quota = now.quota {
        VStack(spacing: 14) { ForEach(quota.windows, content: gauge) }
          .foregroundColor(.words).padding(14).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.pane.opacity(0.75), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).padding(8)
      }
    }
    .background { if now.isOnAir { GeometryReader { stop(in: $0.size.height) } } }
    .background(alignment: .leading) { sky.unredacted() }
  }

  /// During a call the glass has the colour that ends things. It has to lie where the picture has it.
  private func stop(in side: CGFloat) -> some View {
    ZStack {
      Circle().fill(Color.ripcord).blendMode(.color)
      Circle().fill(RadialGradient(colors: [.ripcord, .ripcord.opacity(0.1)], center: .center, startRadius: side * 0.05, endRadius: side / 4))
      Image(systemName: "stop.fill").font(.system(size: side * 0.15)).foregroundColor(.white)
    }
    .frame(width: side / 2, height: side / 2).position(x: side / 2, y: side * 0.6)
  }

  private func gauge(_ window: Quota.Window) -> some View {
    ProgressView(value: window.left) {
      HStack {
        Text(window.name)
        Spacer()
        Text(window.percent)
      }
      .font(.footnote.weight(.semibold))
    } currentValueLabel: {
      Text(window.reset ?? "")
    }
    .tint(window.isLow ? .ripcord : .words).monospacedDigit()
  }

  private var sky: some View {
    let light = Daylight(isDark: scheme == .dark, at: now.date)
    return ZStack {
      picture(light.from)
      picture(light.to).opacity(light.share)
    }
  }

  private func picture(_ light: Daylight.Light) -> some View { Image(uiImage: UIImage(named: "\(light).jpg")!).resizable().scaledToFill() }
}
