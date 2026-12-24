import SwiftUI

/// The real interface in a simulator, with a made-up assistant at the other end. Nothing leaves the simulator.
@main final class Preview: UIResponder, UIApplicationDelegate {
  var window: UIWindow?

  /// The assistant is ready in both processes, and gets to work in the one with the call.
  static func main() {
    let assistant = Preview()
    Task { while true { await assistant.play() } }
    Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in MainActor.assumeIsolated { assistant.speak() } }
    if Outpost.isHere { Outpost.run() }
    _ = UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(Self.self))
  }

  func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    if Accounts.load().all.isEmpty { try? Service.accounts.save() }
    window = UIWindow(frame: UIScreen.main.bounds)
    window?.rootViewController = HomeController()
    window?.makeKeyAndVisible()
    return true
  }

  /// What the microphone picks up: a quiet voice with syllables and pauses for breath, or an almost silent room.
  private var isTalking = false, spoken = 0
  private func speak() {
    let sound = (0..<2400).map { _ -> Int16 in
      spoken += 1
      let time = Double(spoken) / 24_000, breath = sin(time * 1.9) > -0.8 ? 1.0 : 0
      let voice = isTalking ? 0.03 * breath * pow(abs(sin(time * 11) * sin(time * 4.3 + 1)), 0.8) : 0
      return Int16((sin(time * 1100) * voice + .random(in: -0.0006...0.0006)) * 32767)
    }
    Microphone.send?(sound.withUnsafeBytes { Data($0) })
  }

  /// Waits for a dive to start, then acts out a conversation in it.
  @MainActor private func play() async {
    func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
    func say(_ message: Message) async {
      Peer.current?.onEvent(.message(String(decoding: message.json, as: UTF8.self)))
      await wait(0.9)
    }
    func task(_ id: Int, _ request: String, _ title: String, done: Bool = false) async {
      await say(["type": "memory.update", "update": ["update_id": "\(id)", "upsert_tasks": [["id": id, "request": request, "title": title, "state": done ? "done" : "active"] as Message]] as Message])
    }
    func act(_ command: Message) async {
      let step: Message = ["op": "ready", "command_id": UUID().uuidString, "input_video_capture_ntp_ms": UInt64((Date().timeIntervalSince1970 + 2_208_988_800) * 1000), "command": command]
      await say(["type": "computer.commands", "updates": [step]])
    }
    while Peer.current == nil { await wait(0.2) }
    await wait(1.5)
    await say(["type": "session.created"])
    await wait(3)
    isTalking = true
    await wait(4)
    isTalking = false
    await wait(UserDefaults.standard.bool(forKey: "ignored") ? 14 : 3)
    await task(1, "打开设置，看看电池还剩多少，健康度怎么样", "")
    await task(1, "打开设置，看看电池还剩多少，健康度怎么样", "查看电池健康")
    await act(["type": "computer.press", "key": "home"])
    await act(["type": "computer.click", "x": 290, "y": 560])
    await act(["type": "computer.scroll", "x": 190, "y": 600, "dy": 500])
    await act(["type": "computer.click", "x": 120, "y": 430])
    await act(["type": "computer.ink", "tool": "text1", "points": ["20,300"], "text": "电量 76%，电池最大容量 89%，状态正常。"])
    await task(1, "打开设置，看看电池还剩多少，健康度怎么样", "电池状态正常", done: true)
    await task(2, "把昨天的截图删掉", "删除昨天的截图")
    await act(["type": "computer.click", "x": 90, "y": 240])
    await act(["type": "computer.text", "text": "昨天"])
    await act(["type": "computer.confirm", "at": ["x": 330, "y": 880], "ms": 1500, "action": "删除昨天的 3 张截图"])
    while Peer.current != nil { await wait(0.2) }
  }
}

/// Stands in for the network.
@MainActor enum Service {
  /// With the percentage used and the hours until the reset, for the short window and for the week.
  private static let people: [(name: String, plan: String, short: (Double, Double), week: (Double, Double))] = [
    ("anna@example.com", "pro", (37, 1.5), (20, 80)), ("studio@example.com", "team", (100, 3), (65, 50)), ("ben@example.com", "plus", (59, 4), (92, 26)),
    ("carl@example.com", "plus", (0, 0), (0, 0)),  // whose sign-in has expired
  ]

  static var accounts: Accounts {
    var accounts = Accounts()
    for person in people.reversed() {
      let claims: Message = ["exp": Date(timeIntervalSinceNow: person.name.hasPrefix("carl") ? -3600 : 8 * 86_400).timeIntervalSince1970, "https://api.openai.com/profile": ["email": person.name], "https://api.openai.com/auth": ["chatgpt_plan_type": person.plan]]
      accounts.add(Account(["access_token": "eyJhbGciOiJub25lIn0.\(claims.json.base64EncodedString()).\(String(repeating: "preview", count: 200))", "account_id": "workspace-of-\(person.name.prefix(4))"])!)
    }
    return accounts
  }

  static func quota(_ account: Account) async -> Quota? {
    guard let person = people.first(where: { $0.name == account.name }) else { return nil }
    func window(_ use: (Double, Double), _ hours: Int) -> Message { ["used_percent": use.0, "limit_window_seconds": hours * 3600, "reset_after_seconds": use.1 * 3600] }
    return Quota(["primary_window": window(person.short, 5), "secondary_window": window(person.week, 168)])
  }
  static func answer(to offer: String, _ account: Account, _ screen: PhoneScreen, _ settings: Session) async throws -> String { throw issue("预览不联网。") }
}

/// Stands in for the display: a picture of the app itself.
final class ScreenCapture {
  let count = 0
  var onTurn: (PhoneScreen) -> Void = { _ in }
  private let size: CGSize
  init(_ screen: PhoneScreen) { size = screen.video }
  func start(fps: Int, _ send: @escaping (CVPixelBuffer) -> Void) {}
  func stop() {}
  func frame() -> CVPixelBuffer? { latest }

  var latest: CVPixelBuffer? {
    var frame: CVPixelBuffer?
    CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, nil, &frame)
    guard let frame, let window = (UIApplication.shared.delegate as? Preview)?.window else { return nil }
    let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
    CVPixelBufferLockBaseAddress(frame, [])
    CGContext(data: CVPixelBufferGetBaseAddress(frame), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(frame),
              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?
      .draw(picture.cgImage!, in: CGRect(origin: .zero, size: size))
    CVPixelBufferUnlockBaseAddress(frame, [])
    return frame
  }
}
