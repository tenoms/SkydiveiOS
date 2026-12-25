import SwiftUI

struct SettingsView: View {
  enum Page: Hashable, Identifiable {
    case overview, accounts, account(Account), diagnostics
    var id: Self { self }
  }

  @ObservedObject var session: Session
  let start: Page
  @State private var path = [Page]()
  @State private var asksToClear = false
  @Environment(\.dismiss) private var dismiss
  private var showsSpeed: Bool { session.controlEnabled && session.showOverlay }

  var body: some View {
    NavigationStack(path: $path) {
      PageForm(title: "设置") {
        NavigationLink(value: Page.accounts) { LabeledContent("账号", value: session.account?.name ?? "未导入") }
        Section {
          Toggle("朗读回答", isOn: $session.speaksReplies)
          if session.speaksReplies {
            Toggle("使用 Siri 的声音", isOn: $session.usesSiriVoice)
            Button("试听", action: session.previewVoice)
          }
        } footer: {
          Text("声音在本机合成。外放时麦克风会暂停，触摸屏幕可以打断；戴耳机时可以直接插话。没有 Siri 嗓音时改用系统嗓音。")
        }
        Section {
          Toggle("允许操作手机", isOn: $session.controlEnabled)
          Toggle("显示状态、手指和标注", isOn: $session.showOverlay)
          if showsSpeed { picker("操作速度", $session.actionSpeed, PhoneActions.Speed.allCases.map { ($0, $0.name) }) }
          picker("画面帧率", $session.videoFPS, [(3, "3，省电"), (4, "4，默认"), (6, "6"), (10, "10，流畅")])
          picker("思考深度", $session.reasoningEffort, [("none", "最快"), ("low", "较浅"), ("medium", "均衡"), ("high", "较深"), ("xhigh", "最深")])
        } footer: {
          Text((showsSpeed ? "操作速度是助手的手指移到目标有多快：“从容”让你看清它要点哪里，来得及接手；“快速”直接点下去。滑动本身的快慢不变。" : "") + "下次开始时生效。")
        }
        Section {
          VStack(spacing: 10) {
            LabeledContent("没事时自动挂断", value: "\(Int(session.patience)) 秒后").monospacedDigit()
            Slider(value: $session.patience, in: Session.patiences, step: 1) { Text("没事时自动挂断") } minimumValueLabel: { bound(Session.patiences.lowerBound) } maximumValueLabel: { bound(Session.patiences.upperBound) }
              .tint(.azure)
          }
        } footer: {
          Text("额度和 Codex 共用，按接通的时间扣，待命时不扣。事情做完后这么久没有下文就挂断，你一说话又会接通，约需 2 秒。短一些更省，长一些接着说时不用等。下次开始时生效。")
        }
        Section {
          Toggle("划掉后继续通话", isOn: $session.outlivesApp)
        } footer: {
          Text("通话在独立的进程里运行，在多任务里划掉 Skydive 也不会断。要结束，就重新打开 Skydive 点停止，或者让助手挂断。下次开始时生效。")
        }
        Section {
          Toggle("振动提示", isOn: $session.vibrates)
        } footer: {
          Text("在其他 App 里也能感觉到：一下是可以说话了，或者事情做完了；连续几下是需要你确认，或者出了问题。")
        }
        Section("给助手的长期说明") { TextField("例如：打车默认用高德", text: $session.instructions, axis: .vertical).lineLimit(3...8) }
        Section {
          Toggle("记录每次过程", isOn: $session.keepsDives)
          if session.keepsDives { Toggle("保存每一步的画面", isOn: $session.keepsPictures) }
          if !session.dives.isEmpty { Button("清空记录", role: .destructive) { asksToClear = true }.foregroundColor(.ripcord) }
        } footer: {
          Text("只存在这台手机上。画面里可能有聊天、账单等私人内容，不想留下就关掉。")
        }
        NavigationLink("诊断", value: Page.diagnostics)
      }
      .navigationDestination(for: Page.self) { page in
        switch page {
        case .overview: EmptyView()
        case .accounts: AccountsView(session: session) { path.append(.account($0)) } onFirst: { dismiss() }
        case let .account(account):
          AccountEditor(account: account, token: account.token, workspace: account.workspace ?? "") {
            session.replace(account, with: $0)
            if start == page { dismiss() } else { path.removeLast() }  // back to where the user came from
          }
        case .diagnostics: DiagnosticsView(session: session)
        }
      }
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
      .confirmationDialog("清空全部 \(session.dives.count) 次记录？", isPresented: $asksToClear, titleVisibility: .visible) {
        Button("清空", role: .destructive) { session.dives.forEach(session.delete) }
      }
    }
    .tint(.words)
    .onAppear { if start != .overview { path = [start] } }
  }

  private func bound(_ seconds: Double) -> some View { Text("\(Int(seconds))").font(.footnote).foregroundColor(.secondary) }

  /// The options are toggles to iOS 16. In the switch style of the form each would fall apart into a label and a switch, and none could be chosen.
  private func picker<Value: Hashable>(_ title: String, _ selection: Binding<Value>, _ options: [(Value, String)]) -> some View {
    Picker(title, selection: selection) { ForEach(options, id: \.0) { Text($1).tag($0) } }.toggleStyle(.automatic)
  }
}

/// Whether the private system functions work on this phone, and what happened lately.
private struct DiagnosticsView: View {
  @ObservedObject var session: Session
  @State private var screen: UIImage?

  var body: some View {
    PageForm(title: "诊断") {
      Section("试一试") {
        Button("截取屏幕") { screen = ScreenCapture(PhoneScreen()).frame().flatMap { UIImage(frame: $0) } }
        if let screen { Image(uiImage: screen).resizable().scaledToFit().frame(maxHeight: 280) }
        ForEach(Destination.allCases, id: \.self) { place in Button(place.deed.text) { SpringBoard.go(to: place) } }
      }
      Section("运行日志") {
        ForEach(Array(session.logs.enumerated()), id: \.offset) { Text($1).font(.caption.monospaced()).textSelection(.enabled) }
        if !session.logs.isEmpty { Button("清空日志") { session.logs.removeAll() } }
      }
    }
  }
}

/// A form in the colours of the app.
struct PageForm<Content: View>: View {
  let title: String
  @ViewBuilder let content: () -> Content

  var body: some View {
    Form { Group(content: content).listRowBackground(Color.pane).toggleStyle(SwitchToggleStyle(tint: .azure)) }
      .scrollContentBackground(.hidden).background(Color.page.ignoresSafeArea()).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
  }
}
