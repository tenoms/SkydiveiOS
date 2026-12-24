import CoreVideo
import Foundation

enum SkydiveProtocol {
  static let signalingURL = URL(string: "https://chatgpt.com/realtime/sd")!
  static let stunURL = "stun:stun.l.google.com:19302"
  static let userAgent = "Skydive/1.0 (macOS) SkydiveEvents/1"
  static let maxContextBytes = 32_768
  static let maxMessageBytes = 64_000
  static let ntpToUnixSeconds = 2_208_988_800.0
  static let reasoningEfforts: Set<String> = ["none", "low", "medium", "high", "xhigh"]
  static let defaultSymbolicHotkeys = ["space_left", "space_right"]
  static let terminalCommands: Set<String> = ["computer.stop", "computer.hangup"]
}

private struct SignalingResponse: Decodable {
  struct SessionInfo: Decodable { let id: String }
  struct TransportInfo: Decodable { let type: String; let sdp: String }
  let session: SessionInfo
  let transport: TransportInfo
}

final class SkydiveClient: NSObject, SDWebRTCPeerDelegate {
  var onEvent: ((Message) -> Void)?
  var onEnd: ((Int) -> Void)?

  private var peer: SDWebRTCPeer?
  private let urlSession = URLSession(configuration: .ephemeral)
  private var store: HistoryStore?
  private var stopped = false
  private var active = false
  private var muted = false
  private var control = true
  private var remoteSDPApplied = false
  private var latestPixelBuffer: CVPixelBuffer?
  private let frameLock = NSLock()
  private var videoFramesPushed = 0
  private var lastTickPushed = 0
  private var lastTickEncoded = 0
  private var stallTicks = 0
  private var memoryRevision = 0
  private var taskID: Int?
  private var safetyCheck = false
  private var drafts: [String: Message] = [:]
  private var frameCheckTimer: Timer?
  private var rttTimer: Timer?
  private var instructions = ""
  private var speaksReplies = false
  private var reasoningEffort = "medium"
  private var screen = PhoneScreen()

  func launch(screen: PhoneScreen, control: Bool, instructions: String,
              reasoningEffort: String, persistHistory: Bool, speaksReplies: Bool) throws {
    guard AuthStore.load() != nil else {
      throw AppError("尚未导入登录态，请在设置中粘贴或导入 ~/.codex/auth.json。")
    }
    guard SDWebRTCPeer.isAvailable() else {
      throw AppError("LiveKitWebRTC.framework 未加载成功。")
    }
    guard let p = SDWebRTCPeer(stunURL: SkydiveProtocol.stunURL) else {
      throw AppError("无法初始化 WebRTC 连接。")
    }
    self.screen = screen
    self.control = control
    self.instructions = instructions
    self.speaksReplies = speaksReplies
    self.reasoningEffort = SkydiveProtocol.reasoningEfforts.contains(reasoningEffort) ? reasoningEffort : "medium"
    store = persistHistory ? HistoryStore() : nil
    self.peer = p
    p.delegate = self

    p.createOffer { [weak self] sdp, err in
      guard let self, !self.stopped else { return }
      if err != nil || sdp == nil {
        self.fail("无法生成 WebRTC offer。")
        return
      }
      self.peer?.waitForICEGathering(withTimeout: 3.5) { [weak self] gathered in
        guard let self, !self.stopped else { return }
        guard let finalSDP = gathered ?? sdp else {
          self.fail("ICE 候选收集失败。")
          return
        }
        self.emit("event", ["name": "offer.sent"])
        self.negotiate(sdp: finalSDP)
      }
    }
  }

  private func buildContext() -> String {
    let w = screen.videoWidth, h = screen.videoHeight
    var ctx = "iOS iPhone portrait display (\(w)x\(h) video pixels, \(Int(screen.bounds.width))x\(Int(screen.bounds.height)) points)."
    ctx += " Mouse commands become finger touches: computer.click taps (count=2 double-taps, button=right long-presses);"
    ctx += " computer.drag presses the finger down at the pointer, computer.move slides it and computer.release lifts it; computer.scroll swipes."
    ctx += " Use an explicit move before the first click, scroll or drag. computer.text pastes Unicode text into the focused field."
    ctx += " To return to the Home screen, drag from the bottom edge (x=\(w / 2), y=\(h - 10)) up to y=\(Int(Double(h) * 0.45)). Accessibility inspect is unavailable; rely on visual coordinates."
    ctx += " Annotate with ink: text1 for words, pen strokes for shapes. Close outlines by repeating the first point; a box needs only its four corners. Use annotations.clear to remove all marks."
    if !control {
      ctx += " Read-only screen mode: guide the user using ink annotations and text labels only."
    }
    if speaksReplies {
      ctx += " Every text1 label is also read aloud. Answer questions and report results in one short, natural spoken sentence, in the user's language, as a single label. Do not label routine steps."
    }
    ctx += " Before acting, set a concise Chinese task title describing the current goal."
    let trimmed = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty {
      let prefix = ctx + "\nUser preferences:\n"
      let room = max(0, SkydiveProtocol.maxContextBytes - prefix.utf8.count)
      let clipped = trimmed.utf8.count > room ? String(decoding: trimmed.utf8.prefix(room), as: UTF8.self) : trimmed
      ctx = prefix + clipped
    }
    return ctx
  }

  private func negotiate(sdp: String) {
    guard let auth = AuthStore.load() else {
      fail("未检测到登录态，请先导入 auth.json。")
      return
    }
    let payload: Message = [
      "type": "skydive",
      "context": buildContext(),
      "input": [Any](),
      "frame_telemetry": true,
      "history": [
        "id": UUID().uuidString.lowercased(),
        "number": 1,
        "resume": false,
        "retention_days": 14,
        "remaining_items": 0,
      ] as Message,
      "state_snapshot": [
        "version": 1,
        "revision": 0,
        "next_task_id": 1,
        "tasks": [Any](),
        "files": [Any](),
      ] as Message,
      "computer": [
        "platform": "macos",
        "reasoning_effort": reasoningEffort,
        "inspect": false,
        "keyboard": [
          "keys": (1...20).map { "f\($0)" } + ["help"],
          "symbolic_hotkeys": control ? SkydiveProtocol.defaultSymbolicHotkeys : [],
        ],
        "command_extensions": ["confirm", "hangup"],
        "drawing": ["supported": ["canvas", "canvas.list", "ink", "annotations.clear"]],
        "previews": ["label_text"],
        "timing": ["client_action_freshness": true, "client_monotonic": true, "sleep_mode": "relative"],
      ] as Message,
    ]
    let bodyObj: Message = [
      "session": payload,
      "transport": ["type": "webrtc", "sdp": sdp, "dcid": 0, "instant_connect": true],
    ]
    guard let body = try? JSONSerialization.data(withJSONObject: bodyObj), body.count <= SkydiveProtocol.maxMessageBytes else {
      fail("会话协商请求超出限制。")
      return
    }
    var req = URLRequest(url: SkydiveProtocol.signalingURL, timeoutInterval: 25)
    req.httpMethod = "POST"
    req.httpBody = body
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue(SkydiveProtocol.userAgent, forHTTPHeaderField: "User-Agent")
    req.setValue("Bearer \(auth.accessToken)", forHTTPHeaderField: "Authorization")
    if let aid = auth.accountID { req.setValue(aid, forHTTPHeaderField: "ChatGPT-Account-Id") }

    urlSession.dataTask(with: req) { [weak self] data, resp, err in
      guard let self, !self.stopped else { return }
      if let err {
        self.fail("连接失败：\(err.localizedDescription)")
        return
      }
      let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
      guard status == 201, let data else {
        let notes = [401: "登录态已过期，请重新导入 auth.json。", 403: "请确认账号具备 Skydive 权限。", 429: "已达额度上限。"]
        self.fail("连接失败 (HTTP \(status))。" + (notes[status] ?? ""))
        return
      }
      guard let decoded = try? JSONDecoder().decode(SignalingResponse.self, from: data),
            !decoded.session.id.isEmpty, !decoded.transport.sdp.isEmpty else {
        self.fail("服务端应答格式异常。")
        return
      }
      self.peer?.setRemoteAnswerSDP(decoded.transport.sdp) { [weak self] setErr in
        guard let self, !self.stopped else { return }
        if setErr != nil {
          self.fail("无法应用服务端 WebRTC 应答。")
          return
        }
        self.frameLock.lock()
        self.remoteSDPApplied = true
        let pending = self.latestPixelBuffer
        self.latestPixelBuffer = nil
        self.frameLock.unlock()
        if let pending {
          self.pushNow(pending)
        }
      }
    }.resume()
  }

  private func pushNow(_ buffer: CVPixelBuffer) {
    guard !stopped, let peer else { return }
    frameLock.lock()
    videoFramesPushed += 1
    frameLock.unlock()
    let tsNs = Int64(bitPattern: DispatchTime.now().uptimeNanoseconds & UInt64(Int64.max))
    peer.push(buffer, timestampNs: tsNs)
  }

  func pixelBuffer(_ buffer: CVPixelBuffer) {
    guard !stopped else { return }
    frameLock.lock()
    let ready = remoteSDPApplied
    if !ready {
      latestPixelBuffer = buffer
    }
    frameLock.unlock()
    if ready {
      pushNow(buffer)
    }
  }

  func audio(_ pcm: Data) {
    guard !stopped, !muted else { return }
    peer?.pushAudioPCM(pcm)
  }

  func setMuted(_ value: Bool) {
    muted = value
    if muted { peer?.clearAudio() }
  }

  func answer(id: String, status: String, held: [String] = []) {
    var entry: Message = ["command_id": id, "status": status]
    if status != "succeeded" { entry["code"] = status == "skipped" ? "stale_context" : "invalid_command" }
    appLog.notice("RESULT \(id, privacy: .public) \(status, privacy: .public)")
    sendEvent("computer.command.results", ["results": [entry], "held_modifiers": held])
  }

  func stop() {
    guard !stopped else { return }
    if active { sendEvent("session.close") }
    stopped = true
    active = false
    frameLock.lock()
    remoteSDPApplied = false
    latestPixelBuffer = nil
    frameLock.unlock()
    DispatchQueue.main.async { [weak self] in
      self?.frameCheckTimer?.invalidate()
      self?.frameCheckTimer = nil
      self?.rttTimer?.invalidate()
      self?.rttTimer = nil
    }
    let p = peer
    peer?.delegate = nil
    peer = nil
    if let p {
      // Leave a moment for session.close and any last result to go out.
      DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25) { p.close() }
    }
    let cb = onEnd
    onEnd = nil
    DispatchQueue.main.async { cb?(0) }
  }

  private func fail(_ text: String) {
    guard !stopped else { return }
    emit("error", ["text": text])
    stop()
  }

  private func emit(_ kind: String, _ extra: Message = [:]) {
    var obj = extra
    obj["kind"] = kind
    DispatchQueue.main.async { [weak self] in
      self?.onEvent?(obj)
    }
  }

  @discardableResult
  private func sendEvent(_ type: String, _ fields: Message = [:]) -> Bool {
    guard let peer, peer.isChannelOpen else { return false }
    var ev = fields
    ev["type"] = type
    ev["event_id"] = UUID().uuidString.lowercased()
    guard let data = try? JSONSerialization.data(withJSONObject: ev),
          let str = String(data: data, encoding: .utf8) else { return false }
    return peer.sendText(str)
  }

  // MARK: - SDWebRTCPeerDelegate

  func webrtcDidOpenDataChannel() {
    guard !stopped else { return }
    emit("event", ["name": "channel.open"])
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.stopped else { return }
      self.frameCheckTimer = Timer.scheduledTimer(withTimeInterval: 25.0, repeats: false) { [weak self] _ in
        guard let self, !self.stopped else { return }
        if self.videoFramesPushed == 0 { self.fail("未采集到屏幕画面。") }
      }
      self.rttTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
        guard let self, !self.stopped, let peer = self.peer else { return }
        let pushedVideo = self.videoFramesPushed
        let encodedNow = peer.frames.count
        appLog.notice("TICK pushed=\(pushedVideo) encoded=\(encodedNow)")
        if pushedVideo > self.lastTickPushed + 2 && encodedNow == self.lastTickEncoded {
          self.stallTicks += 1
          if self.stallTicks >= 2 {
            self.stallTicks = 0
            appLog.error("Encoder stalled, restarting it")
            peer.requestEncoderRecovery()
          }
        } else if encodedNow > self.lastTickEncoded {
          self.stallTicks = 0
        }
        self.lastTickPushed = pushedVideo
        self.lastTickEncoded = encodedNow
        peer.pollRTT { [weak self] rtt in
          guard let self, !self.stopped else { return }
          var payload: Message = ["frames": peer.frames.count]
          if let rtt { payload["rtt_ms"] = rtt.doubleValue }
          self.emit("connection", payload)
        }
      }
    }
  }

  func webrtcDidCloseDataChannel() { if !stopped { stop() } }

  func webrtcDidChangeConnectionState(_ state: Int) {
    appLog.notice("CONNECTION state=\(state)")
    if state == 4 && !stopped { fail("实时连接已断开。") }
    else if state == 5 && !stopped { stop() }
  }

  func webrtcDidReceiveMessage(_ text: String) {
    guard !stopped, let data = text.data(using: .utf8),
          let event = try? JSONSerialization.jsonObject(with: data) as? Message,
          let kind = event["type"] as? String else { return }

    switch kind {
    case "session.created":
      active = true
      emit("connected")

    case "memory.update":
      if let update = event["update"] as? Message,
         let uid = update["update_id"] as? String, !uid.isEmpty {
        (update["upsert_tasks"] as? [Message])?.forEach(track)
        if let rev = (update["base_revision"] as? NSNumber)?.intValue {
          memoryRevision = max(memoryRevision, rev + 1)
        }
        sendEvent("memory.updated", ["update_id": uid, "outcome": "committed", "revision": memoryRevision])
      }

    case "memory.history.request":
      let rev = (event["origin_revision"] as? NSNumber)?.intValue ?? 0
      let page = (event["page_index"] as? NSNumber)?.intValue ?? 0
      sendEvent("memory.history.page", [
        "origin_revision": rev,
        "page_index": page,
        "chunk_index": 0,
        "chunk_count": 1,
        "data": "",
      ])

    case "memory.attachment.request":
      if let tid = event["transfer_id"] as? String, let aid = event["attachment_id"] as? String {
        sendEvent("memory.attachment.unavailable", ["transfer_id": tid, "attachment_id": aid])
      }

    case "computer.safety.started":
      safetyCheck = true
      drafts.keys.forEach { emit("discard", ["id": $0]) }
      drafts.removeAll()
      emit("event", ["name": "computer.safety.started"])

    case "computer.safety.finished":
      safetyCheck = false
      emit("event", ["name": "computer.safety.finished"])

    case "computer.label.updated":
      let raw = event["title"] ?? event["label"] ?? event["text"]
      let str = ((raw as? Message)?["text"] as? String ?? (raw as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if !str.isEmpty { emit("activity", ["title": str, "active": true]) }

    case "computer.commands":
      handleBatch(event)

    case "error":
      appLog.error("SERVER \(text, privacy: .public)")
      let msg = ((event["error"] as? Message)?["message"] as? String) ?? (event["message"] as? String) ?? "服务返回错误。"
      emit("reply", ["text": msg])

    default:
      break
    }
  }

  /// A running task often has only the user's request; its title may not arrive until it is finished.
  private func track(_ task: Message) {
    guard let id = (task["id"] as? NSNumber)?.intValue else { return }
    let state = task["state"] as? String ?? "active", hidden = task["hidden"] as? Bool ?? false
    let title = task["title"] as? String ?? "", request = task["request"] as? String ?? ""
    // Task ids restart at 1 in every session, so history is keyed by creation time instead.
    let created = (task["created"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970
    store?.saveTask(id: Int(created * 1000), title: title.isEmpty ? request : title, state: state, hidden: hidden)
    if state == "active" && !hidden {
      taskID = id
      emit("activity", ["title": title.isEmpty ? request : title, "active": true])
    } else if id == taskID {
      taskID = nil
      emit("activity", ["title": title, "active": false])
    }
  }

  private func handleBatch(_ batch: Message) {
    guard active, let updates = batch["updates"] as? [Message] else { return }
    for update in updates {
      guard let op = update["op"] as? String, let id = update["command_id"] as? String else { continue }
      if op == "begin" || op == "delta" {
        if !safetyCheck { preview(update, op: op, id: id) }
        continue
      }
      drafts[id] = nil
      guard op == "ready", let command = update["command"] as? Message, let type = command["type"] as? String else {
        emit("discard", ["id": id])
        if op == "ready" { answer(id: id, status: "failed") }
        continue
      }
      appLog.notice("COMMAND \(id, privacy: .public) \(type, privacy: .public)")
      if SkydiveProtocol.terminalCommands.contains(type) {
        emit("event", ["name": type])
        answer(id: id, status: "succeeded")
        if type == "computer.hangup" { stop() }
        return
      }
      // The frame the assistant was looking at must still be known, otherwise its coordinates are out of date.
      let captured = (update["input_video_capture_ntp_ms"] as? NSNumber)?.uint64Value ?? 0
      guard !safetyCheck, peer?.frames.lookupCaptureMs(captured) != nil else {
        emit("discard", ["id": id])
        if !safetyCheck { answer(id: id, status: "skipped") }
        continue
      }
      emit("command", ["id": id, "command": command, "captured": Double(captured) / 1000 - SkydiveProtocol.ntpToUnixSeconds])
    }
  }

  /// Builds up an annotation as its points or text stream in.
  private func preview(_ update: Message, op: String, id: String) {
    var draft = drafts[id] ?? [:]
    if op == "begin" {
      draft = update["preview"] as? Message ?? [:]
      draft["type"] = update["command_type"] ?? draft["type"]
      guard InkCanvas.handles(draft["type"] as? String ?? "") else { return }
    } else if draft.isEmpty {
      return
    } else if let field = update["field"] as? String {
      if let text = update["append"] as? String { draft[field] = (draft[field] as? String ?? "") + text }
      if let points = update["append"] as? [Any] { draft[field] = (draft[field] as? [Any] ?? []) + points }
    }
    drafts[id] = draft
    emit("preview", ["id": id, "command": draft])
  }
}
