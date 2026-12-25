import Foundation
import Security

/// A ChatGPT sign-in taken over from Codex on the Mac.
struct Account: Hashable, Identifiable, Sendable {
  let token: String, workspace: String?
  /// Read from the token, without checking it: this only serves to tell accounts apart. One person may have several workspaces.
  let id: String, name: String, plan: String, expiry: Date?
  var isExpired: Bool { expiry.map { $0 < Date() } ?? false }

  /// Accepts the contents of auth.json, or just an access token.
  init?(_ data: Data) {
    let text = String(decoding: data, as: UTF8.self).trimmed, json = Message(json: data)
    let isBare = json == nil && text.hasPrefix("eyJ") && text.contains(".") && text.count > 40
    self.init(isBare ? ["access_token": text] : json?["tokens"] as? Message ?? json ?? [:])
  }

  init?(_ tokens: Message) {
    token = tokens.text("access_token").trimmed
    guard !token.isEmpty else { return nil }
    let claims = Self.claims(of: token), login = claims["https://api.openai.com/auth"] as? Message ?? [:]
    let email = (claims["https://api.openai.com/profile"] as? Message ?? [:]).text("email")
    func first(_ values: String...) -> String? { values.first { !$0.isEmpty } }
    workspace = first(tokens.text("account_id"), login.text("chatgpt_account_id"))
    id = first(login.text("chatgpt_user_id"), login.text("user_id"), email, token)! + " " + (workspace ?? "")
    name = first(email) ?? "账号 …\(token.suffix(4))"
    plan = login.text("chatgpt_plan_type").replacingOccurrences(of: "_", with: " ").capitalized
    expiry = claims.num("exp").map { Date(timeIntervalSince1970: $0) }
  }

  /// The middle part of a JSON Web Token.
  private static func claims(of token: String) -> Message {
    let parts = token.split(separator: ".")
    guard parts.count == 3 else { return [:] }
    let payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    return Data(base64Encoded: payload.padding(toLength: (payload.count + 3) / 4 * 4, withPad: "=", startingAt: 0)).flatMap(Message.init(json:)) ?? [:]
  }
}

/// How much of a plan is left. A plan has a window of a few hours and one for the week, and each fills up again at its own time.
struct Quota: Codable {
  struct Window: Identifiable, Codable {
    let left: Double, hours: Int, renewal: Date?  // left: from 0 to 1
    var id: Int { hours }

    init?(_ window: Message) {
      guard let used = window.num("used_percent") else { return nil }
      (left, hours) = (max(0, min(1, 1 - used / 100)), Int((window.num("limit_window_seconds") ?? 0) / 3600))
      renewal = window.num("reset_at").map { Date(timeIntervalSince1970: $0) } ?? window.num("reset_after_seconds").map { Date(timeIntervalSinceNow: $0) }
    }

    var isLow: Bool { left < 0.15 }
    var isEmpty: Bool { left < 0.005 }
    var percent: String { "\(Int((left * 100).rounded()))%" }
    var text: String { isEmpty ? "已用完" : "还剩 " + percent }
    var name: String { hours == 0 ? "额度" : hours < 24 ? "\(hours) 小时" : hours == 168 ? "每周" : (28...31).contains(hours / 24) ? "每月" : "\(hours / 24) 天" }

    /// Such as "23:10 重置", "明天 09:30 重置" or "周一 09:30 重置".
    var reset: String? {
      guard let renewal, renewal > Date() else { return nil }
      let calendar = Calendar.current, days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: calendar.startOfDay(for: renewal)).day ?? 0
      let day = days == 0 ? "" : days == 1 ? "明天 " : renewal.formatted(days < 7 ? .dateTime.weekday() : .dateTime.month().day()) + " "
      return day + renewal.formatted(date: .omitted, time: .shortened) + " 重置"
    }
  }

  let windows: [Window]
  /// The one that holds the user back first, and longest.
  let tightest: Window

  init?(_ limits: Message) {
    windows = ["primary_window", "secondary_window"].compactMap { (limits[$0] as? Message).flatMap(Window.init) }
    guard let tightest = windows.min(by: { ($0.left, $1.renewal ?? .distantPast) < ($1.left, $0.renewal ?? .distantPast) }) else { return nil }
    self.tightest = tightest
  }

  /// The last ones seen, for when there is no connection.
  static var known: [Account.ID: Quota] {
    get { UserDefaults.standard.data(forKey: "quotas").flatMap { try? JSONDecoder().decode([Account.ID: Quota].self, from: $0) } ?? [:] }
    set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "quotas") }
  }
}

/// The sign-ins on this phone, and which one is in use. Kept in the keychain, or in a file where the keychain is not available.
struct Accounts {
  private(set) var all = [Account]()
  private var choice: Account.ID?
  var current: Account? { all.first { $0.id == choice } ?? all.first }

  /// Adds an account, or renews the sign-in of one that is already here. Either way it is the one the user wants now.
  mutating func add(_ account: Account) {
    if let i = all.firstIndex(where: { $0.id == account.id }) { all[i] = account } else { all.append(account) }
    choice = account.id
  }
  /// Puts an edited account in the place of the old one. If it is now the same as another one here, the two become one.
  mutating func replace(_ old: Account, with new: Account) {
    let isCurrent = current?.id == old.id
    all.removeAll { $0.id == new.id && $0.id != old.id }
    if let i = all.firstIndex(where: { $0.id == old.id }) { all[i] = new }
    if isCurrent { choice = new.id }
  }
  mutating func use(_ account: Account) { choice = account.id }
  mutating func remove(_ account: Account) { all.removeAll { $0.id == account.id } }

  private static let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "io.github.tenoms.skydive-ios", kSecAttrAccount: "codex-auth-json"]
  private static let file = appFile("auth.json")

  static func load() -> Accounts {
    var found: CFTypeRef?, accounts = Accounts()
    SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
    guard let data = found as? Data ?? (try? Data(contentsOf: file)), let json = Message(json: data) else { return accounts }
    // Earlier versions knew a single account, stored just like auth.json.
    accounts.all = (json["accounts"] as? [Message] ?? [json["tokens"] as? Message ?? json]).compactMap { Account($0) }
    accounts.choice = json["current"] as? String
    if found == nil { try? accounts.save() }  // to the keychain, the only place that the widgets can see
    return accounts
  }

  func save() throws {
    let list: [Message] = all.map { ["access_token": $0.token, "account_id": $0.workspace ?? ""] }
    let content = [kSecValueData: (["accounts": list, "current": current?.id ?? ""] as Message).json] as [CFString: Any]
    var status = SecItemUpdate(Self.item as CFDictionary, content as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(Self.item.merging(content) { $1 }.merging([kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil)
    }
    if status == errSecSuccess { try? FileManager.default.removeItem(at: Self.file) } else { try (content[kSecValueData] as? Data)?.write(to: Self.file, options: .atomic) }
  }
}
