import AVFoundation
import Foundation
import UIKit

@MainActor final class Session: ObservableObject {
  @Published var auth: AuthCredentials? = AuthStore.load()
  @Published var status = "待机"
  @Published var response = ""
  @Published var progress = Activity()
  @Published var active = false
  @Published var ready = false
  @Published var muted = false
  @Published var level = 0.0
  @Published var failure: String?
  @Published var confirmText: String?
  @Published var frameCount = 0
  @Published var rttMs: Double?
  @Published var connectionStatus = "normal"
  @Published var logs: [String] = []
  @Published var quotaText: String?

  @Published var controlEnabled: Bool = UserDefaults.standard.object(forKey: "controlEnabled") == nil ? true : UserDefaults.standard.bool(forKey: "controlEnabled") {
    didSet { UserDefaults.standard.set(controlEnabled, forKey: "controlEnabled") }
  }
  @Published var showOverlay: Bool = UserDefaults.standard.object(forKey: "showOverlay") == nil ? true : UserDefaults.standard.bool(forKey: "showOverlay") {
    didSet { UserDefaults.standard.set(showOverlay, forKey: "showOverlay") }
  }
  @Published var videoFPS: Int = max(1, min(15, UserDefaults.standard.object(forKey: "videoFPS") as? Int ?? 4)) {
    didSet { UserDefaults.standard.set(videoFPS, forKey: "videoFPS") }
  }
  @Published var reasoningEffort: String = UserDefaults.standard.string(forKey: "reasoningEffort") ?? "medium" {
    didSet { UserDefaults.standard.set(reasoningEffort, forKey: "reasoningEffort") }
  }
  @Published var instructions: String = UserDefaults.standard.string(forKey: "instructions") ?? "" {
    didSet { UserDefaults.standard.set(instructions, forKey: "instructions") }
  }
  @Published var persistHistory: Bool = UserDefaults.standard.bool(forKey: "persistHistory") {
    didSet { UserDefaults.standard.set(persistHistory, forKey: "persistHistory") }
  }

  private var client: SkydiveClient?
  private var capture: ScreenCapture?
  private var voice: VoiceInput?
  private var actions: PhoneActions?
  private var overlay: GlobalOverlay?
  private let keepAlive = AudioKeepAlive()
  private var confirmID: String?

  func log(_ msg: String) {
    let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
    logs.insert("[\(f.string(from: Date()))] \(msg)", at: 0)
    if logs.count > 60 { logs.removeLast() }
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
    progress = Activity()
    status = "正在连接…"
    log("启动语音会话 \(screen.videoWidth)x\(screen.videoHeight) control=\(controlEnabled)")

    let ov = showOverlay ? GlobalOverlay(screen: screen) : nil
    ov?.show()
    ov?.updateStatus("正在连接…", dotColor: .systemYellow)
    overlay = ov

    let act = PhoneActions(screen: screen, control: controlEnabled, overlay: ov)
    act.onInterruption = { [weak self] in
      self?.status = "已让你先操作"
      self?.overlay?.updateStatus("已让你先操作", dotColor: .systemOrange)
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
                   persistHistory: persistHistory)
    } catch {
      stop(error: (error as? AppError)?.text ?? error.localizedDescription)
    }
  }

  func toggleMic() {
    guard active, ready else { return }
    if muted {
      startMic()
    } else {
      voice?.stop()
      voice = nil
      muted = true
      level = 0
      client?.setMuted(true)
      keepAlive.activatePlaybackOnly()
      status = "麦克风已静音"
      overlay?.updateStatus("麦克风已静音", dotColor: .systemGray)
    }
  }

  private func startMic() {
    do {
      try keepAlive.activatePlayAndRecord()
      let v = VoiceInput()
      var lastMicLog = 0.0
      try v.start { [weak self, weak v] data, power in
        DispatchQueue.main.async {
          guard let self, let v, self.voice === v else { return }
          self.client?.audio(data, level: power)
          self.level = max(power, self.level * 0.85)
          let now = ProcessInfo.processInfo.systemUptime
          if now - lastMicLog > 3.0 {
            lastMicLog = now
            self.log(String(format: "麦克风运行中 level=%.2f", power))
          }
        }
      }
      voice = v
      muted = false
      client?.setMuted(false)
      status = "正在聆听"
      overlay?.updateStatus("正在聆听", dotColor: .systemCyan)
    } catch {
      muted = true
      log("麦克风启动失败：\(error.localizedDescription)")
    }
  }

  func decide(_ allow: Bool) {
    guard let id = confirmID else { return }
    confirmID = nil
    confirmText = nil
    client?.answer(id: id, status: allow ? "succeeded" : "failed")
    if !allow { stop() }
  }

  func clearAnnotations() { overlay?.clearAnnotations() }

  func stop(error: String? = nil) {
    let wasActive = active
    voice?.stop(); voice = nil
    capture?.stop(); capture = nil
    actions?.stop(); actions = nil
    client?.stop(); client = nil
    overlay?.hide(); overlay = nil
    keepAlive.deactivate()
    active = false
    ready = false
    muted = false
    level = 0
    confirmID = nil
    confirmText = nil
    status = error == nil ? "已停止" : "连接出错"
    if let error {
      failure = error
      log("错误：\(error)")
    } else if wasActive {
      log("会话已结束")
      refreshQuota()
    }
  }

  private func handle(_ msg: Message) {
    switch msg["kind"] as? String {
    case "event":
      switch msg["name"] as? String {
      case "offer.sent": status = "建立会话…"
      case "channel.open": status = "数据通道已开"
      case "computer.safety.started":
        status = "安全检查"
        overlay?.updateStatus("安全检查", dotColor: .systemOrange)
      case "computer.safety.finished", "computer.stop":
        status = muted ? "处理中" : "正在聆听"
        overlay?.updateStatus(status, dotColor: .systemCyan)
      case "computer.hangup":
        stop()
      default: break
      }

    case "connected":
      ready = true
      log("WebRTC 已连接")
      startMic()

    case "connection":
      if let s = msg["status"] as? String { connectionStatus = s }
      if let r = msg["rtt_ms"] as? Double { rttMs = r }
      if let f = msg["frames"] as? Int { frameCount = f }

    case "activity":
      let title = msg["title"] as? String ?? ""
      let working = msg["active"] as? Bool ?? !title.isEmpty
      if working { actions?.beginTask() }
      progress.update(title, active: working)
      if !title.isEmpty {
        status = title
        overlay?.updateStatus(title, dotColor: .systemCyan)
        log("任务：\(title)")
      }

    case "reply":
      if let txt = msg["text"] as? String {
        response = txt
        log("回复：\(txt)")
      }

    case "submitted":
      status = muted ? "正在处理" : "正在聆听"

    case "preview":
      if let id = msg["id"] as? String, let cmd = msg["command"] as? Message {
        _ = overlay?.applyAnnotation(cmd, id: id, preview: true)
      }

    case "discard":
      if let id = msg["id"] as? String { overlay?.discardAnnotation(id) }

    case "command":
      guard let id = msg["id"] as? String, let cmd = msg["command"] as? Message else { return }
      let name = cmd["type"] as? String ?? ""
      if name == "computer.annotations.clear" {
        overlay?.clearAnnotations()
        client?.answer(id: id, status: "succeeded")
        return
      }
      if name == "computer.sleep" || name == "computer.wait" {
        client?.answer(id: id, status: "succeeded")
        return
      }
      if name.hasPrefix("computer.ink") || ["computer.label", "computer.box", "computer.line", "computer.rect", "computer.circle", "computer.arrow", "computer.arc", "computer.polyline", "computer.platter", "computer.fill"].contains(name) {
        if let text = cmd["text"] as? String, !text.isEmpty {
          response = text
          log("标注文字：\(text)")
        }
        let ok = overlay?.applyAnnotation(cmd, id: id, preview: false) ?? false
        client?.answer(id: id, status: ok ? "succeeded" : "failed", code: ok ? nil : "invalid_command")
        if ok { progress.observe(cmd) }
        return
      }
      if name == "computer.confirm" {
        confirmID = id
        confirmText = (cmd["message"] ?? cmd["question"] ?? cmd["text"]) as? String ?? "确认继续执行此操作？"
        overlay?.updateStatus("等待确认", dotColor: .systemOrange)
        return
      }
      if name == "computer.confirm.cancel" {
        confirmID = nil; confirmText = nil
        client?.answer(id: id, status: "succeeded")
        return
      }
      let ok = actions?.execute(cmd, captured: (msg["captured"] as? Double) ?? Date().timeIntervalSince1970) ?? false
      if !ok && actions?.interrupted == true {
        client?.answer(id: id, status: "skipped", code: "stale_context")
        log("用户接手，已跳过 \(name)")
      } else {
        client?.answer(id: id, status: ok ? "succeeded" : "failed", code: ok ? nil : "invalid_command")
        if ok { progress.observe(cmd) }
        log("动作 \(name) => \(ok ? "OK" : "SKIP")")
      }

    case "error":
      stop(error: msg["text"] as? String ?? "连接错误")

    default: break
    }
  }
}
