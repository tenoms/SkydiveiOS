import UIKit

/// The user's time with the assistant, until either side hangs up. Every second on the line counts against the allowance, whatever is said or shown. So the line is
/// only open while the assistant is needed. In between it dozes: the phone listens by itself, and calls again as soon as somebody speaks.
@MainActor final class Call {
  let overlay: Overlay?
  private unowned let session: Session
  private let account: Account, clock = FrameClock(), capture: ScreenCapture, actions: PhoneActions, microphone = Microphone()
  private var peer: Peer, calls = 0, isDozing = false, needed = Date()  // when the assistant was last of use
  private var isUsersTurn = false, isAddressed = false  // the assistant cannot go on without them, and has been asked for something at all
  private var isBusy: Bool { !task.isEmpty && !isUsersTurn }
  private var screen = PhoneScreen() {
    didSet {
      actions.screen = screen
      overlay?.screen = screen
      session.log("画面转为 \(Int(screen.video.width))x\(Int(screen.video.height))")
    }
  }
  private var work: Task<Void, Never>?, note: Timer?, watch: Timer?
  private var accepted = false, checking = false, revision = 0  // checking: the service is looking into what we are doing
  private var opensApp = false  // the name of the app comes next
  private var drafts = [String: Message](), taskID: Int?, task = "", health = Peer.Health(), strangers = Set<String>()

  init(_ session: Session, _ account: Account) throws {
    (self.session, self.account) = (session, account)
    peer = try Peer(clock)
    capture = ScreenCapture(screen)
    overlay = session.showOverlay ? Overlay(screen) : nil
    actions = PhoneActions(screen, enabled: session.controlEnabled, speed: session.fingerSpeed)
    session.log("启动语音会话 \(Int(screen.video.width))x\(Int(screen.video.height)) control=\(session.controlEnabled)")
    show("正在连接…", .systemYellow)

    actions.onHand = { [weak overlay] in overlay?.follow($0, at: $1) }
    actions.onInterruption = { [weak self] in
      self?.session.speaker.stop()  // touching the screen also cuts the assistant short
      self?.capture.look(in: 0, forChange: false)
      guard let self, !self.task.isEmpty else { return }
      self.show("已让你先操作", .systemOrange, for: 2)
      guard self.session.dive?.entries.last?.kind != .takeover else { return }
      self.session.note(.init(kind: .takeover, text: "你接手了操作"))
      self.session.pulse(.tick)
    }
    capture.onTurn = { [weak self, clock] screen in
      clock.forget()  // a command for an earlier picture would miss
      DispatchQueue.main.async { self?.screen = screen }
    }
    session.ear.onChange = { [weak self] in self?.heed() }
    dial()
  }

  private func dial() {
    (revision, calls) = (0, calls + 1)
    session.meter(isRunning: true)
    peer.onEvent = { [weak self] event in
      switch event {
      case .opened: self?.show("数据通道已开", .systemYellow)
      case .closed: self?.session.stop(error: self?.accepted == true ? nil : "OpenAI 断开了连接。")
      case .message(let text): self?.receive(Message(json: Data(text.utf8)) ?? [:])
      }
    }
    work = Task { [weak self] in
      do { try await self?.connect() } catch { if !Task.isCancelled { self?.session.stop(error: error.localizedDescription) } }
    }
  }

  func close() {
    leaveLine()
    note?.invalidate()
    watch?.invalidate()
    session.ear.onChange = {}
    session.ear.close()
    microphone.stop()
    actions.stop()
    overlay?.hide()
  }

  private func leaveLine() {
    if accepted { send("session.close") }
    (accepted, session.rttMs) = (false, nil)
    session.meter(isRunning: false)
    work?.cancel()
    capture.stop()
    peer.close()
  }

  private func doze() {
    guard let next = try? Peer(clock) else { return }
    leaveLine()
    (peer, isDozing, isUsersTurn, taskID, task) = (next, true, false, nil, "")  // the next one already keeps the last second of what is said
    session.log("待命，已挂断")
    rest()
  }

  private func wake() {
    isDozing = false
    session.log("听到说话，重新接通")
    peer.voice.hold()
    dial()
  }

  private func connect() async throws {
    guard await Microphone.isAllowed() else { throw issue("麦克风未授权，请在设置中允许 Skydive 访问麦克风。") }
    if !session.ready {
      peer.voice.hold()  // nobody has to wait for the line before they speak
      Task { setMuted(false) }
    }
    after(25) { [weak self, peer] in if let self, !self.accepted, self.peer === peer, self.session.call === self { self.session.stop(error: "OpenAI 没有回应，请再试一次。") } }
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
      let now = (sent: capture.count, encoded: clock.count)
      if peer.isLost { throw issue("实时连接已断开。") }
      if tick == 9, now.sent == 0 { throw issue("未采集到屏幕画面。") }
      if now.encoded > last.encoded { stalled = 0 } else if now.sent > last.sent + 2 { stalled += 1 }
      if stalled == 2 { (clock.needsRestart, stalled) = (true, 0) }
      last = now
      health = await peer.health()
      if let delay = health.delay { session.rttMs = delay }
    }
  }

  private func send(_ type: String, _ fields: Message = [:]) {
    peer.send(fields.merging(["type": type, "event_id": UUID().uuidString.lowercased()]) { $1 }.json)
  }

  private func answer(_ id: String, _ outcome: PhoneActions.Outcome) {
    var result = ["command_id": id, "status": outcome.rawValue]
    if outcome != .done { result["code"] = outcome == .stale ? "stale_context" : "invalid_command" }
    send("computer.command.results", ["results": [result], "held_modifiers": actions.held])
  }

  /// Shows the same status in the app and above other apps. A timed note gives way to the resting status.
  private func show(_ text: String, _ color: UIColor, _ details: String? = nil, for seconds: Double? = nil, isWorking: Bool = false, isQuiet: Bool = false) {
    session.status = text
    overlay?.status.show(Status(text: text, color: color, details: details, isWorking: isWorking || color == .systemYellow, isQuiet: isQuiet))
    note?.invalidate()
    note = seconds.map { .scheduledTimer(withTimeInterval: $0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.rest() } } }
  }

  private func rest() {
    guard session.ready else { return }
    // Somebody who speaks wants to know that they are heard, even while something else is going on.
    let ear = session.ear.state, isBusy = isBusy && ear != .hearing && ear != .deaf
    show(isBusy ? task : isDozing && ear == .listening ? "待命中，说话就接通" : ear.text, ear.needsAttention ? .systemOrange : ear == .hearing ? .white : ear == .closed || isDozing ? .systemGray : .systemCyan,
         isWorking: isBusy || ear == .waiting, isQuiet: !isBusy && !ear.needsAttention)
  }

  /// The user's voice has met with something new.
  private func heed() {
    let ear = session.ear
    if ear.state.needsAttention {
      session.log("\(ear.state.text)：\(ear.report)，已发出 \(health.packets) 个语音包，服务端\(health.isConfirmed ? "已" : "未")确认收到")
    }
    if !checking, session.question == nil, note?.isValid != true { rest() }
  }

  private func begin(_ title: String) {
    guard title != task else { return }
    task = title
    session.log("任务：\(title)")
    if session.dive?.entries.contains(where: { $0.text == title }) == false { session.note(.init(kind: .stage, text: title)) }
    rest()
  }

  private func attend() {
    let ear = session.ear
    ear.check(isBusy: isBusy)
    if ear.state == .deaf { try? openMicrophone() }  // until whatever took it lets go
    if isBusy || checking || session.question != nil || session.speaker.isSpeaking || ear.state == .hearing || ear.state == .waiting { needed = Date() }
    if accepted, -needed.timeIntervalSinceNow >= min(max(session.patience, Session.patiences.lowerBound), Session.patiences.upperBound) { doze() }
  }

  private func openMicrophone() throws {
    try microphone.start { [weak self] data in
      DispatchQueue.main.async {
        guard let self else { return }
        if let voice = self.session.ear.listen(to: data, isEchoing: self.session.speaker.isEchoing) { self.peer.voice.push(voice) }
        if self.session.ear.isSpoken {
          self.isAddressed = true
          if self.isDozing { self.wake() }
        }
        self.overlay?.status.hear(self.session.ear.loudness)
      }
    }
  }

  func setMuted(_ muted: Bool) {
    guard session.active else { return }
    do {
      muted ? microphone.mute() : try openMicrophone()
      session.muted = muted
      if muted { peer.voice.clear() }
      muted ? session.ear.close() : session.ear.open()
      rest()
    } catch {
      session.log("麦克风启动失败：\(error.localizedDescription)")
      setMuted(true)
    }
  }

  func decide(_ allow: Bool) {
    guard let question = session.question else { return }
    session.question = nil
    session.note(.init(kind: .reply, text: question.text))
    session.note(.init(kind: .decision, text: allow ? "允许" : "拒绝"))
    answer(question.id, allow ? .done : .invalid)
    allow ? rest() : session.stop()
  }

  private func receive(_ event: Message) {
    let type = event.text("type")
    // Only this is an answer. The assistant also thinks aloud once a second, all the time.
    if type.hasPrefix("computer.") || ((event["update"] as? Message)?["upsert_tasks"] as? [Message])?.isEmpty == false { session.ear.answered() }
    switch type {
    case "session.created":
      (accepted, needed) = (true, Date())
      session.log("WebRTC 已连接")
      peer.voice.open()
      guard !session.ready else { return rest() }
      session.ready = true
      session.pulse(.thump)
      session.ear.state == .closed ? setMuted(false) : rest()
      watch = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.attend() } }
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
      let problem = (event["error"] as? Message)?["message"] as? String ?? event["message"] as? String ?? "服务返回错误。"
      session.note(.init(kind: .failure, text: problem))
      session.log("错误：\(problem)")
    default:
      if strangers.insert(type).inserted { session.log("未处理的消息：\(type)") }
    }
  }

  /// A running task often has only the user's request; its title may not arrive until it is finished.
  private func track(_ item: Message) {
    guard let id = item["id"] as? Int else { return }
    (needed, isAddressed) = (Date(), true)
    let title = item.text("title"), request = item.text("request")
    if !request.isEmpty, session.dive?.entries.contains(where: { $0.id == "request-\(calls)-\(id)" }) == false {
      session.note(.init(id: "request-\(calls)-\(id)", kind: .request, text: request))
    }
    if item["state"] as? String ?? "active" == "active", item["hidden"] as? Bool != true {
      taskID = id
      begin(title.isEmpty ? request : title)
    } else if id == taskID {
      if title != task { session.say(title) }  // a new title at the end states the outcome
      (taskID, task) = (nil, "")
      let outcome = title.isEmpty ? "已完成" : title
      session.note(.init(kind: .result, text: outcome))
      session.pulse(.thump)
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
    case let kind where step == "ready" && !kind.isEmpty && !checking && clock.remembers(captured):
      run(command, id, captured: Double(captured) / 1000 - 2_208_988_800)
    case let kind:
      opensApp = false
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
    guard isAddressed, InkCanvas.commands.contains(draft.kind) else { return }
    drafts[id] = draft
    _ = overlay?.ink.apply(draft, id: id, preview: true)
  }

  private func run(_ command: Message, _ id: String, captured: TimeInterval) {
    var command = command
    if opensApp, command.kind == "text" { command["type"] = "computer.open" }
    (opensApp, isUsersTurn) = (command.key == "open_app", command.key == "wait_for_user")
    let isGreeting = !isAddressed && InkCanvas.commands.contains(command.kind)  // nobody needs to hear that it is there to help
    if !isUsersTurn, !isGreeting { needed = Date() }
    switch command.kind {
    case _ where opensApp || isUsersTurn || isGreeting: answer(id, .done)
    case let kind where InkCanvas.commands.contains(kind):
      let text = command.text("text"), done = overlay?.ink.apply(command, id: id) ?? (session.speaksReplies && !text.isEmpty)
      if !text.isEmpty {
        session.note(.init(kind: .reply, text: text))
        session.log("标注文字：\(text)")
        if done { session.say(text) }
      } else if done {
        after(0.5) { [weak self] in self?.record(command) }  // once the drawing is on the screen too
      }
      answer(id, done ? .done : .invalid)
    case "confirm":
      // The assistant names what it is about to do, and where. It goes ahead by itself once it hears that the user agrees.
      let action = command.text("action"), question = action.isEmpty ? "确认继续执行此操作？" : "要让助手“\(action)”吗？"
      if let place = command["at"] as? Message { _ = actions.execute(place.merging(["type": "computer.move"]) { $1 }, captured: captured) }
      session.question = .init(id: id, text: question)
      show("等待确认", .systemOrange, "\(question)\n打开 Skydive 来决定")
      session.pulse(.alarm)
      session.say("需要你确认。\(question)")
    case "confirm.cancel":
      session.question = nil
      answer(id, .done)
      rest()
    default:
      let name = command.text("type"), outcome = actions.execute(command, captured: captured) { [weak self] in self?.answer(id, $0) }
      if outcome == .done { record(command) }
      session.log(outcome == .stale ? "用户接手，已跳过 \(name)" : "动作 \(name) => \(outcome == .done ? "OK" : "SKIP")")
    }
    capture.look(in: actions.remaining + 0.05, forChange: !["move", "hold", "sleep", "wait", "ink"].contains(command.kind))
  }

  /// Notes a step with the screen it was taken on. The strokes of one drawing count as a single step.
  private func record(_ command: Message) {
    guard let deed = command.deed else { return }
    var step = Dive.Entry(kind: .step, text: deed.text, symbol: deed.symbol)
    if deed.touches { step.touch = actions.pointer.map { CGPoint(x: $0.x / screen.video.width, y: $0.y / screen.video.height) } }
    if command.kind == "ink", let last = session.dive?.entries.last, last.text == step.text { step.id = last.id }
    session.note(step, picture: capture.latest)
  }
}
