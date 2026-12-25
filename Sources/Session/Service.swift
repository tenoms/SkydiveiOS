import Foundation

/// The two requests that go over plain HTTPS. Everything else travels through the WebRTC connection that `answer` sets up.
enum Service {
  private static let http = URLSession(configuration: .ephemeral)

  static func quota(_ account: Account) async -> Quota? {
    guard let (status, reply) = try? await load("https://chatgpt.com/backend-api/wham/usage", account, timeout: 15, [
      "originator": "Codex Desktop", "OAI-App-Brand": "chatgpt", "x-openai-codex-pricing-chooser": "1",
    ]), status == 200 else { return nil }
    return (reply?["rate_limit"] as? Message).flatMap(Quota.init)
  }

  static func load(_ url: String, _ account: Account, timeout: TimeInterval, post body: Data? = nil, _ fields: [String: String]) async throws -> (Int, Message?) {
    var request = URLRequest(url: URL(string: url)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
    (request.httpMethod, request.httpBody, request.allHTTPHeaderFields) = (body == nil ? "GET" : "POST", body, fields)
    request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
    request.setValue(account.workspace, forHTTPHeaderField: "ChatGPT-Account-Id")
    let (data, response) = try await http.data(for: request)
    return ((response as? HTTPURLResponse)?.statusCode ?? 0, Message(json: data))
  }
}
