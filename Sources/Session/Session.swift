import AVFoundation
import SwiftUI

/// What the app shows and remembers. A `Call` does the work while the assistant is connected.
@MainActor final class Session: ObservableObject {
  @Published var accounts = Accounts.load()
  @Published private(set) var quotas = [Account.ID: Quota]()
  @Published var status = "待机"
  @Published var active = false
  @Published var ready = false
  @Published var muted = false
  @Published var failure: String?
  @Published var question: (id: String, text: String)?  // the assistant asks before it goes on
  @Published var rttMs: Double?
  @Published var logs = [String]()
  @Published private(set) var dive: Dive?  // the one in progress
  @Published private(set) var dives = Dive.all()

  @AppStorage("controlEnabled") var controlEnabled = true
  @AppStorage("actionSpeed") var actionSpeed = PhoneActions.Speed.balanced
  var fingerSpeed: PhoneActions.Speed { showOverlay ? actionSpeed : .fast }  // nobody should have to wait for a finger they cannot see
  @AppStorage("showOverlay") var showOverlay = true
  @AppStorage("speaksReplies") var speaksReplies = true { didSet { if !speaksReplies { speaker.stop() } } }
  @AppStorage("usesSiriVoice") var usesSiriVoice = true
  @AppStorage("vibrates") var vibrates = true
  @AppStorage("videoFPS") var videoFPS = 4
  @AppStorage("reasoningEffort") var reasoningEffort = "medium"
  @AppStorage("instructions") var instructions = ""
  @AppStorage("persistHistory") var keepsDives = true
  @AppStorage("keepsPictures") var keepsPictures = true

  var account: Account? { accounts.current }
  let speaker = Speaker(), ear = Ear()
  private(set) var call: Call?

  func start() {
    guard !active else { return }
    guard let account else { return failure = "请先导入账号。" }
    guard !account.isExpired else { return failure = "\(account.name) 的登录已过期，请重新导入。" }
    (active, failure, dive, rttMs) = (true, nil, Dive(), nil)
    do { call = try Call(self, account) } catch { stop(error: error.localizedDescription) }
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
      note(.init(kind: .failure, text: error))
      pulse(.alarm)
      log("错误：\(error)")
      if wasReady { say(error) }  // the user may well be looking at another app
    } else if wasActive { log("会话已结束") }
    refreshQuotas()  // it may well be what went wrong
    if keepsDives, let dive, dive.isWorthKeeping { dives.insert(dive, at: 0) }
    dive = nil
  }

  /// Adds to the record of this dive. Nothing is kept of one that never got going.
  func note(_ entry: Dive.Entry, picture: CVPixelBuffer? = nil) {
    guard var dive else { return }
    var entry = entry
    if keepsDives, keepsPictures, let picture { entry.hasPicture = dive.save(picture, for: entry) }
    dive.note(entry)
    self.dive = dive
    if keepsDives, dive.isWorthKeeping { dive.save() }
  }

  func delete(_ dive: Dive) {
    dive.delete()
    dives.removeAll { $0.id == dive.id }
  }

  func log(_ text: String) {
    appLog.notice("\(text, privacy: .public)")
    let time = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withTime, .withColonSeparatorInTime])
    logs = ["[\(time)] \(text)"] + logs.prefix(59)
  }

  func pulse(_ pulse: Pulse) { if vibrates { pulse.play() } }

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

  // MARK: Accounts

  func importAccount(_ text: String) throws {
    guard let account = Account(Data(text.utf8)) else { throw issue("这不是有效的登录信息。请复制 ~/.codex/auth.json 的全部内容。") }
    guard !account.isExpired else { throw issue("\(account.name) 的这份登录已经过期。请在 Mac 上打开一次 Codex，再重新导入。") }
    accounts.add(account)
    try accounts.save()
    failure = nil
    log("已导入账号，共 \(accounts.all.count) 个")
    refreshQuotas()
  }

  func use(_ account: Account) {
    guard account.id != self.account?.id else { return }
    UISelectionFeedbackGenerator().selectionChanged()
    accounts.use(account)
    keepAccounts()
  }

  func remove(_ account: Account) {
    accounts.remove(account)
    keepAccounts()
  }

  private func keepAccounts() {
    failure = nil  // it was about the other account
    do { try accounts.save() } catch { failure = "账号没能存下来：\(error.localizedDescription)" }
  }

  func refreshQuotas() {
    for account in accounts.all where !account.isExpired {
      Task { if let quota = await Service.quota(account) { quotas[account.id] = quota } }
    }
  }

  /// How an account is doing, such as "63%，23:10 重置". Short enough for a menu, which would cut off the time.
  func standing(of account: Account) -> String {
    if account.isExpired { return "登录已过期，请重新导入" }
    return quotas[account.id].map { [$0.tightest.isEmpty ? "已用完" : $0.tightest.percent, $0.tightest.reset].compactMap { $0 }.joined(separator: "，") } ?? account.plan
  }
}
