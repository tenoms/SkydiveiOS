import AVFoundation
import SwiftUI

/// What the app shows and remembers. A `Call` does the work while the assistant is connected, here or in an `Outpost`.
@MainActor @dynamicMemberLookup final class Session: ObservableObject {
  /// All there is to see of a call. It reads as if it belonged to the session itself.
  struct Now: Codable, Equatable {
    struct Question: Codable, Equatable { let id: String, text: String }
    var status = "待机", active = false, ready = false, muted = false, failure: String?, rttMs: Double?, logs = [String]()
    var question: Question?  // the assistant asks before it goes on
    var dive: Dive?  // the one in progress
    var spent = 0.0, since: Date?  // seconds on the line, which is what counts against the allowance: so far, and since the last call began
  }
  /// What the user can do about a call.
  enum Wish: String, Codable { case stop, mute, unmute, speak, hush, wipe, allow, refuse, watch, leave }

  static let shared = Session()  // the one of the app

  @Published private(set) var now = Now()
  @Published var accounts = Accounts.load()
  @Published private(set) var quotas = Quota.known { didSet { Quota.known = quotas } }
  @Published private(set) var problems = [Account.ID: String]()  // why the last look at an account failed
  private var checks = [Task<Void, Never>]()
  @Published private(set) var dives = Dive.all()
  subscript<Value>(dynamicMember path: WritableKeyPath<Now, Value>) -> Value {
    get { now[keyPath: path] }
    set { now[keyPath: path] = newValue }
  }

  @AppStorage("controlEnabled") var controlEnabled = true
  @AppStorage("actionSpeed") var actionSpeed = PhoneActions.Speed.balanced
  var fingerSpeed: PhoneActions.Speed { showOverlay ? actionSpeed : .fast }  // nobody should have to wait for a finger they cannot see
  @AppStorage("showOverlay") var showOverlay = true
  @AppStorage("speaksReplies") var speaksReplies = true { didSet { if let line { line.send(speaksReplies ? Wish.speak : .hush) } else if !speaksReplies { speaker.stop() } } }
  @AppStorage("usesSiriVoice") var usesSiriVoice = true
  @AppStorage("vibrates") var vibrates = true
  @AppStorage("videoFPS") var videoFPS = 4
  @AppStorage("reasoningEffort") var reasoningEffort = "medium"
  /// Seconds without anything to do until the assistant hangs up. Calling again takes some two seconds, so that hanging up any sooner would save nothing.
  @AppStorage("patience") var patience = 6.0
  static let patiences = 3.0...60
  @AppStorage("instructions") var instructions = ""
  @AppStorage("persistHistory") var keepsDives = true
  @AppStorage("keepsPictures") var keepsPictures = true
  @AppStorage("outlivesApp") var outlivesApp = true

  var account: Account? { accounts.current }
  let speaker = Speaker(), ear = Ear()
  private(set) var call: Call?
  private var line: Line?, process: pid_t = 0  // of a call that runs on its own, and 0 until it answers

  func start() {
    guard !now.active else { return }
    guard let account else { return now.failure = "请先导入账号。" }
    guard !account.isExpired else { return now.failure = "\(account.name) 的登录已过期，请更新。" }
    (now.active, now.failure, now.dive, now.rttMs, now.spent, now.since) = (true, nil, Dive(), nil, 0, nil)
    guard outlivesApp || isAway, !Outpost.isHere else {  // an app that nobody has opened does not last
      do { call = try Call(self, account) } catch { return stop(error: error.localizedDescription) }
      OnAir.isOn = true
      return Shelf.refresh()
    }
    now.status = "正在连接…"
    Outpost.launch() ? join(patience: 50) : stop(error: "后台通话没能启动。")
  }

  /// Whether the user is in another app. The floating status is for then, and a call that runs on its own is followed only until then.
  var isAway = UIApplication.isAway {
    didSet {
      call?.overlay?.status.reveal(isAway)
      line?.send(isAway ? Wish.leave : .watch)
      if isAway, !isVisiting { line = nil }
    }
  }
  private var isVisiting = false

  /// Follows the call that runs on its own, if there is one. A new one takes a moment to answer.
  func join(patience: Int = 0) {
    guard call == nil, line == nil, !isAway || isVisiting else { return }
    process = 0
    line = Line(onMessage: { [weak self] in self?.follow($0) }, onEnd: { [weak self] in
      guard let self else { return }
      self.line = nil
      if self.process == 0, patience > 0 { return after(0.1) { self.join(patience: patience - 1) } }
      // One that was well when the user left has simply ended since.
      if self.now.active { self.part(self.process == 0 && self.now.ready ? nil : "后台通话中断了，请重新开始。") }
    })
    line?.send(isAway ? Wish.leave : .watch)
  }

  /// Lets a widget or a shortcut see to the call while the user is somewhere else. One at a time, as a finger may tap twice.
  func visit(_ work: (Session) async throws -> Void) async rethrows {
    guard !isVisiting else { return }
    let time = UIApplication.shared.beginBackgroundTask()
    isVisiting = true
    defer {
      isVisiting = false
      if isAway { line = nil }
      UIApplication.shared.endBackgroundTask(time)
    }
    join()
    while line != nil, process == 0 { await pause() }
    try await work(self)
  }

  /// Starts a call, and is done when the assistant is on the line.
  func ring() async throws {
    start()
    while now.active, !now.ready { await pause() }
    if let failure = now.failure { throw issue(failure) }
  }

  func hangUp() async {
    carryOut(.stop)
    while now.active { await pause() }
  }

  /// Starts a call from a widget, or ends the one there is. The app comes to the front only to say what is wrong.
  func toggle() {
    if isVisiting, let dive = now.dive, dive.start.timeIntervalSinceNow < -1 { return carryOut(.stop) }  // while it connects, but not when a finger taps twice
    Task {
      do { try await visit { $0.active ? await $0.hangUp() : try await $0.ring() } } catch { Task.detached { openApp() } }
    }
  }

  private func pause() async { try? await Task.sleep(nanoseconds: 50_000_000) }

  private func follow(_ report: Outpost.Report) {
    (process, ear.sound) = (report.process, report.sound)
    if let now = report.now { self.now = now }
    if !now.active { part(now.failure) }
  }

  /// The call that ran on its own is over, and has left its record behind.
  private func part(_ failure: String?) {
    stop()
    (now.failure, dives) = (failure, Dive.all())
  }

  func carryOut(_ wish: Wish) {
    if let line {
      line.send(wish)
      if wish == .stop { after(3) { [weak line, process] in if let line, self.line === line, process > 0 { kill(process, SIGKILL) } } }  // nothing else could end one that hangs
      return
    }
    switch wish {
    case .stop: stop()
    case .mute, .unmute: call?.setMuted(wish == .mute)
    case .speak, .hush: speaksReplies = wish == .speak
    case .wipe: call?.overlay?.ink.clear()
    case .allow, .refuse: call?.decide(wish == .allow)
    case .watch, .leave: isAway = wish == .leave
    }
  }

  func stop(error: String? = nil) {
    let wasActive = now.active, wasReady = now.ready
    speaker.stop()
    call?.close()
    (call, line) = (nil, nil)
    (now.active, now.ready, now.muted, now.question) = (false, false, false, nil)
    now.status = error == nil ? "已停止" : "连接出错"
    if let error {
      now.failure = error
      note(.init(kind: .failure, text: error))
      pulse(.alarm)
      log("错误：\(error)")
      if wasReady { say(error) }  // the user may well be looking at another app
    } else if wasActive { log("会话已结束，通话共 \(Int(now.spent)) 秒") }
    OnAir.isOn = false
    refreshQuotas()  // it may well be what went wrong
    if keepsDives, let dive = now.dive, dive.isWorthKeeping { dives.insert(dive, at: 0) }
    now.dive = nil
  }

  /// Adds to the record of this dive. Nothing is kept of one that never got going.
  func note(_ entry: Dive.Entry, picture: CVPixelBuffer? = nil) {
    guard var dive = now.dive else { return }
    var entry = entry
    if keepsDives, keepsPictures, let picture { entry.hasPicture = dive.save(picture, for: entry) }
    dive.note(entry)
    now.dive = dive
    if keepsDives, dive.isWorthKeeping { dive.save() }
  }

  func delete(_ dive: Dive) {
    dive.delete()
    dives.removeAll { $0.id == dive.id }
  }

  func log(_ text: String) {
    appLog.notice("\(text, privacy: .public)")
    let time = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withTime, .withColonSeparatorInTime])
    now.logs = ["[\(time)] \(text)"] + now.logs.prefix(59)
  }

  func meter(isRunning: Bool) {
    if let since = now.since { now.spent -= since.timeIntervalSinceNow }
    now.since = isRunning ? Date() : nil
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
    if !now.active { try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers) }
    speaker.stop()
    say("你好，我会用这个声音把结果念给你听。")
  }

  // MARK: Accounts

  func importAccount(_ text: String) throws {
    guard let account = Account(Data(text.utf8)) else { throw issue("这不是有效的登录信息。请复制 ~/.codex/auth.json 的全部内容。") }
    guard !account.isExpired else { throw issue("\(account.name) 的这份登录已经过期。请在 Mac 上打开一次 Codex，再重新导入。") }
    accounts.add(account)
    try accounts.save()
    now.failure = nil
    log("已导入账号，共 \(accounts.all.count) 个")
    refreshQuotas()
  }

  func use(_ account: Account) {
    guard account.id != self.account?.id else { return }
    UISelectionFeedbackGenerator().selectionChanged()
    accounts.use(account)
    keepAccounts()
  }

  func replace(_ old: Account, with new: Account) {
    accounts.replace(old, with: new)
    keepAccounts()
  }

  func remove(_ account: Account) {
    accounts.remove(account)
    keepAccounts()
  }

  private func keepAccounts() {
    now.failure = nil  // it was about the account as it was before
    quotas = quotas.filter { known in accounts.all.contains { $0.id == known.key } }
    do { try accounts.save() } catch { now.failure = "账号没能存下来：\(error.localizedDescription)" }
    refreshQuotas()
  }

  /// Takes the place of a look that is still going on. In a process of its own nobody would see what comes of it.
  func refreshQuotas() {
    Shelf.refresh()
    checks.forEach { $0.cancel() }
    problems = [:]
    checks = accounts.all.filter { !$0.isExpired && !Outpost.isHere }.map { account in
      Task {
        do { if let quota = try await Service.quota(account) { quotas[account.id] = quota } } catch { if !Task.isCancelled { problems[account.id] = error.localizedDescription } }
      }
    }
  }

  /// How an account is doing, such as "63%，23:10 重置". Short enough for a menu, which would cut off the time.
  func standing(of account: Account) -> String {
    if account.isExpired { return "登录已过期，请更新" }
    return quotas[account.id].map { [$0.tightest.isEmpty ? "已用完" : $0.tightest.percent, $0.tightest.reset].compactMap { $0 }.joined(separator: "，") } ?? account.plan
  }
}

extension UIApplication { static var isAway: Bool { shared.applicationState == .background } }
