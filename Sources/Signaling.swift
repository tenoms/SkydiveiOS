import CoreVideo
import Foundation
import os.log

private let skydiveLog = OSLog(subsystem: "io.github.tenoms.skydive-ios", category: "signaling")

enum SkydiveProtocol {
  static let signalingURL = URL(string: "https://chatgpt.com/realtime/sd")!
  static let stunURL = "stun:stun.l.google.com:19302"
  static let userAgent = "Skydive/1.0 (macOS) SkydiveEvents/1"
  static let maxContextBytes = 32_768
  static let maxMessageBytes = 64_000
  static let reasoningEfforts: Set<String> = ["none", "low", "medium", "high", "xhigh"]
  static let defaultSymbolicHotkeys = ["space_left", "space_right"]
  static let terminalCommands: Set<String> = ["computer.stop", "computer.hangup"]
  static let knownActions: Set<String> = [
    "computer.click", "computer.move", "computer.drag", "computer.scroll",
    "computer.text", "computer.press", "computer.hold", "computer.hotkey",
    "computer.symbolic_hotkey", "computer.sleep", "computer.wait", "computer.release",
    "computer.confirm", "computer.confirm.cancel", "computer.label",
    "computer.ink", "computer.box", "computer.line", "computer.rect",
    "computer.fill", "computer.polyline", "computer.platter", "computer.circle",
    "computer.arc", "computer.arrow", "computer.annotations.clear",
  ]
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
  private let store = HistoryStore()
  private var stopped = false
  private var active = false
  private var muted = false
  private var control = true
  private var hasVideoFrame = false
  private var remoteSDPApplied = false
  private var latestPixelBuffer: CVPixelBuffer?
  private let frameLock = NSLock()
  private var videoFramesPushed = 0
  private var lastTickPushed = 0
  private var lastTickEncoded = 0
  private var stallTicks = 0
  private var audioChunksPushed = 0
  private var peakMicLevel = 0.0
  private var memoryRevision = 0
  private var pendingInputID: String?
  private var safetyCheck: String?
  private var sessionID: String?
  private var drafts: [String: Message] = [:]
  private var beginPreviews: [String: Message] = [:]
  private var frameCheckTimer: Timer?
  private var rttTimer: Timer?
  private var rttBad = 0, rttGood = 0, rttStatus = "normal"
  private var instructions = ""
  private var reasoningEffort = "medium"
  private var screen = PhoneScreen()
  private var persistHistory = false

  func launch(screen: PhoneScreen, control: Bool, instructions: String,
              reasoningEffort: String, persistHistory: Bool) throws {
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
    self.muted = false
    self.instructions = instructions
    self.reasoningEffort = SkydiveProtocol.reasoningEfforts.contains(reasoningEffort) ? reasoningEffort : "medium"
    self.persistHistory = persistHistory
    self.stopped = false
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
    ctx += " Map actions to touch gestures: computer.click performs a tap (double tap if count=2, long press if button=right)."
    ctx += " computer.drag performs a finger swipe from start to end. computer.scroll swipes with a finger."
    ctx += " computer.text pastes Unicode/Chinese text via clipboard into the focused input field."
    ctx += " To return to the Home screen, swipe up from the bottom edge (x=\(w / 2), y=\(h - 10) to y=\(Int(Double(h) * 0.45))). Accessibility inspect is unavailable; rely on visual coordinates."
    if !control {
      ctx += " Read-only screen mode: guide the user using ink annotations and text labels only."
    }
    ctx += " Use concise Chinese task titles describing the current goal."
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
    if let dbg = try? JSONSerialization.data(withJSONObject: payload),
       let s = String(data: dbg, encoding: .utf8) {
      os_log("[SkydiveiOS] OFFER_SESSION=%{public}@", log: skydiveLog, type: .default, s)
    }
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
      self.sessionID = decoded.session.id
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
    hasVideoFrame = true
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

  func audio(_ pcm: Data, level: Double = 0.0) {
    guard !stopped, !muted else { return }
    audioChunksPushed += 1
    if level > peakMicLevel { peakMicLevel = level }
    peer?.pushAudioPCM(pcm)
  }

  func setMuted(_ value: Bool) {
    muted = value
    if muted { peer?.clearAudio() }
  }

  func answer(id: String, status: String, code: String? = nil) {
    let finalCode = (code?.isEmpty == false) ? code : (status == "succeeded" ? nil : (status == "skipped" ? "stale_context" : "invalid_command"))
    var entry: Message = ["command_id": id, "status": status]
    if let finalCode { entry["code"] = finalCode }
    os_log("[SkydiveiOS] CMD_RESULT id=%{public}@ status=%{public}@ code=%{public}@", log: skydiveLog, type: .default, id, status, finalCode ?? "nil")
    _ = sendEvent("computer.command.results", ["results": [entry], "held_modifiers": [String]()])
  }

  func clearHistory() {
    store?.clear()
  }

  func stop() {
    guard !stopped else { return }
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
      DispatchQueue.global(qos: .utility).async { p.close() }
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
        let enc = self.peer?.frames.count ?? 0
        os_log("[SkydiveiOS] FRAME_CHECK encoded=%ld pushed=%d hasVideo=%d", log: skydiveLog, type: .default, enc, self.videoFramesPushed, self.hasVideoFrame ? 1 : 0)
        if enc == 0 && !self.hasVideoFrame {
          self.fail("未采集到屏幕画面 (encoded=0, hasVideo=false)。")
        }
      }
      self.rttTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
        guard let self, !self.stopped, let peer = self.peer else { return }
        let pushedAudio = self.audioChunksPushed
        let pushedVideo = self.videoFramesPushed
        let encodedNow = peer.frames.count
        let peak = self.peakMicLevel
        self.peakMicLevel = 0.0
        os_log("[SkydiveiOS] TICK videoPushed=%d encoded=%ld audioChunks=%d peakMic=%.3f active=%d", log: skydiveLog, type: .default,
               pushedVideo, encodedNow, pushedAudio, peak, self.active ? 1 : 0)
        if pushedVideo > self.lastTickPushed + 2 && encodedNow == self.lastTickEncoded {
          self.stallTicks += 1
          if self.stallTicks >= 2 {
            self.stallTicks = 0
            os_log("[SkydiveiOS] ENC_STALL_RECOVER pushed=%d encoded=%ld", log: skydiveLog, type: .error, pushedVideo, encodedNow)
            peer.requestEncoderRecovery()
          }
        } else if encodedNow > self.lastTickEncoded {
          self.stallTicks = 0
        }
        self.lastTickPushed = pushedVideo
        self.lastTickEncoded = encodedNow
        peer.pollRTT { [weak self] rtt in
          guard let self, !self.stopped else { return }
          if let v = rtt?.doubleValue, v > 450 { self.rttBad += 1; self.rttGood = 0 }
          else { self.rttBad = 0; self.rttGood += 1 }
          self.rttStatus = self.rttBad >= 2 ? "slow" : (self.rttGood >= 2 ? "normal" : self.rttStatus)
          var payload: Message = ["status": self.rttStatus, "frames": peer.frames.count]
          if let rtt { payload["rtt_ms"] = rtt.doubleValue }
          self.emit("connection", payload)
        }
      }
    }
  }

  func webrtcDidCloseDataChannel() { if !stopped { stop() } }

  func webrtcDidChangeConnectionState(_ state: Int) {
    os_log("[SkydiveiOS] CONN_STATE=%ld", log: skydiveLog, type: .default, state)
    if state == 4 && !stopped { fail("实时连接已断开。") }
    else if state == 5 && !stopped { stop() }
  }

  func webrtcDidReceiveMessage(_ text: String) {
    guard !stopped, let data = text.data(using: .utf8),
          let event = try? JSONSerialization.jsonObject(with: data) as? Message,
          let kind = event["type"] as? String else { return }
    os_log("[SkydiveiOS] DC_RECV type=%{public}@ body=%{public}@", log: skydiveLog, type: .default, kind, String(text.prefix(800)))

    switch kind {
    case "session.created":
      os_log("[SkydiveiOS] SESSION_CREATED=%{public}@", log: skydiveLog, type: .default, String(text.prefix(400)))
      active = true
      if let sid = (event["session"] as? Message)?["id"] as? String ?? sessionID {
        emit("session_info", ["session_id": sid])
      }
      emit("connected")

    case "memory.update":
      if let update = event["update"] as? Message,
         let uid = update["update_id"] as? String, !uid.isEmpty {
        if let tasks = update["upsert_tasks"] as? [Message] {
          for t in tasks {
            if let tid = (t["id"] as? NSNumber)?.intValue {
              let title = t["title"] as? String ?? ""
              let state = t["state"] as? String ?? "active"
              let hidden = t["hidden"] as? Bool ?? false
              if persistHistory {
                store?.saveTask(id: tid, title: title, state: state, hidden: hidden)
              }
              if state == "active" && !hidden && !title.isEmpty {
                emit("activity", ["title": title, "active": true])
              }
            }
          }
        }
        if let rev = (update["base_revision"] as? NSNumber)?.intValue {
          memoryRevision = max(memoryRevision, rev + 1)
          if persistHistory { store?.setRevision(memoryRevision) }
        }
        let ok = sendEvent("memory.updated", [
          "update_id": uid,
          "outcome": "committed",
          "revision": memoryRevision,
        ])
        os_log("[SkydiveiOS] MEMORY_ACK uid=%{public}@ rev=%d ok=%d", log: skydiveLog, type: .default, uid, memoryRevision, ok ? 1 : 0)
      }

    case "memory.history.request":
      let rev = (event["origin_revision"] as? NSNumber)?.intValue ?? 0
      let page = (event["page_index"] as? NSNumber)?.intValue ?? 0
      _ = sendEvent("memory.history.page", [
        "origin_revision": rev,
        "page_index": page,
        "chunk_index": 0,
        "chunk_count": 1,
        "data": "",
      ])

    case "memory.attachment.request":
      if let tid = event["transfer_id"] as? String, let aid = event["attachment_id"] as? String {
        _ = sendEvent("memory.attachment.unavailable", [
          "transfer_id": tid,
          "attachment_id": aid,
        ])
      }

    case "computer.safety.started":
      safetyCheck = "check"
      emit("event", ["name": "computer.safety.started"])

    case "computer.safety.finished":
      safetyCheck = nil
      emit("event", ["name": "computer.safety.finished"])

    case "computer.label.updated":
      let raw = event["title"] ?? event["label"] ?? event["text"]
      let str = ((raw as? Message)?["text"] as? String ?? (raw as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if !str.isEmpty {
        emit("activity", ["title": str, "active": true])
        if persistHistory {
          let tid = (event["task_id"] as? NSNumber)?.intValue ?? Int(Date().timeIntervalSince1970)
          store?.saveTask(id: tid, title: str, state: "active", hidden: false)
        }
      }

    case "computer.tasks.updated", "tasks.updated":
      if let tasks = event["tasks"] as? [Message] {
        if let activeTask = tasks.first(where: { ($0["state"] as? String) == "active" && !($0["hidden"] as? Bool ?? false) }),
           let title = activeTask["title"] as? String, !title.isEmpty {
          emit("activity", ["title": title, "active": true])
        }
        if persistHistory {
          for t in tasks {
            if let tid = (t["id"] as? NSNumber)?.intValue {
              store?.saveTask(id: tid, title: t["title"] as? String ?? "", state: t["state"] as? String ?? "active", hidden: t["hidden"] as? Bool ?? false)
            }
          }
        }
      }

    case "computer.commands":
      handleBatch(event)

    case "response.output_text.done", "response.audio_transcript.done", "conversation.item.input_audio_transcription.completed":
      if let txt = event["text"] as? String ?? event["transcript"] as? String, !txt.isEmpty {
        emit("reply", ["text": txt])
      }

    case "error":
      os_log("[SkydiveiOS] SERVER_ERROR=%{public}@", log: skydiveLog, type: .error, text)
      let msg = ((event["error"] as? Message)?["message"] as? String) ?? (event["message"] as? String) ?? "服务返回错误。"
      emit("reply", ["text": msg])

    default:
      break
    }
  }

  private func handleBatch(_ batch: Message) {
    guard active, let updates = batch["updates"] as? [Message] else { return }
    let blocked = (pendingInputID != nil || safetyCheck != nil)
    for u in updates {
      guard let op = u["op"] as? String, let cid = u["command_id"] as? String else { continue }
      if op == "begin", let pv = u["preview"] as? Message {
        beginPreviews[cid] = pv
        if !blocked { handlePreview(u) }
      } else if op == "delta" {
        if !blocked { handlePreview(u) }
      } else if op == "cancelled" {
        handlePreview(u)
      } else if op == "ready" {
        handlePreview(u)
        let cmd = u["command"] as? Message
        let type = cmd?["type"] as? String ?? ""
        if SkydiveProtocol.terminalCommands.contains(type) {
          emit("event", ["name": type])
          answer(id: cid, status: "succeeded")
          if type == "computer.hangup" { stop() }
          return
        }
        if blocked { continue }
        let cap = (u["input_video_capture_ntp_ms"] as? NSNumber)?.uint64Value ?? 0
        guard let cmd else {
          answer(id: cid, status: "failed", code: "invalid_command")
          continue
        }
        guard cap > 0, peer?.frames.lookupCaptureMs(cap) != nil else {
          emit("event", ["name": "command.stale"])
          answer(id: cid, status: "skipped", code: "stale_context")
          continue
        }
        guard SkydiveProtocol.knownActions.contains(type) else {
          emit("event", ["name": "command.unmapped"])
          answer(id: cid, status: "failed", code: "invalid_command")
          continue
        }
        emit("command", ["id": cid, "command": cmd, "captured": Double(cap) / 1000.0])
      }
    }
    beginPreviews.removeAll()
  }

  private func handlePreview(_ u: Message) {
    guard let op = u["op"] as? String, let cid = u["command_id"] as? String else { return }
    if op == "begin" {
      let pv = beginPreviews[cid] ?? [:]
      let kind = (u["command_type"] as? String) ?? (pv["type"] as? String) ?? ""
      if kind == "computer.ink" || kind == "computer.label" {
        var d = pv; d["type"] = kind; drafts[cid] = d
      }
    }
    guard var draft = drafts[cid] else { return }
    if op == "ready" || op == "cancelled" {
      drafts.removeValue(forKey: cid)
      if op == "cancelled" || u["command"] == nil { emit("discard", ["id": cid]) }
      return
    }
    if op == "delta", let field = u["field"] as? String {
      if field == "text", let append = u["append"] as? String {
        draft["text"] = (draft["text"] as? String ?? "") + append
      } else if field == "points", let append = u["append"] as? [Any] {
        var pts = draft["points"] as? [Any] ?? []
        pts.append(contentsOf: append)
        draft["points"] = pts
      }
      drafts[cid] = draft
    }
    emit("preview", ["id": cid, "command": draft])
  }
}
