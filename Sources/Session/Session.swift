import AVFoundation
import SwiftUI

/// What the app shows and remembers. A `Call` does the work while the assistant is connected.
@MainActor final class Session: ObservableObject {
  @Published var auth = Account.load()
  @Published var status = "待机"
  @Published var response = ""
  @Published var active = false
  @Published var ready = false
  @Published var muted = false
  @Published var failure: String?
  @Published var question: (id: String, text: String)?  // the assistant asks before it goes on
  @Published var frameCount = 0
  @Published var rttMs: Double?
  @Published var logs = [String]()
  @Published var quotaText: String?

  @AppStorage("controlEnabled") var controlEnabled = true
  @AppStorage("showOverlay") var showOverlay = true
  @AppStorage("speaksReplies") var speaksReplies = true { didSet { if !speaksReplies { speaker.stop() } } }
  @AppStorage("usesSiriVoice") var usesSiriVoice = true
  @AppStorage("videoFPS") var videoFPS = 4
  @AppStorage("reasoningEffort") var reasoningEffort = "medium"
  @AppStorage("instructions") var instructions = ""
  @AppStorage("persistHistory") var persistHistory = false

  let speaker = Speaker()
  private(set) var call: Call?

  func start() {
    guard !active else { return }
    guard let auth else { return failure = "请先在「账号」中粘贴或导入 auth.json。" }
    (active, failure, response, frameCount, rttMs) = (true, nil, "", 0, nil)
    do { call = try Call(self, auth) } catch { stop(error: error.localizedDescription) }
  }

  func stop(error: String? = nil) {
    let wasActive = active, wasReady = ready
    speaker.stop()
    call?.close()
    call = nil
    (active, ready, muted, question) = (false, false, false, nil)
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

  func log(_ text: String) {
    appLog.notice("\(text, privacy: .public)")
    let time = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withTime, .withColonSeparatorInTime])
    logs = ["[\(time)] \(text)"] + logs.prefix(59)
  }

  func say(_ text: String) {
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

  func importAuth(_ text: String) throws {
    guard let account = Account(Data(text.utf8)) else { throw issue("无法识别登录态。请粘贴完整的 ~/.codex/auth.json 内容或有效的 access_token。") }
    try account.save()
    (auth, failure) = (account, nil)
    log("已保存登录态 \(account.masked)")
    refreshQuota()
  }

  func clearAuth() {
    Account.clear()
    (auth, quotaText) = (nil, nil)
    log("已清除登录态")
  }

  func refreshQuota() {
    guard let auth else { return }
    Task { if let quota = await Service.quota(auth) { quotaText = quota } }
  }
}
