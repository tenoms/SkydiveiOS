import SwiftUI

struct AccountSheet: View {
  @ObservedObject var session: Session
  @Binding var draft: String
  @State private var problem: String?
  @State private var showFiles = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    Sheet(title: "账号登录态") {
      Section("当前状态") {
        if let account = session.auth {
          Text("已登录：\(account.masked)").font(.callout.monospaced())
          if let id = account.id { Text("Account: \(id)").font(.caption).foregroundColor(.secondary) }
          Button("清除登录态", role: .destructive, action: session.clearAuth)
        } else {
          Text("未导入登录态").foregroundColor(.orange)
        }
      }
      Section("粘贴 auth.json 或 access_token") {
        TextEditor(text: $draft).frame(height: 150).font(.system(size: 12, design: .monospaced))
        HStack {
          Button("从剪贴板填入") { draft = UIPasteboard.general.string ?? "" }
          Spacer()
          Button("保存") { signIn(draft) }.buttonStyle(.borderedProminent)
        }
        if let problem { Text(problem).font(.caption).foregroundColor(.red) }
      }
      Section {
        Button("从「文件」导入 auth.json") { showFiles = true }
      } footer: {
        Text("可在 Mac 终端查看 ~/.codex/auth.json 并拷贝/隔空投送到手机。凭据仅存储在当前设备 Keychain / 本机目录。")
      }
    }
    .fileImporter(isPresented: $showFiles, allowedContentTypes: [.json, .plainText, .data]) { result in
      guard let url = try? result.get() else { return }
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      if let text = try? String(contentsOf: url, encoding: .utf8) { signIn(text) }
    }
  }

  private func signIn(_ text: String) {
    do {
      try session.importAuth(text)
      draft = ""
      dismiss()
    } catch { problem = error.localizedDescription }
  }
}

struct SettingsSheet: View {
  @ObservedObject var session: Session

  var body: some View {
    Sheet(title: "设置") {
      Section {
        Toggle("语音播报回复", isOn: $session.speaksReplies)
        if session.speaksReplies {
          Toggle("使用 Siri 的声音", isOn: $session.usesSiriVoice)
          Button("试听", action: session.previewVoice)
        }
      } footer: {
        Text("朗读助手的回答、任务结果和确认请求。外放播报时麦克风会暂停，触摸屏幕可打断；戴耳机时可以直接插话。声音与系统「设置 → Siri 与搜索 → Siri 声音」一致，不可用时自动改用系统嗓音。语音只在本机合成，不留在系统缓存里。")
      }
      Section("控制与画面") {
        Toggle("允许操作手机（点击/滑动/输入）", isOn: $session.controlEnabled)
        Toggle("显示全局悬浮状态与标注层", isOn: $session.showOverlay)
        picker("采集帧率", $session.videoFPS, [(3, "3 FPS（省电）"), (4, "4 FPS（默认）"), (6, "6 FPS"), (10, "10 FPS（流畅）")])
        picker("推理强度", $session.reasoningEffort, [("none", "极速"), ("low", "轻度"), ("medium", "均衡"), ("high", "深入"), ("xhigh", "极深")])
      }
      Section("自定义指令") { TextEditor(text: $session.instructions).frame(height: 110) }
      Section("历史") {
        Toggle("保存本机任务历史（SQLite）", isOn: $session.persistHistory)
        NavigationLink("最近任务") {
          List(History()?.recent() ?? []) { task in
            VStack(alignment: .leading) {
              Text(task.title)
              Text(task.time, style: .date).font(.caption).foregroundColor(.secondary)
            }
          }
          .navigationTitle("最近任务")
        }
        Button("清空历史记录", role: .destructive) { History()?.clear() }
      }
    }
  }

  private func picker<Value: Hashable>(_ title: String, _ selection: Binding<Value>, _ options: [(Value, String)]) -> some View {
    Picker(title, selection: selection) { ForEach(options, id: \.0) { Text($1).tag($0) } }
  }
}

/// A form with a title and a button to close it.
private struct Sheet<Content: View>: View {
  let title: String
  @ViewBuilder let form: () -> Content
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationView {
      Form(content: form).navigationTitle(title).toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
    }
  }
}
