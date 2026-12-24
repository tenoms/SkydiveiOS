import AVFoundation
import Foundation
import SwiftUI

@MainActor final class Session: ObservableObject {
  @Published var auth: AuthCredentials? = AuthStore.load()
  @Published var status = "待机"
  @Published var response = ""
  @Published var active = false
  @Published var ready = false
  @Published var muted = false
  @Published var failure: String?
  @Published var confirmText: String?
  @Published var frameCount = 0
  @Published var rttMs: Double?
  @Published var logs: [String] = []
  @Published var quotaText: String?

  @AppStorage("controlEnabled") var controlEnabled = true
  @AppStorage("showOverlay") var showOverlay = true
  @AppStorage("speaksReplies") var speaksReplies = true {
    didSet { if !speaksReplies { speaker.stop() } }
  }
  @AppStorage("usesSiriVoice") var usesSiriVoice = true
  @AppStorage("videoFPS") var videoFPS = 4
  @AppStorage("reasoningEffort") var reasoningEffort = "medium"
  @AppStorage("instructions") var instructions = ""
  @AppStorage("persistHistory") var persistHistory = false

  private var client: SkydiveClient?
  private var capture: ScreenCapture?
  private var voice: VoiceInput?
  private var actions: PhoneActions?
  private var overlay: GlobalOverlay?
  private let keepAlive = AudioKeepAlive()
  private let speaker = Speaker()
  private var confirmID: String?
  private var taskTitle = ""
  private var noteTimer: Timer?
  private static let clock: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f
  }()

  func log(_ msg: String) {
    logs.insert("[\(Self.clock.string(from: Date()))] \(msg)", at: 0)
    if logs.count > 60 { logs.removeLast() }
  }

  /// Shows the same status in the app and on the floating pill. A timed note gives way to the resting status.
  private func show(_ text: String, _ color: UIColor = .systemCyan, for seconds: Double? = nil) {
    status = text
    overlay?.updateStatus(text, dotColor: color)
    noteTimer?.invalidate()
    noteTimer = seconds.map { Timer.scheduledTimer(withTimeInterval: $0, repeats: false) { [weak self] _ in
      DispatchQueue.main.async { self?.showResting() }
    } }
  }

  private func showResting() {
    guard ready else { return }
    if !taskTitle.isEmpty { show(taskTitle) }
    else if muted { show("麦克风已静音", .systemGray) }
    else { show("正在聆听") }
  }

  private func say(_ text: String) {
    guard speaksReplies else { return }
    speaker.usesSiri = usesSiriVoice
    speaker.onVoice = { [weak self] in self?.log("播报：\($0)") }
    speaker.say(text)
  }

  func previewVoice() {
    // Without a session the silent switch would mute it.
    if !active { try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers) }
    speaker.stop()
    say("你好，我会用这个声音把结果念给你听。")
  }

  func importAuth(_ raw: String) throws {
    let creds = try AuthStore.save(rawText: raw)
    auth = creds
    failure = nil
    log("已保存登录态 \(creds.maskedToken)")
    refreshQuota()
  }

  func clearAuth() {
    AuthStore.clear()
    auth = nil
    quotaText = nil
    log("已清除登录态")
  }

  func refreshQuota() {
    guard let creds = AuthStore.load() else { quotaText = nil; return }
    var req = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    req.setValue("Bearer \(creds.accessToken)", forHTTPHeaderField: "Authorization")
    if let aid = creds.accountID { req.setValue(aid, forHTTPHeaderField: "ChatGPT-Account-ID") }
    req.setValue("Codex Desktop", forHTTPHeaderField: "originator")
    req.setValue("chatgpt", forHTTPHeaderField: "OAI-App-Brand")
    req.setValue("1", forHTTPHeaderField: "x-openai-codex-pricing-chooser")
    URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
      guard let data, (resp as? HTTPURLResponse)?.statusCode == 200,
            let j = try? JSONSerialization.jsonObject(with: data) as? Message else { return }
      let rl = j["rate_limit"] as? Message ?? [:]
      let pw = rl["primary_window"] as? Message
      let used = (pw?["used_percent"] as? NSNumber)?.doubleValue
      let plan = (j["plan_type"] as? String ?? "").uppercased()
      DispatchQueue.main.async {
        if let used {
          let rem = max(0, min(100, Int((100 - used).rounded())))
          self?.quotaText = plan.isEmpty ? "可用 \(rem)%" : "\(plan) · 可用 \(rem)%"
        } else if !plan.isEmpty {
          self?.quotaText = plan
        }
      }
    }.resume()
  }

  func start() {
    guard !active else { return }
    guard auth != nil else { failure = "请先在「账号」中粘贴或导入 auth.json。"; return }
    SVLoadDeviceSPI()
    let screen = PhoneScreen(maxLongEdge: 960)
    let c = SkydiveClient()
    client = c
    active = true
    ready = false
    muted = false
    failure = nil
    response = ""
    frameCount = 0
    rttMs = nil
    taskTitle = ""
    log("启动语音会话 \(screen.videoWidth)x\(screen.videoHeight) control=\(controlEnabled)")

    overlay = showOverlay ? GlobalOverlay(screen: screen) : nil
    show("正在连接…", .systemYellow)

    let act = PhoneActions(screen: screen, control: controlEnabled, overlay: overlay)
    act.onInterruption = { [weak self] in
      guard let self else { return }
      self.speaker.stop()  // touching the screen also cuts the assistant short
      guard !self.taskTitle.isEmpty else { return }
      self.show("已让你先操作", .systemOrange, for: 2)
    }
    actions = act

    c.onEvent = { [weak self, weak c] msg in
      guard let self, let c, self.client === c else { return }
      self.handle(msg)
    }
    c.onEnd = { [weak self, weak c] _ in
      guard let self, let c, self.client === c else { return }
      self.stop()
    }

    AVAudioSession.sharedInstance().requestRecordPermission { [weak self] ok in
      DispatchQueue.main.async {
        guard let self, self.client === c else { return }
        guard ok else {
          self.stop(error: "麦克风未授权，请在设置中允许 Skydive 访问麦克风。")
          return
        }
        self.launchPipeline(client: c, screen: screen)
      }
    }
  }

  private func launchPipeline(client c: SkydiveClient, screen: PhoneScreen) {
    let cap = ScreenCapture(screen: screen, fps: videoFPS) { [weak c] pb in
      c?.pixelBuffer(pb)
    }
    capture = cap
    cap.start()

    do {
      try c.launch(screen: screen, control: controlEnabled,
                   instructions: instructions, reasoningEffort: reasoningEffort,
                   persistHistory: persistHistory, speaksReplies: speaksReplies)
    } catch {
      stop(error: (error as? AppError)?.text ?? error.localizedDescription)
    }
  }

  func toggleMic() {
    guard active, ready else { return }
    muted ? startMic() : stopMic()
  }

  private func stopMic() {
    voice?.stop()
    voice = nil
    muted = true
    client?.setMuted(true)
    keepAlive.activatePlaybackOnly()
    showResting()
  }

  private func startMic() {
    do {
      try keepAlive.activatePlayAndRecord()
      let v = VoiceInput()
      try v.start { [weak self, weak v] data in
        DispatchQueue.main.async {
          guard let self, let v, self.voice === v, !self.speaker.isEchoing else { return }
          self.client?.audio(data)
        }
      }
      voice = v
      muted = false
      client?.setMuted(false)
      showResting()
    } catch {
      log("麦克风启动失败：\(error.localizedDescription)")
      stopMic()
    }
  }

  func decide(_ allow: Bool) {
    guard let id = confirmID else { return }
    confirmID = nil
    confirmText = nil
    client?.answer(id: id, status: allow ? "succeeded" : "failed")
    allow ? showResting() : stop()
  }

  func clearAnnotations() { overlay?.clearAnnotations() }

  func stop(error: String? = nil) {
    let wasActive = active, wasReady = ready
    speaker.stop()
    voice?.stop(); voice = nil
    capture?.stop(); capture = nil
    actions?.stop(); actions = nil
    client?.stop(); client = nil
    overlay?.hide(); overlay = nil
    keepAlive.deactivate()
    active = false
    ready = false
    muted = false
    confirmID = nil
    confirmText = nil
    noteTimer?.invalidate()
    status = error == nil ? "已停止" : "连接出错"
    if let error {
      failure = error
      log("错误：\(error)")
      if wasReady { say(error) }  // the user may well be looking at another app
    } else if wasActive {
      log("会话已结束")
      refreshQuota()
    }
  }

  private func handle(_ msg: Message) {
    let id = msg["id"] as? String ?? "", command = msg["command"] as? Message ?? [:]
    switch msg["kind"] as? String {
    case "event":
      switch msg["name"] as? String {
      case "offer.sent": show("建立会话…", .systemYellow)
      case "channel.open": show("数据通道已开", .systemYellow)
      case "computer.safety.started": show("安全检查", .systemOrange)
      case "computer.safety.finished", "computer.stop": if noteTimer?.isValid != true { showResting() }
      case "computer.hangup": stop()
      default: break
      }

    case "connected":
      ready = true
      log("WebRTC 已连接")
      startMic()

    case "connection":
      rttMs = msg["rtt_ms"] as? Double ?? rttMs
      frameCount = msg["frames"] as? Int ?? frameCount

    case "activity":
      let title = msg["title"] as? String ?? ""
      if msg["active"] as? Bool == true {
        guard title != taskTitle else { return }
        taskTitle = title
        log("任务：\(title)")
        showResting()
      } else {
        if title != taskTitle { say(title) }  // a new title at the end states the outcome
        taskTitle = ""
        log("任务结束：\(title.isEmpty ? "已完成" : title)")
        show(title.isEmpty ? "已完成" : title, .systemGreen, for: 3)
      }

    case "reply":
      response = msg["text"] as? String ?? ""
      log("回复：\(response)")

    case "preview": _ = overlay?.annotate(command, id: id, preview: true)
    case "discard": overlay?.discardDraft(id)
    case "command": run(command, id: id, captured: msg["captured"] as? Double ?? 0)
    case "error": stop(error: msg["text"] as? String ?? "连接错误")
    default: break
    }
  }

  private func run(_ command: Message, id: String, captured: Double) {
    let name = command["type"] as? String ?? ""
    if InkCanvas.handles(name) {
      let text = command["text"] as? String ?? ""
      let ok = overlay?.annotate(command, id: id) ?? (speaksReplies && !text.isEmpty)
      if !text.isEmpty {
        response = text
        log("标注文字：\(text)")
        if ok { say(text) }
      }
      client?.answer(id: id, status: ok ? "succeeded" : "failed", held: actions?.heldModifiers ?? [])
    } else if name == "computer.confirm" {
      confirmID = id
      confirmText = (command["message"] ?? command["question"] ?? command["text"]) as? String ?? "确认继续执行此操作？"
      show("等待确认", .systemOrange)
      say("需要你确认。\(confirmText ?? "")")
    } else if name == "computer.confirm.cancel" {
      confirmID = nil
      confirmText = nil
      client?.answer(id: id, status: "succeeded")
      showResting()
    } else if let actions {
      let outcome = actions.execute(command, captured: captured)
      log(outcome == .stale ? "用户接手，已跳过 \(name)" : "动作 \(name) => \(outcome == .done ? "OK" : "SKIP")")
      // Report back once the gesture has really finished playing.
      let held = actions.heldModifiers
      DispatchQueue.main.asyncAfter(deadline: .now() + actions.remaining) { [weak client] in
        client?.answer(id: id, status: outcome.rawValue, held: held)
      }
    }
  }
}
