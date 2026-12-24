import UIKit

/// One connection to the assistant, from the offer until either side hangs up.
@MainActor final class Call {
  let overlay: Overlay?
  private unowned let session: Session
  private let screen = PhoneScreen(), peer: Peer, capture: ScreenCapture, actions: PhoneActions, microphone = Microphone(), history: History?
  private var work: Task<Void, Never>?, note: Timer?
  private var accepted = false, checking = false, revision = 0  // checking: the service is looking into what we are doing
  private var drafts = [String: Message](), taskID: Int?, task = ""

  init(_ session: Session, _ account: Account) throws {
    self.session = session
    peer = try Peer()
    capture = ScreenCapture(size: screen.video)
    overlay = session.showOverlay ? Overlay(screen) : nil
    actions = PhoneActions(video: screen.video, enabled: session.controlEnabled)
    history = session.persistHistory ? History() : nil
    session.log("启动语音会话 \(Int(screen.video.width))x\(Int(screen.video.height)) control=\(session.controlEnabled)")
    show("正在连接…", .systemYellow)

    actions.onTouch = { [weak overlay] in overlay?.ripple(at: $0, $1) }
    actions.onInterruption = { [weak self] in
      self?.session.speaker.stop()  // touching the screen also cuts the assistant short
      if self?.task.isEmpty == false { self?.show("已让你先操作", .systemOrange, for: 2) }
    }
    peer.onEvent = { [weak self] event in
      switch event {
      case .opened: self?.show("数据通道已开", .systemYellow)
      case .closed: self?.session.stop()
      case .message(let text): self?.receive(Message(json: Data(text.utf8)) ?? [:])
      }
    }
    work = Task { [weak self] in
      do { try await self?.connect(account) } catch { if !Task.isCancelled { self?.session.stop(error: error.localizedDescription) } }
    }
  }

  func close() {
    if accepted { send("session.close") }
    work?.cancel()
    note?.invalidate()
    microphone.stop()
    capture.stop()
    actions.stop()
    peer.close()
    overlay?.hide()
  }

  private func connect(_ account: Account) async throws {
    guard await Microphone.isAllowed() else { throw issue("麦克风未授权，请在设置中允许 Skydive 访问麦克风。") }
    guard let offer = try? await peer.offer() else { throw issue("无法生成 WebRTC offer。") }
    try Task.checkCancellation()
    show("建立会话…", .systemYellow)
    let answer = try await Service.answer(to: offer, account, screen, session)
    do { try await peer.accept(answer) } catch { throw issue("无法应用服务端 WebRTC 应答。") }
    try Task.checkCancellation()
    capture.start(fps: session.videoFPS) { [peer] in peer.show($0) }

    // From here on, keep the figures in the app current, and notice when the picture stops.
    var last = (sent: 0, encoded: 0), stalled = 0
    for tick in 1... {
      try await Task.sleep(nanoseconds: 3_000_000_000)
      let now = (sent: capture.count, encoded: peer.clock.count)
      if peer.isLost { throw issue("实时连接已断开。") }
      if tick == 9, now.sent == 0 { throw issue("未采集到屏幕画面。") }
      if now.encoded > last.encoded { stalled = 0 } else if now.sent > last.sent + 2 { stalled += 1 }
      if stalled == 2 { (peer.clock.needsRestart, stalled) = (true, 0) }
      (last, session.frameCount) = (now, now.encoded)
      if let delay = await peer.roundTrip() { session.rttMs = delay }
    }
  }

  private func send(_ type: String, _ fields: Message = [:]) {
    peer.send(fields.merging(["type": type, "event_id": UUID().uuidString.lowercased()]) { $1 }.json)
  }

  private func answer(_ id: String, _ outcome: PhoneActions.Outcome, held: [String] = []) {
    var result = ["command_id": id, "status": outcome.rawValue]
    if outcome != .done { result["code"] = outcome == .stale ? "stale_context" : "invalid_command" }
    send("computer.command.results", ["results": [result], "held_modifiers": held])
  }

  /// Shows the same status in the app and on the floating pill. A timed note gives way to the resting status.
  private func show(_ text: String, _ color: UIColor = .systemCyan, for seconds: Double? = nil) {
    session.status = text
    overlay?.show(text, color)
    note?.invalidate()
    note = seconds.map { .scheduledTimer(withTimeInterval: $0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.rest() } } }
  }

  private func rest() {
    guard session.ready else { return }
    if !task.isEmpty { show(task) } else if session.muted { show("麦克风已静音", .systemGray) } else { show("正在聆听") }
  }

  private func begin(_ title: String) {
    guard title != task else { return }
    task = title
    session.log("任务：\(title)")
    rest()
  }

  func setMuted(_ muted: Bool) {
    guard session.ready else { return }
    do {
      if muted { microphone.mute() } else {
        try microphone.start { [weak self] data in
          DispatchQueue.main.async { if let self, !self.session.muted, !self.session.speaker.isEchoing { self.peer.voice.push(data) } }
        }
      }
      session.muted = muted
      if muted { peer.voice.clear() }
      rest()
    } catch {
      session.log("麦克风启动失败：\(error.localizedDescription)")
      setMuted(true)
    }
  }

  func decide(_ allow: Bool) {
    guard let id = session.question?.id else { return }
    session.question = nil
    answer(id, allow ? .done : .invalid)
    allow ? rest() : session.stop()
  }

  private func receive(_ event: Message) {
    switch event.text("type") {
    case "session.created":
      (accepted, session.ready) = (true, true)
      session.log("WebRTC 已连接")
      setMuted(false)
    case "memory.update":
      guard let update = event["update"] as? Message, !update.text("update_id").isEmpty else { return }
      (update["upsert_tasks"] as? [Message])?.forEach(track)
      if let base = update["base_revision"] as? Int { revision = max(revision, base + 1) }
      send("memory.updated", ["update_id": update.text("update_id"), "outcome": "committed", "revision": revision])
    case "memory.history.request":
      let page: Message = ["origin_revision": event["origin_revision"] as? Int ?? 0, "page_index": event["page_index"] as? Int ?? 0]
      send("memory.history.page", page.merging(["chunk_index": 0, "chunk_count": 1, "data": ""]) { $1 })
    case "memory.attachment.request":
      guard let transfer = event["transfer_id"] as? String, let attachment = event["attachment_id"] as? String else { return }
      send("memory.attachment.unavailable", ["transfer_id": transfer, "attachment_id": attachment])
    case "computer.safety.started":
      drafts.keys.forEach { overlay?.ink.discardDraft($0) }
      (checking, drafts) = (true, [:])
      show("安全检查", .systemOrange)
    case "computer.safety.finished":
      checking = false
      if note?.isValid != true { rest() }
    case "computer.label.updated":
      let title = event["title"] ?? event["label"] ?? event["text"], text = ((title as? Message)?.text("text") ?? title as? String ?? "").trimmed
      if !text.isEmpty { begin(text) }
    case "computer.commands":
      if accepted { _ = (event["updates"] as? [Message])?.allSatisfy(handle) }
    case "error":
      session.response = (event["error"] as? Message)?["message"] as? String ?? event["message"] as? String ?? "服务返回错误。"
      session.log("回复：\(session.response)")
    default: break
    }
  }

  /// A running task often has only the user's request; its title may not arrive until it is finished.
  private func track(_ item: Message) {
    guard let id = item["id"] as? Int else { return }
    let title = item.text("title"), name = title.isEmpty ? item.text("request") : title
    let state = item["state"] as? String ?? "active", hidden = item["hidden"] as? Bool ?? false
    // Task ids restart at 1 in every session, so history is keyed by creation time instead.
    history?.save(id: Int((item.num("created") ?? Date().timeIntervalSince1970) * 1000), title: name, state: state, hidden: hidden)
    if state == "active", !hidden {
      taskID = id
      begin(name)
    } else if id == taskID {
      if title != task { session.say(title) }  // a new title at the end states the outcome
      (taskID, task) = (nil, "")
      let outcome = title.isEmpty ? "已完成" : title
      session.log("任务结束：\(outcome)")
      show(outcome, .systemGreen, for: 3)
    }
  }

  /// Takes one step of a command. False once the rest of the batch no longer matters.
  private func handle(_ update: Message) -> Bool {
    guard let step = update["op"] as? String, let id = update["command_id"] as? String else { return true }
    if step == "begin" || step == "delta" {
      if !checking { preview(update, id) }
      return true
    }
    drafts[id] = nil
    let command = update["command"] as? Message ?? [:], captured = (update["input_video_capture_ntp_ms"] as? NSNumber)?.uint64Value ?? 0
    switch command.kind {
    case "stop" where step == "ready", "hangup" where step == "ready":
      answer(id, .done)
      if command.kind == "hangup" { session.stop() } else if note?.isValid != true { rest() }
      return false
    // The frame the assistant was looking at must still be known, otherwise its coordinates are out of date.
    case let kind where step == "ready" && !kind.isEmpty && !checking && peer.clock.remembers(captured):
      run(command, id, captured: Double(captured) / 1000 - 2_208_988_800)
    case let kind:
      overlay?.ink.discardDraft(id)
      if step == "ready", kind.isEmpty || !checking { answer(id, kind.isEmpty ? .invalid : .stale) }
    }
    return true
  }

  /// Builds up an annotation as its points or text stream in.
  private func preview(_ update: Message, _ id: String) {
    var draft = drafts[id] ?? [:]
    if update.text("op") == "begin" {
      draft = update["preview"] as? Message ?? [:]
      draft["type"] = update["command_type"] ?? draft["type"]
    } else if let field = update["field"] as? String {
      if let text = update["append"] as? String { draft[field] = draft.text(field) + text }
      if let points = update["append"] as? [Any] { draft[field] = (draft[field] as? [Any] ?? []) + points }
    }
    guard InkCanvas.commands.contains(draft.kind) else { return }
    drafts[id] = draft
    _ = overlay?.ink.apply(draft, id: id, preview: true)
  }

  private func run(_ command: Message, _ id: String, captured: TimeInterval) {
    switch command.kind {
    case let kind where InkCanvas.commands.contains(kind):
      let text = command.text("text"), done = overlay?.ink.apply(command, id: id) ?? (session.speaksReplies && !text.isEmpty)
      if !text.isEmpty {
        session.response = text
        session.log("标注文字：\(text)")
        if done { session.say(text) }
      }
      answer(id, done ? .done : .invalid, held: actions.heldModifiers)
    case "confirm":
      let question = (command["message"] ?? command["question"] ?? command["text"]) as? String ?? "确认继续执行此操作？"
      session.question = (id, question)
      show("等待确认", .systemOrange)
      session.say("需要你确认。\(question)")
    case "confirm.cancel":
      session.question = nil
      answer(id, .done)
      rest()
    default:
      let outcome = actions.execute(command, captured: captured), held = actions.heldModifiers, name = command.text("type")
      session.log(outcome == .stale ? "用户接手，已跳过 \(name)" : "动作 \(name) => \(outcome == .done ? "OK" : "SKIP")")
      // Report back once the gesture has really finished playing.
      after(actions.remaining) { [weak self] in self?.answer(id, outcome, held: held) }
    }
  }
}
