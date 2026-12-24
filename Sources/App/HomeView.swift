import SwiftUI

struct HomeView: View {
  @StateObject private var session = Session()
  @State private var showAccount = false
  @State private var showSettings = false
  @State private var draft = ""

  var body: some View {
    NavigationView {
      ScrollView {
        VStack(spacing: 14) {
          status
          HStack(spacing: 10) { controls }.buttonStyle(.bordered)
          if let question = session.question?.text {
            VStack(spacing: 10) {
              Text(question).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
              HStack {
                Button("拒绝并停止", role: .destructive) { session.call?.decide(false) }.buttonStyle(.bordered)
                Spacer()
                Button("允许继续") { session.call?.decide(true) }.buttonStyle(.borderedProminent)
              }
            }
            .card(.orange.opacity(0.15))
          }
          if let failure = session.failure {
            HStack {
              Text(failure).foregroundColor(.red)
              Spacer()
              Button("关闭") { session.failure = nil }
            }
            .font(.caption).card(.red.opacity(0.1), padding: 12)
          }
          if !session.response.isEmpty { section("助手回复", spacing: 4) { Text(session.response).font(.callout) } }
          section("本机能力快捷检查", spacing: 8) {
            HStack(spacing: 8) {
              Button("抓一帧测试") { session.log("抓屏结果: \(ScreenCapture(size: CGSize(width: 360, height: 780)).frame() != nil ? "OK" : "FAIL")") }
              Button("返回桌面", action: HID.pressHome)
              Button("多任务", action: HID.openAppSwitcher)
            }
            .buttonStyle(.bordered).font(.caption)
          }
          section("运行日志", spacing: 6, onClear: session.logs.isEmpty ? nil : { session.logs.removeAll() }) {
            if session.logs.isEmpty { Text("暂无日志").font(.caption2).foregroundColor(.secondary) }
            ForEach(Array(session.logs.prefix(16).enumerated()), id: \.offset) { Text($1).font(.system(size: 11, design: .monospaced)) }
          }
        }
        .padding(14)
      }
      .background(Color(.systemGroupedBackground).ignoresSafeArea())
      .navigationTitle("Skydive")
      .toolbar {
        ToolbarItem(placement: .navigationBarLeading) {
          Button { showAccount = true } label: { Image(systemName: session.auth == nil ? "person.badge.plus" : "person.crop.circle.fill") }
            .accessibilityLabel(session.auth == nil ? "导入账号" : "账号")
        }
        ToolbarItem(placement: .navigationBarTrailing) { Button { showSettings = true } label: { Image(systemName: "gearshape") } }
      }
      .sheet(isPresented: $showAccount) { AccountSheet(session: session, draft: $draft) }
      .sheet(isPresented: $showSettings) { SettingsSheet(session: session) }
      .onAppear(perform: session.refreshQuota)
    }
    .navigationViewStyle(.stack)
  }

  private var status: some View {
    VStack(spacing: 10) {
      HStack {
        Circle().fill(session.ready ? Color.green : session.active ? .orange : .gray).frame(width: 10, height: 10)
        Text(session.status).font(.headline).lineLimit(2)
        Spacer()
        if let quota = session.quotaText {
          Text(quota).font(.caption2.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(Color.cyan.opacity(0.18))).foregroundColor(.cyan)
        }
      }
      if session.active {
        HStack(spacing: 14) {
          Label("\(session.frameCount) 帧", systemImage: "video")
          if let delay = session.rttMs { Label("\(Int(delay)) ms", systemImage: "wifi") }
          session.controlEnabled ? Label("可控", systemImage: "hand.tap") : Label("仅看屏", systemImage: "eye")
          Spacer()
        }
        .font(.caption).foregroundColor(.secondary)
      } else if session.auth == nil || !HID.isAvailable {
        Text(session.auth == nil ? "首次使用请点击左上角「导入账号」，粘贴或选择 Mac 上 ~/.codex/auth.json 文件。" : "未检测到巨魔私有权限，请确保通过 TrollStore 安装本应用。")
          .font(.caption).foregroundColor(session.auth == nil ? .orange : .red).frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .card()
  }

  @ViewBuilder private var controls: some View {
    if session.active {
      Button { session.call?.setMuted(!session.muted) } label: {
        Label(session.muted ? "开启麦克风" : "静音", systemImage: session.muted ? "mic.slash.fill" : "mic.fill").frame(maxWidth: .infinity).padding(.vertical, 10)
      }
      Button { session.speaksReplies.toggle() } label: {
        Image(systemName: session.speaksReplies ? "speaker.wave.2.fill" : "speaker.slash.fill").frame(width: 24).padding(.vertical, 10)
      }
      .accessibilityLabel(session.speaksReplies ? "关闭语音播报" : "开启语音播报")
      Button { session.call?.overlay?.ink.clear() } label: { Image(systemName: "eraser.fill").padding(.vertical, 10).padding(.horizontal, 12) }
      Button(role: .destructive) { session.stop() } label: { Label("停止", systemImage: "stop.fill").padding(.vertical, 10).padding(.horizontal, 12) }
        .buttonStyle(.borderedProminent)
    } else {
      Button(action: session.start) { Label("开始语音控制", systemImage: "mic.fill").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 12) }
        .buttonStyle(.borderedProminent).disabled(session.auth == nil)
    }
  }

  private func section<Content: View>(_ title: String, spacing: CGFloat, onClear: (() -> Void)? = nil, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: spacing) {
      HStack {
        Text(title).font(.caption.weight(.semibold)).foregroundColor(.secondary)
        Spacer()
        if let onClear { Button("清空", action: onClear).font(.caption2) }
      }
      content()
    }
    .card()
  }
}

private extension View {
  func card(_ color: Color = Color(.secondarySystemGroupedBackground), padding: CGFloat = 14) -> some View {
    self.padding(padding).background(RoundedRectangle(cornerRadius: padding).fill(color))
  }
}
