import Foundation

/// The two requests that go over plain HTTPS. Everything else travels through the WebRTC connection that `answer` sets up.
enum Service {
  private static let http: URLSession = {
    let limits = URLSessionConfiguration.ephemeral
    (limits.timeoutIntervalForRequest, limits.timeoutIntervalForResource) = (10, 20)  // seconds of silence, and in all
    return URLSession(configuration: limits)
  }()

  /// What is left of an account. Asking also shows whether OpenAI can be reached, and whether it takes the sign-in.
  static func quota(_ account: Account) async throws -> Quota? {
    let (status, reply) = try await load("https://chatgpt.com/backend-api/wham/usage", account, [
      "originator": "Codex Desktop", "OAI-App-Brand": "chatgpt", "x-openai-codex-pricing-chooser": "1",
    ])
    guard status == 200 else { throw issue(status == 401 ? "这个账号的登录已失效，请更新。" : "没能查到额度 (HTTP \(status))。") }
    return (reply?["rate_limit"] as? Message).flatMap(Quota.init)
  }

  static func load(_ url: String, _ account: Account, post body: Data? = nil, _ fields: [String: String]) async throws -> (Int, Message?) {
    var request = URLRequest(url: URL(string: url)!, cachePolicy: .reloadIgnoringLocalCacheData)
    (request.httpMethod, request.httpBody, request.allHTTPHeaderFields) = (body == nil ? "GET" : "POST", body, fields)
    request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
    request.setValue(account.workspace, forHTTPHeaderField: "ChatGPT-Account-Id")
    do {
      let (data, response) = try await http.data(for: request)
      return ((response as? HTTPURLResponse)?.statusCode ?? 0, Message(json: data))
    } catch { throw issue("连不上 OpenAI：\(error.localizedDescription)") }
  }
}
