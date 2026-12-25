import AppIntents

/// What the app can do in Shortcuts. None of it needs the app to be opened.
struct StartCall: AppIntent {
  static let title: LocalizedStringResource = "开始通话"
  static let description = IntentDescription("在当前的 App 上直接开始，连上助手后完成。")

  func perform() async throws -> some IntentResult {
    try await Session.shared.visit { try await $0.ring() }
    return .result()
  }
}

struct EndCall: AppIntent {
  static let title: LocalizedStringResource = "结束通话"

  func perform() async throws -> some IntentResult {
    await Session.shared.visit { await $0.hangUp() }
    return .result()
  }
}

struct UseAccount: AppIntent {
  static let title: LocalizedStringResource = "切换账号"
  static let description = IntentDescription("下次开始通话时生效。")
  static var parameterSummary: some ParameterSummary { Summary("切换到\(\.$account)") }
  @Parameter(title: "账号") var account: Account

  @MainActor func perform() async throws -> some IntentResult {
    Session.shared.use(account)
    return .result()
  }
}

struct CheckQuota: AppIntent {
  static let title: LocalizedStringResource = "查询剩余额度"
  static let description = IntentDescription("得到 0 到 100 的数字。有几个额度时，取最紧张的那个。")
  @Parameter(title: "账号", description: "留空就查正在使用的账号。") var account: Account?

  func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
    guard let account = account ?? Accounts.load().current else { throw issue("请先导入账号。") }
    guard let window = try await Service.quota(account)?.tightest else { throw issue("没能查到 \(account.name) 的额度。") }
    return .result(value: Int((window.left * 100).rounded()), dialog: "\([window.text, window.reset].compactMap { $0 }.joined(separator: "，"))")
  }
}

extension Account: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "账号"
  static let defaultQuery = AccountQuery()
  var displayRepresentation: DisplayRepresentation { .init(title: "\(name)", subtitle: "\(plan)") }
}

struct AccountQuery: EntityQuery {
  func entities(for ids: [Account.ID]) async throws -> [Account] { Accounts.load().all.filter { ids.contains($0.id) } }
  func suggestedEntities() async throws -> [Account] { Accounts.load().all }
}
