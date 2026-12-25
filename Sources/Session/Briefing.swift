import UIKit

/// How a call begins.
@MainActor extension Service {
  /// Trades our WebRTC offer for the service's answer.
  static func answer(to offer: String, _ account: Account, _ screen: PhoneScreen, _ settings: Session) async throws -> String {
    let session: Message = [
      "type": "skydive", "context": context(screen, settings), "input": [Any](), "frame_telemetry": true,
      "history": ["id": UUID().uuidString.lowercased(), "number": 1, "resume": false, "retention_days": 14, "remaining_items": 0] as Message,
      "state_snapshot": ["version": 1, "revision": 0, "next_task_id": 1, "tasks": [Any](), "files": [Any]()] as Message,
      "computer": [
        "platform": "macos", "reasoning_effort": settings.reasoningEffort, "inspect": false,
        "keyboard": ["keys": [String](), "symbolic_hotkeys": ["wait_for_user"] + (settings.controlEnabled ? hotkeys : [])],
        "command_extensions": ["confirm", "hangup"], "previews": ["label_text"],
        "drawing": ["supported": ["canvas", "canvas.list", "ink", "annotations.clear"]],
        "timing": ["client_action_freshness": true, "client_monotonic": true, "sleep_mode": "relative"] as Message,
      ] as Message,
    ]
    let body = (["session": session, "transport": ["type": "webrtc", "sdp": offer, "dcid": 0, "instant_connect": true] as Message] as Message).json
    guard body.count <= 64_000 else { throw issue("会话协商请求超出限制。") }
    let (status, reply) = try await load("https://chatgpt.com/realtime/sd", account, post: body,
                                         ["Content-Type": "application/json", "User-Agent": "Skydive/1.0 (macOS) SkydiveEvents/1"])
    guard status == 201 else {
      let notes = [401: "这个账号的登录已失效，请在「设置 → 账号」里更新。", 403: "这个账号没有 Skydive 权限。", 429: "这个账号的额度用完了。"]
      guard let note = notes[status] else { throw issue("连接失败 (HTTP \(status))。") }
      throw issue(note + (settings.accounts.all.count > 1 ? "可以点左上角换一个账号。" : ""))
    }
    guard let answer = (reply?["transport"] as? Message)?.text("sdp"), !answer.isEmpty, (reply?["session"] as? Message)?.text("id").isEmpty == false else {
      throw issue("服务端应答格式异常。")
    }
    return answer
  }

  private static let hotkeys = Destination.allCases.map(\.rawValue) + ["open_app"] + Gesture.allCases.map(\.rawValue)

  /// What the assistant should know about this phone before it starts.
  private static func context(_ screen: PhoneScreen, _ settings: Session) -> String {
    let w = Int(screen.video.width), h = Int(screen.video.height)
    var context = """
      This is not a Mac but an iPhone. The picture shows its whole display (\(w)x\(h) pixels; \(h)x\(w) while an app is in landscape, and turning clears all marks). \
      There is no mouse, menu bar, Dock, window, right click or hover, only fingers. Accessibility inspect is unavailable; rely on the picture. \
      Annotate with ink: text1 for words, pen strokes for shapes. Close outlines by repeating the first point; a box needs only its four corners. \
      Use annotations.clear to remove all marks. \
      The user speaks first. Until you have heard them, do nothing and write nothing: no greeting, no question, no offer of help. \
      Every second on the line costs the user. So whenever you have asked them something or cannot go on without them, press the hotkey wait_for_user right after: \
      the phone hangs up and calls you again as soon as they speak. Never press it while you are watching or waiting for something on the screen.
      """
    if settings.controlEnabled {
      context += """

        How to use this phone:
        - computer.click taps, with count=2 it double-taps, with button=right it touches and holds. Move there first.
        - computer.scroll moves a list by exactly dy pixels and stops at once, however far it is. Look for a search field before scrolling through a long list.
        - computer.drag puts the finger down, computer.move slides it, computer.release lifts it: for sliders, wheels and maps. With button=right the finger first holds, which picks up an icon or a row.
        - computer.text puts any text into the field that has the cursor, so tap the field first. computer.press works there too: enter, backspace, cmd+a and the like.
        - Hotkeys act at once in any app. Always prefer them to gestures of your own and to looking for an icon: \(Destination.allCases.map(\.rawValue).joined(separator: ", ")). \
        back leaves a page, previous_app returns to the app before. swipe_left, swipe_right, swipe_up and swipe_down flick at the pointer: \
        to turn pages, go to the next video or put away a sheet. zoom_in and zoom_out pinch at the pointer.
        - To open an app, use open_app and right after it computer.text with its name. If that fails, look for it with search.
        - You are shown the picture after each step once it stands still. If it still loads, wait a moment.

        """
      let speed = settings.fingerSpeed, seconds = String(format: "%.2f", speed.travel(300))
      context += "Finger speed preset at session start: \(speed.rawValue). "
      context += speed == .fast ? "The finger reaches its targets immediately." : """
        Before it touches, the finger visibly travels to its target, which takes about \(seconds) s for 300 pixels and is included in the result. \
        For time-critical taps, move there first: a click where the finger already is lands at once.
        """
      context += " Drags and scrolls always take the same time."
    } else { context += " Read-only screen mode: guide the user using ink annotations and text labels only." }
    if settings.speaksReplies {
      context += " Every text1 label is also read aloud. Answer questions and report results in one short, natural spoken sentence, in the user's language, as a single label. Do not label routine steps."
    }
    context += " Before acting, set a concise Chinese task title describing the current goal."
    if let before = settings.dive?.minutes, !before.isEmpty {
      context += "\nYou had hung up, and the user has begun to speak again. Do not repeat yourself. What was said and done before in this conversation, the latest last:\n\(before)"
    }
    let preferences = settings.instructions.trimmed
    if preferences.isEmpty { return context }
    context += "\nUser preferences:\n"
    return context + String(decoding: preferences.utf8.prefix(32_768 - context.utf8.count), as: UTF8.self)
  }
}
