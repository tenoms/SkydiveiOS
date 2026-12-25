import Foundation

/// Stands in for the network.
enum Service {
  /// With the percentage used and the hours until the reset, for the short window and for the week.
  private static let people: [(name: String, plan: String, short: (Double, Double), week: (Double, Double))] = [
    ("anna@example.com", "pro", (37, 1.5), (20, 80)), ("studio@example.com", "team", (100, 3), (65, 50)), ("ben@example.com", "plus", (59, 4), (92, 26)),
    ("carl@example.com", "plus", (0, 0), (0, 0)),  // whose sign-in has expired
  ]

  static var accounts: Accounts {
    var accounts = Accounts()
    for person in people.reversed() {
      let claims: Message = ["exp": Date(timeIntervalSinceNow: person.name.hasPrefix("carl") ? -3600 : 8 * 86_400).timeIntervalSince1970, "https://api.openai.com/profile": ["email": person.name], "https://api.openai.com/auth": ["chatgpt_plan_type": person.plan]]
      accounts.add(Account(["access_token": "eyJhbGciOiJub25lIn0.\(claims.json.base64EncodedString()).\(String(repeating: "preview", count: 200))", "account_id": "workspace-of-\(person.name.prefix(4))"])!)
    }
    return accounts
  }

  static func quota(_ account: Account) async throws -> Quota? {
    if UserDefaults.standard.bool(forKey: "unreachable") { throw issue("连不上 OpenAI：请求超时。") }
    guard let person = people.first(where: { $0.name == account.name }) else { return nil }
    func window(_ use: (Double, Double), _ hours: Int) -> Message { ["used_percent": use.0, "limit_window_seconds": hours * 3600, "reset_after_seconds": use.1 * 3600] }
    return Quota(["primary_window": window(person.short, 5), "secondary_window": window(person.week, 168)])
  }
}
