import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
  @StateObject private var session = Session()
  @State private var showAuthSheet = false
  @State private var showSettings = false
  @State private var pasteBuffer = ""
  @State private var authError: String?
  @State private var showImporter = false

  var body: some View {
    NavigationView {
      ScrollView {
        VStack(spacing: 14) {
          statusCard
          actionBar
          if let q = session.confirmText {
            confirmCard(q)
          }
          if let err = session.failure {
            errorCard(err)
          }
          if !session.response.isEmpty {
            replyCard
          }
          quickDiagCard
          logCard
        }
        .padding(14)
      }
      .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
      .navigationTitle("Skydive")
      .toolbar {
        ToolbarItem(placement: .navigationBarLeading) {
          Button { showAuthSheet = true } label: {
            Label(session.auth == nil ? "导入账号" : "账号", systemImage: session.auth == nil ? "person.badge.plus" : "person.crop.circle.fill")
          }
        }
        ToolbarItem(placement: .navigationBarTrailing) {
          Button { showSettings = true } label: {
            Image(systemName: "gearshape")
          }
        }
      }
      .sheet(isPresented: $showAuthSheet) { authSheet }
      .sheet(isPresented: $showSettings) { settingsSheet }
      .onAppear {
        SVLoadDeviceSPI()
        session.refreshQuota()
      }
    }
    .navigationViewStyle(.stack)
  }

  private var statusCard: some View {
    VStack(spacing: 10) {
      HStack {
        Circle()
          .fill(session.ready ? Color.green : (session.active ? Color.orange : Color.gray))
          .frame(width: 10, height: 10)
        Text(session.status)
          .font(.headline)
          .lineLimit(2)
        Spacer()
        if let q = session.quotaText {
          Text(q).font(.caption2.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(Color.cyan.opacity(0.18))).foregroundColor(.cyan)
        }
      }
      if session.active {
        HStack(spacing: 14) {
          Label("\(session.frameCount) 帧", systemImage: "video")
          if let rtt = session.rttMs {
            Label("\(Int(rtt)) ms", systemImage: "wifi")
          }
          Label(session.controlEnabled ? "可控" : "仅看屏", systemImage: session.controlEnabled ? "hand.tap" : "eye")
          Spacer()
        }.font(.caption).foregroundColor(.secondary)
      } else if session.auth == nil {
        Text("首次使用请点击左上角「导入账号」，粘贴或选择 Mac 上 ~/.codex/auth.json 文件。")
          .font(.caption).foregroundColor(.orange).frame(maxWidth: .infinity, alignment: .leading)
      } else if !SVDeviceSPIAvailable() {
        Text("未检测到巨魔私有权限，请确保通过 TrollStore 安装本应用。")
          .font(.caption).foregroundColor(.red).frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .card()
  }

  private var actionBar: some View {
    HStack(spacing: 10) {
      if !session.active {
        Button {
          session.start()
        } label: {
          Label("开始语音控制", systemImage: "mic.fill")
            .font(.headline)
            .frame(maxWidth: .infinity).padding(.vertical, 12)
        }
        .buttonStyle(.borderedProminent)
        .disabled(session.auth == nil)
      } else {
        Button {
          session.toggleMic()
        } label: {
          Label(session.muted ? "开启麦克风" : "静音", systemImage: session.muted ? "mic.slash.fill" : "mic.fill")
            .frame(maxWidth: .infinity).padding(.vertical, 10)
        }
        .buttonStyle(.bordered)
        Button {
          session.speaksReplies.toggle()
        } label: {
          Image(systemName: session.speaksReplies ? "speaker.wave.2.fill" : "speaker.slash.fill").frame(width: 24).padding(.vertical, 10)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(session.speaksReplies ? "关闭语音播报" : "开启语音播报")
        Button {
          session.clearAnnotations()
        } label: {
          Image(systemName: "eraser.fill").padding(.vertical, 10).padding(.horizontal, 12)
        }
        .buttonStyle(.bordered)
        Button(role: .destructive) {
          session.stop()
        } label: {
          Label("停止", systemImage: "stop.fill").padding(.vertical, 10).padding(.horizontal, 12)
        }
        .buttonStyle(.borderedProminent)
      }
    }
  }

  private func confirmCard(_ text: String) -> some View {
    VStack(spacing: 10) {
      Text(text).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
      HStack {
        Button("拒绝并停止", role: .destructive) { session.decide(false) }.buttonStyle(.bordered)
        Spacer()
        Button("允许继续") { session.decide(true) }.buttonStyle(.borderedProminent)
      }
    }
    .padding(14)
    .background(RoundedRectangle(cornerRadius: 14).fill(Color.orange.opacity(0.15)))
  }

  private func errorCard(_ err: String) -> some View {
    HStack {
      Text(err).font(.caption).foregroundColor(.red)
      Spacer()
      Button("关闭") { session.failure = nil }.font(.caption)
    }
    .padding(12)
    .background(RoundedRectangle(cornerRadius: 12).fill(Color.red.opacity(0.1)))
  }

  private var replyCard: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("助手回复").font(.caption.weight(.semibold)).foregroundColor(.secondary)
      Text(session.response).font(.callout)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .card()
  }

  private var quickDiagCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("本机能力快捷检查").font(.caption.weight(.semibold)).foregroundColor(.secondary)
      HStack(spacing: 8) {
        Button("抓一帧测试") {
          DispatchQueue.global(qos: .userInitiated).async {
            let frame = SVCaptureScreenPixelBuffer(360, 780, false)
            DispatchQueue.main.async { session.log("抓屏结果: \(frame != nil ? "OK" : "FAIL")") }
          }
        }.buttonStyle(.bordered).font(.caption)
        Button("返回桌面") {
          SVPressHome()
        }.buttonStyle(.bordered).font(.caption)
        Button("多任务") {
          SVOpenAppSwitcher()
        }.buttonStyle(.bordered).font(.caption)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .card()
  }

  private var logCard: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text("运行日志").font(.caption.weight(.semibold)).foregroundColor(.secondary)
        Spacer()
        if !session.logs.isEmpty { Button("清空") { session.logs.removeAll() }.font(.caption2) }
      }
      if session.logs.isEmpty {
        Text("暂无日志").font(.caption2).foregroundColor(.secondary)
      } else {
        ForEach(Array(session.logs.prefix(16).enumerated()), id: \.offset) { _, line in
          Text(line).font(.system(size: 11, design: .monospaced)).foregroundColor(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
    .card()
  }

  private var authSheet: some View {
    NavigationView {
      Form {
        Section(header: Text("当前状态")) {
          if let a = session.auth {
            Text("已登录：\(a.maskedToken)").font(.callout.monospaced())
            if let aid = a.accountID { Text("Account: \(aid)").font(.caption).foregroundColor(.secondary) }
            Button("清除登录态", role: .destructive) { session.clearAuth() }
          } else {
            Text("未导入登录态").foregroundColor(.orange)
          }
        }
        Section(header: Text("粘贴 auth.json 或 access_token")) {
          TextEditor(text: $pasteBuffer).frame(height: 150).font(.system(size: 12, design: .monospaced))
          HStack {
            Button("从剪贴板填入") { pasteBuffer = UIPasteboard.general.string ?? "" }
            Spacer()
            Button("保存") {
              do {
                try session.importAuth(pasteBuffer)
                authError = nil
                pasteBuffer = ""
                showAuthSheet = false
              } catch {
                authError = error.localizedDescription
              }
            }.buttonStyle(.borderedProminent)
          }
          if let authError { Text(authError).font(.caption).foregroundColor(.red) }
        }
        Section {
          Button("从「文件」导入 auth.json") { showImporter = true }
        } footer: {
          Text("可在 Mac 终端查看 ~/.codex/auth.json 并拷贝/隔空投送到手机。凭据仅存储在当前设备 Keychain / 本机目录。")
        }
      }
      .navigationTitle("账号登录态")
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showAuthSheet = false } } }
      .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json, .plainText, .data]) { res in
        if case .success(let url) = res {
          let scoped = url.startAccessingSecurityScopedResource()
          defer { if scoped { url.stopAccessingSecurityScopedResource() } }
          if let data = try? Data(contentsOf: url), let str = String(data: data, encoding: .utf8) {
            do {
              try session.importAuth(str)
              authError = nil
              showAuthSheet = false
            } catch {
              authError = error.localizedDescription
            }
          }
        }
      }
    }
  }

  private var settingsSheet: some View {
    NavigationView {
      Form {
        Section {
          Toggle("语音播报回复", isOn: $session.speaksReplies)
          if session.speaksReplies {
            Toggle("使用 Siri 的声音", isOn: $session.usesSiriVoice)
            Button("试听") { session.previewVoice() }
          }
        } footer: {
          Text("朗读助手的回答、任务结果和确认请求。外放播报时麦克风会暂停，触摸屏幕可打断；戴耳机时可以直接插话。声音与系统「设置 → Siri 与搜索 → Siri 声音」一致，不可用时自动改用系统嗓音。语音只在本机合成，不留在系统缓存里。")
        }
        Section(header: Text("控制与画面")) {
          Toggle("允许操作手机（点击/滑动/输入）", isOn: $session.controlEnabled)
          Toggle("显示全局悬浮状态与标注层", isOn: $session.showOverlay)
          Picker("采集帧率", selection: $session.videoFPS) {
            Text("3 FPS（省电）").tag(3)
            Text("4 FPS（默认）").tag(4)
            Text("6 FPS").tag(6)
            Text("10 FPS（流畅）").tag(10)
          }
          Picker("推理强度", selection: $session.reasoningEffort) {
            Text("极速").tag("none")
            Text("轻度").tag("low")
            Text("均衡").tag("medium")
            Text("深入").tag("high")
            Text("极深").tag("xhigh")
          }
        }
        Section(header: Text("自定义指令")) {
          TextEditor(text: $session.instructions).frame(height: 110)
        }
        Section(header: Text("历史")) {
          Toggle("保存本机任务历史（SQLite）", isOn: $session.persistHistory)
          NavigationLink("最近任务") {
            List(HistoryStore()?.recentTasks() ?? [], id: \.id) { task in
              VStack(alignment: .leading) {
                Text(task.title)
                Text(task.time, style: .date).font(.caption).foregroundColor(.secondary)
              }
            }
            .navigationTitle("最近任务")
          }
          Button("清空历史记录", role: .destructive) { HistoryStore()?.clear() }
        }
      }
      .navigationTitle("设置")
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showSettings = false } } }
    }
  }
}

private extension View {
  func card() -> some View {
    padding(14).background(RoundedRectangle(cornerRadius: 14).fill(Color(UIColor.secondarySystemGroupedBackground)))
  }
}
