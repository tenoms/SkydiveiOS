import UIKit

/// The two requests that go over plain HTTPS. Everything else travels through the WebRTC connection they set up.
@MainActor enum Service {
  private static let http = URLSession(configuration: .ephemeral)

  /// Trades our WebRTC offer for the service's answer.
  static func answer(to offer: String, _ account: Account, _ screen: PhoneScreen, _ settings: Session) async throws -> String {
    let session: Message = [
      "type": "skydive", "context": context(screen, settings), "input": [Any](), "frame_telemetry": true,
      "history": ["id": UUID().uuidString.lowercased(), "number": 1, "resume": false, "retention_days": 14, "remaining_items": 0] as Message,
      "state_snapshot": ["version": 1, "revision": 0, "next_task_id": 1, "tasks": [Any](), "files": [Any]()] as Message,
      "computer": [
        "platform": "macos", "reasoning_effort": settings.reasoningEffort, "inspect": false,
        "keyboard": ["keys": (1...20).map { "f\($0)" } + ["help"], "symbolic_hotkeys": settings.controlEnabled ? ["space_left", "space_right"] : []],
        "command_extensions": ["confirm", "hangup"], "previews": ["label_text"],
        "drawing": ["supported": ["canvas", "canvas.list", "ink", "annotations.clear"]],
        "timing": ["client_action_freshness": true, "client_monotonic": true, "sleep_mode": "relative"] as Message,
      ] as Message,
    ]
    let body = (["session": session, "transport": ["type": "webrtc", "sdp": offer, "dcid": 0, "instant_connect": true] as Message] as Message).json
    guard body.count <= 64_000 else { throw issue("会话协商请求超出限制。") }
    let status: Int, reply: Message?
    do {
      (status, reply) = try await load("https://chatgpt.com/realtime/sd", account, timeout: 25, post: body,
                                       ["Content-Type": "application/json", "User-Agent": "Skydive/1.0 (macOS) SkydiveEvents/1"])
    } catch { throw issue("连接失败：\(error.localizedDescription)") }
    guard status == 201 else {
      let notes = [401: "登录态已过期，请重新导入 auth.json。", 403: "请确认账号具备 Skydive 权限。", 429: "已达额度上限。"]
      throw issue("连接失败 (HTTP \(status))。" + (notes[status] ?? ""))
    }
    guard let answer = (reply?["transport"] as? Message)?.text("sdp"), !answer.isEmpty, (reply?["session"] as? Message)?.text("id").isEmpty == false else {
      throw issue("服务端应答格式异常。")
    }
    return answer
  }

  /// The plan and what is left of it, such as "PRO · 可用 63%".
  static func quota(_ account: Account) async -> String? {
    guard let (status, reply) = try? await load("https://chatgpt.com/backend-api/wham/usage", account, timeout: 15, [
      "originator": "Codex Desktop", "OAI-App-Brand": "chatgpt", "x-openai-codex-pricing-chooser": "1",
    ]), status == 200, let reply else { return nil }
    let used = ((reply["rate_limit"] as? Message)?["primary_window"] as? Message)?.num("used_percent")
    let parts = [reply.text("plan_type").uppercased(), used.map { "可用 \(max(0, min(100, Int((100 - $0).rounded()))))%" } ?? ""].filter { !$0.isEmpty }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  private static func load(_ url: String, _ account: Account, timeout: TimeInterval, post body: Data? = nil, _ fields: [String: String]) async throws -> (Int, Message?) {
    var request = URLRequest(url: URL(string: url)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
    (request.httpMethod, request.httpBody, request.allHTTPHeaderFields) = (body == nil ? "GET" : "POST", body, fields)
    request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
    request.setValue(account.id, forHTTPHeaderField: "ChatGPT-Account-Id")
    let (data, response) = try await http.data(for: request)
    return ((response as? HTTPURLResponse)?.statusCode ?? 0, Message(json: data))
  }

  /// What the assistant should know about this phone before it starts.
  private static func context(_ screen: PhoneScreen, _ settings: Session) -> String {
    let w = Int(screen.video.width), h = Int(screen.video.height)
    var context = """
      iOS iPhone portrait display (\(w)x\(h) video pixels, \(Int(screen.bounds.width))x\(Int(screen.bounds.height)) points). \
      Mouse commands become finger touches: computer.click taps (count=2 double-taps, button=right long-presses); \
      computer.drag presses the finger down at the pointer, computer.move slides it and computer.release lifts it; computer.scroll swipes. \
      Use an explicit move before the first click, scroll or drag. computer.text pastes Unicode text into the focused field. \
      To return to the Home screen, drag from the bottom edge (x=\(w / 2), y=\(h - 10)) up to y=\(Int(Double(h) * 0.45)). \
      Accessibility inspect is unavailable; rely on visual coordinates. \
      Annotate with ink: text1 for words, pen strokes for shapes. Close outlines by repeating the first point; a box needs only its four corners. \
      Use annotations.clear to remove all marks.
      """
    if !settings.controlEnabled { context += " Read-only screen mode: guide the user using ink annotations and text labels only." }
    if settings.speaksReplies {
      context += " Every text1 label is also read aloud. Answer questions and report results in one short, natural spoken sentence, in the user's language, as a single label. Do not label routine steps."
    }
    context += " Before acting, set a concise Chinese task title describing the current goal."
    let preferences = settings.instructions.trimmed
    if preferences.isEmpty { return context }
    context += "\nUser preferences:\n"
    return context + String(decoding: preferences.utf8.prefix(32_768 - context.utf8.count), as: UTF8.self)
  }
}
