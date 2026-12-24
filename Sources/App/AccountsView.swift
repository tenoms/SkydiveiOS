import SwiftUI

/// The accounts on this phone: tap to switch, swipe to remove, and add more below.
struct AccountsView: View {
  @ObservedObject var session: Session
  let onEdit: (Account) -> Void
  let onFirst: () -> Void  // the first account is all it takes to begin
  @State private var problem: String?
  @State private var showFiles = false
  @State private var removing: Account?

  var body: some View {
    PageForm(title: "账号") {
      if !session.accounts.all.isEmpty {
        Section {
          ForEach(session.accounts.all) { account in
            Button { session.use(account) } label: { row(account) }
              .overlay(alignment: .topTrailing) {
                Button { onEdit(account) } label: { Image(systemName: "square.and.pencil").frame(width: 44, height: 50).contentShape(Rectangle()) }
                  .foregroundColor(.azure).offset(x: 11).accessibilityLabel("编辑 \(account.name)")
              }
              .buttonStyle(.borderless)  // or a tap anywhere in the row would press both
              .swipeActions { Button("移除") { removing = account }.tint(.ripcord) }
          }
        } footer: {
          Text("点一下切换，左滑移除。")
        }
      }
      Section {
        Button("从剪贴板粘贴") { add(UIPasteboard.general.string ?? "") }
        Button("从文件选择") { showFiles = true }
      } header: {
        Text("添加账号")
      } footer: {
        Text(problem ?? "把 Mac 上 ~/.codex/auth.json 的内容复制过来，或者隔空投送这个文件。换账号登录 Codex 后再导入一次，就能添加另一个；同一个账号重新导入会更新登录。凭据只存在这台手机上。")
          .foregroundColor(problem == nil ? .secondary : .ripcord)
      }
    }
    .onAppear(perform: session.refreshQuotas)
    .confirmationDialog("移除 \(removing?.name ?? "")？", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible, presenting: removing) { account in
      Button("移除", role: .destructive) { withAnimation { session.remove(account) } }
    } message: { _ in Text("要再用它，需要重新导入。") }
    .fileImporter(isPresented: $showFiles, allowedContentTypes: [.json, .plainText, .data]) { result in
      guard let url = try? result.get() else { return }
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      if let text = try? String(contentsOf: url, encoding: .utf8) { add(text) }
    }
  }

  private func row(_ account: Account) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 14) {
        AccountBadge(account: account, quota: session.quotas[account.id])
        VStack(alignment: .leading, spacing: 2) {
          Text(account.name).lineLimit(1).truncationMode(.middle)
          Text(account.isExpired ? session.standing(of: account) : account.plan).font(.footnote).foregroundColor(account.isExpired ? .ripcord : .words.opacity(0.6))
        }
        Spacer(minLength: 0)
        if account.id == session.account?.id { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundColor(.azure).accessibilityLabel("正在使用") }
      }
      .padding(.trailing, 33)  // for the button that edits
      if !account.isExpired, let quota = session.quotas[account.id] { gauges(quota) }
    }
    .foregroundColor(.words).padding(.vertical, 6)
  }

  /// What is left of each window, and when it is full again.
  private func gauges(_ quota: Quota) -> some View {
    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
      ForEach(quota.windows) { window in
        GridRow {
          Text(window.name)
          let colour = window.isLow ? Color.ripcord : .words
          Capsule().fill(colour.opacity(window.isLow ? 0.35 : 0.12)).frame(height: 5).overlay {
            GeometryReader { track in Capsule().fill(colour).frame(width: window.isEmpty ? 0 : max(5, track.size.width * window.left)) }
          }
          Text(window.percent).fontWeight(.medium).gridColumnAlignment(.trailing)
          Text(window.reset ?? "").foregroundColor(.words.opacity(0.6)).gridColumnAlignment(.trailing)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel([window.name, window.text, window.reset ?? ""].joined(separator: "，"))
      }
    }
    .font(.footnote).monospacedDigit().lineLimit(1)
  }

  private func add(_ text: String) {
    let isFirst = session.accounts.all.isEmpty
    do {
      try withAnimation { try session.importAccount(text) }
      UINotificationFeedbackGenerator().notificationOccurred(.success)
      problem = nil
      if isFirst { onFirst() }
    } catch {
      UINotificationFeedbackGenerator().notificationOccurred(.error)
      problem = error.localizedDescription
    }
  }
}

/// The parts of a sign-in, just as they are in auth.json, to change one by one.
struct AccountEditor: View {
  let account: Account
  @State var token: String
  @State var workspace: String
  let onSave: (Account) -> Void

  /// What the fields amount to, if that is a sign-in.
  private var edited: Account? { Account(Data(token.utf8)).flatMap { Account(["access_token": $0.token, "account_id": workspace.trimmed]) } }

  var body: some View {
    let edited = edited
    PageForm(title: "编辑账号") {
      Section {
        // A TextField this long would not take the focus, and an editor of its own would stretch the row to the length of the text.
        Color.clear.frame(height: 180).overlay { TextEditor(text: $token).scrollContentBackground(.hidden) }
      } header: {
        HStack {
          Text("access_token")
          Spacer()
          Button("粘贴") { token = UIPasteboard.general.string ?? token }.foregroundColor(.azure)
        }
        .textCase(nil)
      } footer: {
        Text(edited.map(standing) ?? "这不是有效的 access_token。").foregroundColor(edited?.isExpired == false ? .secondary : .ripcord)
      }
      Section { TextField("留空就从 access_token 里读取", text: $workspace) } header: { Text("account_id").textCase(nil) }
    }
    .font(.footnote.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never).keyboardType(.asciiCapable)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) { Button("保存") { edited.map(onSave) }.disabled(edited == nil || edited == account) }
    }
  }

  private func standing(of account: Account) -> String {
    guard let expiry = account.expiry else { return account.name }
    return "\(account.name)，" + (account.isExpired ? "已过期" : "有效期到 " + expiry.formatted(.dateTime.month().day().hour().minute()))
  }
}

/// The account in use, on the sky. Opens to switch without a detour through the settings.
struct AccountMenu: View {
  @ObservedObject var session: Session
  let onManage: () -> Void

  var body: some View {
    if let account = session.account {
      Menu {
        ForEach(session.accounts.all) { other in
          Button { session.use(other) } label: {
            Text("\(other.name)\n\(session.standing(of: other))")  // menus have no subtitles before iOS 17
            if other.id == account.id { Image(systemName: "checkmark") }
          }
        }
        Divider()
        Button(action: onManage) { Label("添加或管理账号", systemImage: "person.crop.circle.badge.plus") }
      } label: {
        HStack(spacing: 10) {
          AccountBadge(account: account, quota: session.quotas[account.id])
          VStack(alignment: .leading, spacing: 1) {
            let window = account.isExpired ? nil : session.quotas[account.id]?.tightest
            Text(account.isExpired ? "登录已过期" : window?.text ?? "").font(.footnote.weight(.semibold))
            if let reset = window?.reset { Text(reset).font(.caption).opacity(0.8) }
          }
          .monospacedDigit()
        }
        .id(account.id).transition(.opacity)
      }
      .foregroundColor(.white).animation(.easeOut(duration: 0.25), value: account.id)
      .accessibilityLabel("账号 \(account.name)，\(session.standing(of: account))")
    }
  }
}

/// The initial of an account, in a ring that shows how much of its plan is left.
struct AccountBadge: View {
  let account: Account, quota: Quota?

  var body: some View {
    let left = account.isExpired ? 0 : quota?.tightest.left ?? 0, isLow = account.isExpired || quota?.tightest.isLow == true
    let colour = isLow ? AnyShapeStyle(Color.ripcord) : AnyShapeStyle(.foreground)
    Text(account.name.prefix(1).uppercased()).font(.system(size: 14, weight: .semibold)).frame(width: 32, height: 32)
      .background(Circle().stroke(colour, lineWidth: 2.5).opacity(isLow ? 0.45 : 0.22))
      .overlay(Circle().trim(from: 0, to: left).stroke(colour, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)))
  }
}
