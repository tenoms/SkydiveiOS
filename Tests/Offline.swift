import AVFoundation
import UIKit

// Replays the kinds of command batches the service really sends. Nothing leaves the simulator.
@main @MainActor enum Offline {
  static let screen = PhoneScreen(bounds: CGRect(x: 0, y: 0, width: 393, height: 852))

  static func ink(_ tool: String, _ points: [String] = [], _ extra: Message = [:]) -> Message {
    ["type": "computer.ink", "tool": tool, "points": points].merging(extra) { $1 }
  }
  static func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
  /// Events since the last call, with the steps of a slide folded into one "move".
  static func recent() -> [String] {
    defer { events = [] }
    return events.reduce(into: []) { out, e in
      if e.hasPrefix("move"), out.last?.hasPrefix("move") == true { out[out.count - 1] = e } else { out.append(e) }
    }
  }

  static func main() {
    PhoneActions.board = .withUniqueName()  // the system would ask before it hands out what another app has copied
    annotations()
    actions()
    speeds()
    turning()
    island()
    hearing()
    conversation()
    outpost()
    speech()
    loudness()
    accounts()
    print("Offline checks passed")
  }

  static func annotations() {
    let canvas = InkCanvas(screen)
    var n = 0
    func put(_ cmd: Message) -> Bool { n += 1; return canvas.apply(cmd, id: "c\(n)") }

    // Labels, lines, then the eraser and lasso the service uses to tidy up: nothing may be left behind.
    precondition(put(ink("bg", [], ["gesture": "on"])))
    precondition(put(ink("text1", ["18,112"], ["text": "第一行标注文字", "size": 16.0])))
    precondition(put(ink("text1", ["18,136"], ["text": "第二行标注文字", "size": 16.0])))
    precondition(!canvas.marks[0].bounds.intersects(canvas.marks[1].bounds), "labels overlap")
    precondition(put(ink("pen", ["212,454", "319,454"], ["color": "yellow", "size": 4.0])))
    precondition(put(ink("eraser", ["10,137", "335,137"], ["size": 60.0])))
    precondition(!canvas.marks.contains { $0.text != nil }, "erased labels remain")
    precondition(put(ink("selection", ["40,440", "340,440", "340,516", "40,516", "40,440"])))
    precondition(put(ink("selection", [], ["gesture": "cut"])))
    precondition(canvas.marks.allSatisfy(\.erases), "tidying up left marks")
    canvas.clear()

    // Circles are rounded, boxes keep their corners, unknown tools draw nothing.
    let octagon = ["192,349", "245,371", "267,424", "245,477", "192,499", "139,477", "117,424", "139,371", "192,349"]
    precondition(put(ink("pen", octagon)) && put(ink("pen", ["40,600", "340,600", "340,700", "40,700", "40,600"])))
    let circle = canvas.marks[0].path, box = canvas.marks[1].path
    precondition(circle.contains(screen.point(CGPoint(x: 220, y: 358))), "circle has flat sides")
    precondition(box.contains(screen.point(CGPoint(x: 42, y: 602))) && !box.contains(screen.point(CGPoint(x: 190, y: 597))), "box is bent")
    precondition(!put(ink("sparkle", ["10,10", "90,90"])) && canvas.marks.count == 2)

    // A cancelled preview disappears; rewriting a label in place replaces it.
    precondition(canvas.apply(ink("eraser", ["0,424"]), id: "p", preview: true))
    canvas.discardDraft("p")
    precondition(put(ink("text1", ["24,266"], ["text": "旧"])) && put(ink("text1", ["24,266"], ["text": "新"])))
    precondition(canvas.marks.compactMap { $0.text?.string } == ["新"])
    precondition(put(["type": "computer.annotations.clear"]) && canvas.marks.isEmpty)
  }

  static func actions() {
    let phone = PhoneActions(screen, enabled: true)
    func run(_ cmds: Message..., expecting outcome: PhoneActions.Outcome = .done) {
      cmds.forEach { precondition(phone.execute($0, captured: Date().timeIntervalSince1970) == outcome, "\($0)") }
    }
    func move(_ x: Int, _ y: Int) -> Message { ["type": "computer.move", "x": ["absolute": x], "y": ["absolute": y]] }
    let click: Message = ["type": "computer.click", "button": "left"], drag: Message = ["type": "computer.drag"], release: Message = ["type": "computer.release"]

    // A swipe and a tap delivered in the same instant must not overlap.
    run(move(192, 636), drag, move(192, 212), release, move(96, 424), click)
    wait(0.1)
    precondition(events.count > 1 && !events.contains { $0.hasPrefix("up") }, "the swipe was rushed")
    wait(phone.remaining + 0.3)
    precondition(recent() == ["down 0.50,0.75", "move 0.50,0.25", "up 0.50,0.25", "down 0.25,0.50", "up 0.25,0.50"])

    // Text is pasted before the Return that follows it. Held modifiers apply to the next key.
    run(["type": "computer.text", "text": "你好"], ["type": "computer.press", "key": "enter"])
    wait(phone.remaining + 0.3)
    precondition(recent() == ["key+E3", "key+19", "key-19", "key-E3", "key+28", "key-28"])
    run(["type": "computer.hold", "key": "cmd"])
    precondition(phone.held == ["cmd"])
    run(["type": "computer.press", "character": "a"], release, ["type": "computer.press", "character": "7"])
    precondition(phone.held.isEmpty)
    wait(phone.remaining + 0.3)
    precondition(recent() == ["key+E3", "key+04", "key-04", "key-E3", "key+24", "key-24"])
    run(["type": "computer.press", "key": "volume_up"], ["type": "computer.press", "key": "lock"], expecting: .invalid)

    // The phone goes elsewhere once the swipe before is over, and the next touch waits for the new picture.
    let start = Date()
    var arrived = 0.0
    run(move(192, 636), drag, move(192, 212), release)
    precondition(phone.execute(["type": "computer.hotkey", "name": "home_screen"], captured: start.timeIntervalSince1970) { _ in arrived = Date().timeIntervalSince(start) } == .done)
    run(["type": "computer.hotkey", "name": "mission_control"], ["type": "computer.open", "text": "设置 "], click)
    wait(phone.remaining + 0.3)
    precondition(recent().dropFirst(2) == ["up 0.50,0.25", "home_screen", "app_switcher", "open com.apple.Preferences", "down 0.50,0.25", "up 0.50,0.25"] && abs(arrived - 0.42) < 0.05, "\(arrived)")
    run(["type": "computer.open", "text": "没有装"], ["type": "computer.hotkey", "name": "space_left"], expecting: .invalid)

    // A list moves by just what was asked for, over the 12 pixels iOS ignores. What one stroke cannot do takes several.
    func hotkey(_ name: String) -> Message { ["type": "computer.hotkey", "name": name] }
    func played(_ cmds: Message...) -> [String] {
      cmds.forEach { run($0) }
      wait(phone.remaining + 0.3)
      return recent()
    }
    precondition(played(["type": "computer.scroll", "x": 192, "y": 636, "dy": 412]) == ["down 0.50,0.75", "move 0.50,0.25", "up 0.50,0.25"])
    let far = played(["type": "computer.scroll", "x": 192, "y": 424, "dy": -900]), ways = far.filter { $0.hasPrefix("move") }.compactMap { Double($0.suffix(4)) }.map { $0 - 0.5 }
    precondition(ways.count == 3 && abs(ways.reduce(0, +) * 848 - 900 - 36) < 20, "\(far)")

    // From the edges, along the bottom, and with two fingers. Sideways a list turns by a page.
    precondition(played(hotkey("back"), hotkey("previous_app")) == ["down 0.00,0.50", "move 0.80,0.50", "up 0.80,0.50", "down 0.30,1.00", "move 0.80,1.00", "up 0.80,1.00"])
    precondition(played(move(192, 212), ["type": "computer.scroll", "dx": 300, "dy": 0], hotkey("swipe_down")) == ["down 0.75,0.25", "move 0.15,0.25", "up 0.15,0.25", "down 0.50,0.25", "move 0.50,0.65", "up 0.50,0.65"])
    precondition(played(move(192, 424), hotkey("zoom_in")) == ["down 0.55,0.47 0.45,0.53", "move 0.70,0.38 0.30,0.62", "up 0.70,0.38 0.30,0.62"])

    // A text goes through the clipboard and leaves what the user had copied, even if they step in.
    PhoneActions.board.string = "用户复制的内容"
    _ = played(["type": "computer.text", "text": "你好"])
    precondition(PhoneActions.board.string == "用户复制的内容")
    run(["type": "computer.text", "text": "你好"])
    wait(0.1)
    precondition(PhoneActions.board.string == "你好")
    HID.onUserTouch?()
    precondition(PhoneActions.board.string == "用户复制的内容")
    wait(0.1)
    _ = recent()

    // When the user steps in, the finger lifts, the rest is dropped, and older commands are refused.
    let before = Date().timeIntervalSince1970
    run(move(192, 636), drag, move(192, 212))
    wait(0.1)
    HID.onUserTouch?()
    wait(0.3)
    let seen = recent()
    precondition(seen.first == "down 0.50,0.75" && seen.last?.hasPrefix("up") == true && phone.remaining == 0, "\(seen)")
    precondition(phone.execute(click, captured: before) == .stale)
    run(click)
    phone.stop()
    _ = recent()
  }

  static func speeds() {
    // As in the original: long ways take longer, but not in proportion. Fast is there at once.
    typealias Speed = PhoneActions.Speed
    let times = Speed.allCases.map { speed in [30.0, 300, 900].map(speed.travel) }
    precondition(abs(times[1][1] - 600 / 5200) < 0.001 && abs(times[0][1] - 600 / 1300) < 0.001 && times[2] == [0, 0, 0], "\(times)")
    precondition(times[0][0] > 0.1 && times[0][2] < 0.7 && Speed.balanced.travel(0) == 0)

    let click: Message = ["type": "computer.click", "x": 96, "y": 424], tap = ["down 0.25,0.50", "up 0.25,0.50"]
    let scroll: Message = ["type": "computer.scroll", "x": 192, "y": 600, "dy": 300], over: Message = ["type": "computer.move", "x": 96, "y": 424]
    /// Plays commands, with the user stepping in after a while. Returns when the finger did what, and what the last command was reported as.
    func play(_ commands: Message..., at speed: Speed, interruptedAfter seconds: Double? = nil) -> (hands: [(hand: PhoneActions.Hand, at: Double)], outcome: PhoneActions.Outcome?) {
      let phone = PhoneActions(screen, enabled: true, speed: speed), start = Date()
      var hands = [(hand: PhoneActions.Hand, at: Double)](), outcome: PhoneActions.Outcome?
      phone.onHand = { hand, _ in if case .slides = hand {} else { hands.append((hand, Date().timeIntervalSince(start))) } }
      commands.forEach { _ = phone.execute($0, captured: start.timeIntervalSince1970) { outcome = $0 } }
      if let seconds {
        wait(seconds)
        HID.onUserTouch?()
      }
      wait(1.1 - (seconds ?? 0))
      phone.stop()
      return (hands, outcome)
    }
    var swipes = [Double](), arrivals = [Double]()
    for speed in Speed.allCases {
      let tapped = play(click, at: speed), touches = recent(), way = speed.travel(96)
      precondition(tapped.hands.map(\.hand).dropFirst() == [.presses, .lifts] && touches == tap && tapped.outcome == .done, "\(tapped) \(touches)")
      arrivals.append(tapped.hands[1].at)
      precondition(abs(arrivals.last! - way) < 0.04, "\(speed) took \(arrivals.last!) rather than \(way)")
      // Once the finger is there, a click does not wait again.
      let there = play(over, click, at: speed).hands
      precondition(there.count == 4 && there[2].at - there[1].at < 0.04, "\(there)")
      let swiped = play(scroll, at: speed).hands
      swipes.append(swiped[2].at - swiped[1].at)
      _ = recent()
    }
    print("Finger arrives after", arrivals.map { String(format: "%.2f", $0) }, "and swipes for", swipes.map { String(format: "%.2f", $0) })
    precondition(swipes.max()! - swipes.min()! < 0.05, "the speed changed the gesture")

    // Whoever steps in while the finger is on its way prevents the touch, and the assistant knows. After the touch it is too late.
    let stopped = play(click, at: .deliberate, interruptedAfter: 0.15)
    precondition(stopped.outcome == .stale && stopped.hands.last?.hand == .hides && recent().isEmpty)
    precondition(play(click, at: .deliberate, interruptedAfter: 0.55).outcome == .done && recent() == tap)
  }

  /// An app in landscape: the picture lies, the panel does not.
  static func turning() {
    precondition(screen.video == CGSize(width: 384, height: 848) && screen.place(CGPoint(x: 96, y: 212)) == CGPoint(x: 0.25, y: 0.25))
    let overlay = Overlay(screen), phone = PhoneActions(screen, enabled: true), line = ink("line", ["0,0", "212,96"])
    var hands = [PhoneActions.Hand]()
    phone.onHand = { hand, _ in hands.append(hand) }
    func run(_ command: Message) { precondition(phone.execute(command, captured: Date().timeIntervalSince1970) == .done) }
    precondition(overlay.ink.apply(line, id: "a"))
    run(["type": "computer.drag", "x": 96, "y": 212])
    wait(0.1)

    // Turning lifts the finger where it is, and drops what was drawn or still to come.
    run(["type": "computer.click", "x": 0, "y": 0])
    (phone.screen.turns, overlay.screen.turns) = (1, 1)
    wait(0.2)
    precondition(recent() == ["down 0.25,0.25", "up 0.25,0.25"] && hands.last == .hides && phone.pointer == nil && overlay.ink.marks.isEmpty)

    // A quarter of the way in from the top left of the picture is somewhere else on the panel each time, for the finger as for the ink.
    for (turns, x, y) in [(1, 0.75, 0.25), (2, 0.75, 0.75), (3, 0.25, 0.75), (0, 0.25, 0.25)] {
      (phone.screen.turns, overlay.screen.turns) = (turns, turns)
      let video = phone.screen.video, spot = CGPoint(x: video.width / 4, y: video.height / 4)
      precondition(video == (turns % 2 == 0 ? screen.video : CGSize(width: 848, height: 384)))
      run(["type": "computer.click", "x": spot.x, "y": spot.y])
      wait(0.2)
      precondition(recent() == ["down", "up"].map { "\($0) " + String(format: "%.2f,%.2f", x, y) })
      precondition(overlay.ink.apply(ink("line", ["0,0", "\(spot.x),\(spot.y)"]), id: "b"))
      let end = overlay.ink.convert(overlay.ink.marks[0].path.currentPoint, to: nil)
      precondition(hypot(end.x - x * screen.bounds.width, end.y - y * screen.bounds.height) < 0.01, "\(turns): \(end)")
    }
    phone.stop()
    overlay.hide()
    _ = recent()
  }

  /// A call that runs on its own, with the app coming and going. Both ends are in this process, joined by the real line.
  /// Needs a simulator with a Dynamic Island. On any other the status is a pill.
  static func island() {
    guard let island = Island(on: screen.bounds) else { return print("No island on this phone") }
    let cutout = island.frame
    /// Whether it lies this far around the given frame.
    func isRim(of frame: CGRect, by margin: CGFloat = 5) -> Bool {
      let gap = island.frame.insetBy(dx: margin, dy: margin)
      return max(abs(gap.minX - frame.minX), abs(gap.minY - frame.minY), abs(gap.maxX - frame.maxX), abs(gap.maxY - frame.maxY)) < 0.01
    }
    var isTelling: Bool { island.frame.maxY > cutout.maxY + 20 }
    func show(_ text: String, _ color: UIColor = .systemCyan, isQuiet: Bool = false) { island.show(Status(text: text, color: color, details: nil, isQuiet: isQuiet)) }
    show("查看电池健康")
    precondition(isRim(of: cutout, by: 0))  // out of sight while the app itself is in front
    island.reveal(true)
    precondition(isTelling && island.frame.width < 170)
    show("打开设置，看看电池还剩多少，健康度怎么样")
    precondition(isTelling && island.frame.width > screen.bounds.width - 20)
    show("听到你在说话", .white, isQuiet: true)
    precondition(isRim(of: cutout))
    show("打开设置，看看电池还剩多少，健康度怎么样")
    precondition(isRim(of: cutout))  // no news any more

    // It goes along with the system's island, unless that is some other one next to the camera. A warning stays, news does not.
    func move(_ frame: CGRect) { island.perform(Selector(("systemApertureLayoutDidChange:")), with: [NSValue(cgRect: frame)]) }
    let music = cutout.insetBy(dx: -42, dy: 0)
    move(music)
    precondition(isRim(of: music))
    move(CGRect(x: 300, y: 11, width: 37, height: 37))
    precondition(isRim(of: cutout))
    show("没有等到回应", .systemOrange)
    wait(3.2)
    precondition(isTelling)
    show("电池状态正常", .systemGreen)
    precondition(isTelling)
    wait(3.2)
    precondition(isRim(of: cutout))
  }

  static func outpost() {
    let before = Accounts.load()
    var accounts = Accounts()
    accounts.add(Account(["access_token": "offline-test"])!)
    try! accounts.save()
    var hasLeft = false
    let app = Session(), outpost = Outpost { hasLeft = true }, call = outpost.session
    func receive(_ json: String) { Peer.current?.onEvent(.message(json)) }
    app.join()
    wait(0.2)
    receive(#"{"type":"session.created"}"#)
    wait(0.4)
    precondition(app.active && app.ready && app.now == call.now && !call.isAway && app.call == nil, "\(app.now)")

    // The app shows what is heard, and what it asks for is done over there.
    for _ in 0..<6 { Microphone.send?(Microphone.sound(0.03)) }
    wait(0.3)
    precondition(app.ear.state == .hearing && app.ear.loudness > 0.5 && app.status == "听到你在说话")
    app.carryOut(.mute)
    app.carryOut(.hush)
    wait(0.3)
    precondition(call.muted && app.muted && app.ear.state == .closed && !call.speaksReplies)
    app.carryOut(.speak)

    // The app goes, and the call goes on. Another one finds it as it is.
    app.isAway = true
    wait(0.3)
    precondition(call.active && call.isAway)
    receive(#"{"type":"memory.update","update":{"update_id":"u","base_revision":0,"upsert_tasks":[{"id":1,"title":"","request":"打开设置","state":"active"}]}}"#)
    let next = Session()
    next.join()
    wait(0.4)
    precondition(next.active && next.dive?.title == "打开设置" && !call.isAway)

    // It ends for good, whether or not anybody watches, and that is not mistaken for a failure.
    call.accounts = Accounts()  // or it would look up the quota
    next.accounts = Accounts()
    app.accounts = Accounts()
    next.carryOut(.stop)
    wait(0.4)
    precondition(!next.active && !call.active && next.failure == nil && next.dives.first?.title == "打开设置")
    app.isAway = false
    app.join()
    wait(1.2)
    precondition(!app.active && app.failure == nil && hasLeft, "\(app.now)")
    app.delete(app.dives[0])

    // One that cannot even begin says why, and leaves.
    hasLeft = false
    let failing = Outpost { hasLeft = true }
    failing.session.accounts = Accounts()
    app.join()
    wait(1.4)
    precondition(!app.active && app.failure == "请先导入账号。" && hasLeft, "\(app.now)")
    try! before.save()
    Pulse.felt = []
  }

  static func speech() {
    precondition(Speaker.language(of: "当前 Wi-Fi：OpenWrt") == "zh-CN")
    precondition(Speaker.language(of: "The page has finished loading").hasPrefix("en"))

    let speaker = Speaker()
    var voices = [String]()
    speaker.onVoice = { voices.append($0) }
    // A fifth of a second of silence in the format the speech service uses.
    let pcm = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 1, interleaved: true)!, frameCapacity: 9_600)!
    pcm.frameLength = 9_600

    // Sentences are read in turn. The microphone is held back until the room has gone quiet.
    speaker.say("第一句")
    speaker.say("第二句")
    precondition(SiriSentence.text == "第一句" && !speaker.isEchoing)
    SiriSentence.onAudio(pcm)
    precondition(speaker.isEchoing)
    SiriSentence.onFinish(nil, false)
    wait(0.5)
    precondition(SiriSentence.text == "第二句" && speaker.isEchoing, "no tail, or the next sentence never came")
    SiriSentence.onAudio(pcm)
    SiriSentence.onFinish(nil, false)
    wait(1.1)
    precondition(!speaker.isEchoing, "still deaf after speaking")

    // Speaking again after a pause works just as well.
    speaker.say("第三句")
    SiriSentence.onAudio(pcm)
    SiriSentence.onFinish(nil, true)
    wait(1.1)
    precondition(!speaker.isEchoing, "the sentence after a pause never played")
    speaker.say("第四句")

    // Without a Siri voice the system's own takes over.
    SiriSentence.onFinish(issue("没有嗓音"), true)
    wait(0.8)
    precondition(voices == ["Siri 嗓音", "Siri 嗓音", "Siri 嗓音", "系统缓存里留有这句话的音频", "系统嗓音"], "\(voices)")
    speaker.stop()
    precondition(speaker.isEchoing)
    wait(0.7)
    precondition(!speaker.isEchoing)

    // If the end is never reported, the microphone comes back regardless.
    speaker.say("好")
    SiriSentence.onAudio(pcm)
    wait(2.4)
    precondition(speaker.isEchoing)
    wait(0.2)
    precondition(!speaker.isEchoing, "deaf after a lost callback")
    speaker.stop()
  }

  /// Plays voices of different loudness through the real limiter, without a loudspeaker.
  static func loudness() {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!, seconds = 3
    func play(_ peak: Float) -> (words: Float, peak: Float) {
      let engine = AVAudioEngine(), player = AVAudioPlayerNode(), loudness = Loudness()
      try! engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4800)
      [player, loudness.limiter].forEach(engine.attach)
      engine.connect(player, to: loudness.limiter, format: format)
      engine.connect(loudness.limiter, to: engine.mainMixerNode, format: format)
      try! engine.start()
      player.play()
      // Pitch pulses that ring out, in syllables with pauses in between: as spiky as a real voice.
      let voice = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000 * AVAudioFrameCount(seconds))!
      voice.frameLength = voice.frameCapacity
      for i in 0..<Int(voice.frameLength) {
        let time = Float(i) / 48_000, pulse = time.truncatingRemainder(dividingBy: 1 / 180), syllable = max(0, sin(time * 14))
        voice.floatChannelData![0][i] = peak * syllable * exp(-pulse * 700) * sin(pulse * 4400)
      }
      loudness.hear(voice)
      player.scheduleBuffer(voice)
      let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
      var top: Float = 0, power: Float = 0, count: Float = 0
      for _ in 0..<seconds * 10 where (try? engine.renderOffline(4800, to: out)) == .success {
        for start in stride(from: 0, to: 4800, by: 960) {
          let slice = (start..<start + 960).map { out.floatChannelData![0][$0] }, mean = slice.reduce(0) { $0 + $1 * $1 } / 960
          top = max(top, slice.map(abs).max()!)
          if mean > 1e-5 { (power, count) = (power + mean, count + 1) }
        }
      }
      return (10 * log10(power / count), top)
    }
    let results = [0.9, 0.4, 0.15].map { play($0) }
    print("Voices come out at", results.map { String(format: "%.1f dB, peak %.2f", $0.words, $0.peak) })
    precondition(results.allSatisfy { abs($0.words - Loudness.target) < 3 && $0.peak <= 1.001 })
  }

  static func accounts() {
    func token(_ user: String, _ workspace: String, expires: TimeInterval = 3600, note: String = "") -> String {
      let claims: Message = ["exp": Date().timeIntervalSince1970 + expires, "note": note, "https://api.openai.com/profile": ["email": "\(user)@example.com"],
                             "https://api.openai.com/auth": ["chatgpt_user_id": user, "chatgpt_account_id": workspace, "chatgpt_plan_type": "pro"]]
      let payload = claims.json.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
      return "eyJhbGciOiJub25lIn0.\(payload).signature"
    }
    // The whole file, or just its token, name the same account. Another workspace of the same person is another account.
    let whole = Account(Data(#"{"tokens":{"access_token":"\#(token("anna", "home"))","account_id":"home"}}"#.utf8))!, bare = Account(Data(token("anna", "home").utf8))!
    precondition(whole.id == bare.id && whole.name == "anna@example.com" && whole.plan == "Pro" && bare.workspace == "home" && !whole.isExpired)
    precondition(Account(Data("nothing useful".utf8)) == nil && Account(Data(#"{"tokens":{}}"#.utf8)) == nil)
    precondition(Account(["access_token": token("anna", "home", expires: -1)])!.isExpired)

    let before = Accounts.load()
    var accounts = Accounts()
    accounts.add(whole)
    accounts.add(Account(["access_token": token("anna", "work")])!)
    accounts.add(Account(["access_token": token("ben", "home")])!)
    precondition(accounts.all.count == 3 && accounts.current?.name == "ben@example.com")
    // Importing an account again renews it in place.
    let renewed = Account(["access_token": token("anna", "home", note: "renewed")])!
    accounts.add(renewed)
    precondition(accounts.all.count == 3 && accounts.all[0].token == renewed.token && accounts.current?.id == whole.id)
    // Editing one keeps its place, and the choice.
    accounts.use(accounts.all[2])
    accounts.replace(renewed, with: whole)
    precondition(accounts.all.count == 3 && accounts.all[0].token == whole.token && accounts.current?.name == "ben@example.com")
    // It may become somebody else, or the same as another one. Nobody is listed twice.
    var edited = accounts
    edited.replace(edited.all[2], with: Account(["access_token": token("dora", "home")])!)
    precondition(edited.all.count == 3 && edited.current?.name == "dora@example.com")
    edited.replace(edited.all[2], with: whole)
    precondition(edited.all.map(\.workspace) == ["work", "home"] && edited.current?.id == whole.id)
    // The choice survives a restart. Without the chosen one, the first takes over.
    accounts.use(accounts.all[1])
    try! accounts.save()
    accounts = Accounts.load()
    precondition(accounts.all.count == 3 && accounts.current?.workspace == "work")
    accounts.remove(accounts.current!)
    precondition(accounts.current?.id == whole.id)

    // Both windows of a plan are told apart. What counts is the one that runs out first, and of two empty ones the last to fill up again.
    func quota(_ short: Double, _ week: Double) -> Quota {
      Quota(["primary_window": ["used_percent": short, "limit_window_seconds": 18_000, "reset_after_seconds": 60] as Message,
             "secondary_window": ["used_percent": week, "limit_window_seconds": 604_800, "reset_at": Date().timeIntervalSince1970 + 9 * 86_400] as Message])!
    }
    precondition(quota(37, 20).windows.map(\.name) == ["5 小时", "每周"] && quota(37, 20).tightest.text == "还剩 63%")
    precondition(quota(37, 92).tightest.name == "每周" && quota(37, 92).tightest.isLow)
    precondition(quota(100, 100).tightest.name == "每周" && quota(100, 100).tightest.text == "已用完" && quota(100, 100).tightest.reset?.hasSuffix("重置") == true)
    precondition(Quota(["primary_window": ["used_percent": 5, "reset_at": 1]])?.tightest.reset == nil && Quota([:]) == nil)

    // What earlier versions stored is still understood.
    try! Data(#"{"tokens":{"access_token":"\#(token("carl", "home"))","account_id":"home"}}"#.utf8).write(to: appFile("auth.json"))
    precondition(Accounts.load().current?.name == "carl@example.com")
    try! before.save()
  }

  static func hearing() {
    let ear = Ear()
    var now = Date(), changes = [Ear.State]()
    ear.onChange = { changes.append(ear.state) }
    /// The loudest sample of the last piece, after `seconds` of a sound.
    func play(_ seconds: Double, _ peak: Double = 0.0006, isEchoing: Bool = false) -> Double {
      (0..<Int((seconds * 10).rounded())).reduce(0) { _, _ in
        now += 0.1
        let data = ear.listen(to: Microphone.sound(peak), isEchoing: isEchoing, at: now)
        return data?.withUnsafeBytes { Double($0.bindMemory(to: Int16.self).map { abs(Int($0)) }.max()!) / 32767 } ?? 0
      }
    }
    precondition(play(0.1, 0.3) == 0 && ear.state == .closed)
    ear.open(at: now)

    // Quiet, whispered and loud voices all come out alike, and an empty room stays quiet.
    precondition(play(1) < 0.02 && changes == [.listening], "\(changes)")
    for peak in [0.03, 0.012, 0.9, 0.03] {
      precondition((0.2...0.96).contains(play(4, peak)) && ear.state == .hearing && ear.loudness > 0.5, "\(peak): \(ear.report)")
      precondition(play(1) < 0.02 && ear.state == .waiting && ear.loudness == 0)
    }

    // Whoever gets no answer is told so. An answer, or work in progress, settles it. A cough asks for nothing.
    ear.check(isBusy: false, at: now)
    precondition(ear.state == .waiting)
    _ = play(10)
    ear.check(isBusy: false, at: now)
    precondition(ear.state == .unanswered)
    ear.answered()
    precondition(ear.state == .listening)
    (_, _) = (play(1, 0.03), play(1))
    ear.check(isBusy: true, at: now)
    precondition(ear.state == .listening)
    changes = []
    (_, _) = (play(0.2, 0.03), play(1))
    precondition(changes == [.hearing, .listening], "\(changes)")

    // The assistant's own voice is not the user's. A microphone that falls silent altogether is noticed.
    precondition(play(1, 0.3, isEchoing: true) == 0 && ear.state == .reading)
    _ = play(0.5)
    precondition(ear.state == .listening)
    ear.check(isBusy: true, at: now + 3)
    precondition(ear.state == .deaf)
    _ = play(0.1)
    precondition(ear.state == .listening)

    // What is drawn: a second of voice, then half a second without.
    (_, _) = (play(1, 0.03), play(0.5))
    let spoken = Int(ear.position(at: now - 1)), quiet = Int(ear.position(at: now - 0.2))
    precondition(ear.level(spoken..<spoken + 3) > 0.5 && ear.level(quiet..<quiet + 3) < 0.11 && ear.level(-3..<0) == 0)
  }

  static func conversation() {
    let session = Session()
    (session.accounts, session.speaksReplies, session.showOverlay, session.keepsDives, session.outlivesApp) = (Accounts(), true, true, true, false)
    session.accounts.add(Account(["access_token": "offline-test"])!)
    session.start()
    func receive(_ json: String) { Peer.current?.onEvent(.message(json)) }
    func results() -> [String] {
      recent().compactMap { (Message(json: Data($0.utf8))?["results"] as? [Message])?.first?["status"] as? String }
    }
    receive(#"{"type":"session.created"}"#)
    precondition(session.ready && session.status == "正在聆听" && Pulse.felt == [.thump])

    // Nobody has asked for anything yet, so it has nothing to say.
    let greeting = #""command":{"type":"computer.ink","tool":"text1","points":["24,220"],"text":"请问需要我帮你做什么？"}"#
    receive(#"{"type":"computer.commands","updates":[{"op":"begin","command_id":"g","command_type":"computer.ink","preview":{"tool":"text1","points":["24,220"],"text":"请问"}},{"op":"ready","command_id":"g","input_video_capture_ntp_ms":2,\#(greeting)}]}"#)
    precondition(results() == ["succeeded"] && session.call?.overlay?.ink.marks.isEmpty == true && SiriSentence.text != "请问需要我帮你做什么？" && session.dive?.entries.isEmpty == true)

    // The user sees that they are heard, and that an answer is on its way, until there is one.
    func speak(_ peak: Double, _ pieces: Int) {
      for _ in 0..<pieces { Microphone.send?(Microphone.sound(peak)) }
      wait(0.05)
    }
    speak(0.03, 6)
    precondition(session.status == "听到你在说话")
    speak(0.0006, 8)
    precondition(session.status == "听到了，等待回应")

    // An active task is announced by its request until a title exists. The outcome is read aloud.
    receive(#"{"type":"memory.update","update":{"update_id":"u","base_revision":0,"upsert_tasks":[{"id":1,"title":"","request":"打开设置","state":"active"}]}}"#)
    precondition(session.status == "打开设置" && session.ear.state == .listening)
    speak(0.03, 6)
    precondition(session.status == "听到你在说话")  // even in the middle of a task
    speak(0.0006, 8)
    precondition(session.status == "打开设置")
    receive(#"{"type":"memory.update","update":{"update_id":"v","base_revision":1,"upsert_tasks":[{"id":1,"title":"已打开设置","state":"done","hidden":true}]}}"#)
    precondition(session.status == "已打开设置" && SiriSentence.text == "已打开设置")
    precondition(recent().filter { $0.contains("memory.updated") }.count == 2)

    // A preview whose command turns out to be stale is withdrawn and reported. One that is still current stays.
    let ink = #""command":{"type":"computer.ink","tool":"pen","points":["1,1","9,9"]}"#
    receive(#"{"type":"computer.commands","updates":[{"op":"begin","command_id":"a","command_type":"computer.ink","preview":{"tool":"pen","points":["1,1"]}},{"op":"delta","command_id":"a","field":"points","append":["9,9"]}]}"#)
    receive(#"{"type":"computer.commands","updates":[{"op":"ready","command_id":"a","input_video_capture_ntp_ms":1,\#(ink)}]}"#)
    precondition(session.call?.overlay?.ink.marks.isEmpty == true && results() == ["skipped"])
    receive(#"{"type":"computer.commands","updates":[{"op":"ready","command_id":"b","input_video_capture_ntp_ms":2,\#(ink)}]}"#)
    precondition(session.call?.overlay?.ink.marks.count == 1 && results() == ["succeeded"])
    wait(0.6)  // a drawing is noted once it can be seen

    // It opens an app with a hotkey and a name. Only the name that comes right after counts, any other text is typed.
    let now = UInt64((Date().timeIntervalSince1970 + 2_208_988_800) * 1000), opening = #"{"type":"computer.hotkey","name":"open_app"}"#, name = #"{"type":"computer.text","text":"设置"}"#
    func command(_ json: String, seen: UInt64 = now) -> String { #"{"op":"ready","command_id":"o","input_video_capture_ntp_ms":\#(seen),"command":\#(json)}"# }
    receive(#"{"type":"computer.commands","updates":["# + [command(opening), command(name), command(opening), command(name, seen: 1), command(name)].joined(separator: ",") + "]}")
    wait(1.2)
    let seen = recent().filter { !$0.contains("command.results") }
    precondition(seen.first == "open com.apple.Preferences" && seen.dropFirst().first == "key+E3", "\(seen)")

    // With nothing left to do it hangs up, since every second on the line counts. It thinks aloud all the time, which is no reason to stay.
    func quiet(_ seconds: Double) {
      for _ in 0..<Int(seconds * 10) {
        Microphone.send?(Microphone.sound())
        wait(0.1)
      }
    }
    session.speaker.stop()  // it would wait for the simulator to have said everything
    let line = Peer.current, thought = #"{"type":"memory.update","update":{"update_id":"t","base_revision":2,"upsert_tasks":[]}}"#
    quiet(3)
    receive(thought)
    precondition(Peer.current === line && session.since != nil)
    quiet(5)
    precondition(Peer.current !== line && recent().contains { $0.contains("session.close") } && session.active && session.since == nil && (8...13).contains(session.spent), "\(session.spent) speaking \(session.speaker.isSpeaking) ear \(session.ear.state) \(session.status) \(session.logs.prefix(3))")
    precondition(session.status == "待命中，说话就接通" && Peer.current?.voice.isHeld == false)

    // A cough does not bring it back, a word does, and nothing of it is lost. It is told what happened before.
    speak(0.03, 2)
    speak(0.0006, 8)
    precondition(Peer.current?.voice.isHeld == false)
    speak(0.03, 6)
    precondition(Peer.current?.voice.isHeld == true && Peer.current?.voice.isOpen == false && session.status == "听到你在说话", "\(String(describing: Peer.current?.voice.isHeld)) \(session.status) \(session.ear.state) \(session.logs.prefix(4))")
    receive(#"{"type":"session.created"}"#)
    speak(0.0006, 8)
    precondition(Peer.current?.voice.isOpen == true && session.since != nil && Pulse.felt == [.thump, .thump])
    precondition(session.dive?.minutes.hasPrefix("- User asked: 打开设置\n- Outcome: 已打开设置") == true, session.dive?.minutes ?? "")

    // While it is busy it stays, for as long as it takes, but not to wait for an answer.
    receive(#"{"type":"memory.update","update":{"update_id":"w","base_revision":0,"upsert_tasks":[{"id":1,"title":"设闹钟","request":"设个闹钟","state":"active"}]}}"#)
    let busy = Peer.current
    quiet(8)
    precondition(Peer.current === busy && session.status == "设闹钟")
    receive(#"{"type":"computer.commands","updates":["# + command(#"{"type":"computer.hotkey","name":"wait_for_user"}"#) + "]}")
    precondition(results() == ["succeeded"])
    quiet(8)
    precondition(Peer.current !== busy && session.dive?.entries.suffix(2).map(\.text) == ["设个闹钟", "设闹钟"])
    speak(0.03, 6)
    receive(#"{"type":"session.created"}"#)

    // The user decides how long it stays, within limits.
    session.patience = 1
    defer { UserDefaults.standard.removeObject(forKey: "patience") }
    speak(0.0006, 8)
    receive(#"{"type":"memory.update","update":{"update_id":"x","base_revision":0,"upsert_tasks":[{"id":1,"title":"好了","request":"好","state":"done"}]}}"#)
    let brief = Peer.current
    quiet(2)
    precondition(Peer.current === brief)
    quiet(2.5)
    precondition(Peer.current !== brief)
    speak(0.03, 6)
    receive(#"{"type":"session.created"}"#)

    // The assistant asks, and stops when it is refused.
    receive(#"{"type":"computer.commands","updates":[{"op":"ready","command_id":"c","input_video_capture_ntp_ms":2,"command":{"type":"computer.confirm","at":{"x":{"absolute":96},"y":{"absolute":424}},"ms":1500,"action":"删除"}}]}"#)
    precondition(session.question?.text == "要让助手“删除”吗？" && Pulse.felt == [.thump, .thump, .alarm])  // listening, done, asking
    session.accounts = Accounts()  // or the app would look up the quota
    session.call?.decide(false)
    precondition(!session.active && results() == ["failed"])

    // All of it can be read back afterwards, until it is deleted.
    let dive = session.dives[0]
    precondition(dive.entries.map(\.kind) == [.request, .result, .step, .step, .step, .request, .stage, .request, .reply, .decision], "\(dive.entries)")
    precondition(dive.entries.filter { $0.kind == .step }.map(\.text) == ["画标注", "打开设置", "输入“设置”"])
    precondition(dive.title == "打开设置" && dive.outcome == "已打开设置" && Dive.all().first == dive)
    session.delete(dive)
    precondition(session.dives.first != dive && Dive.all().first != dive)

    // A dive that never got going leaves nothing behind.
    session.accounts.add(Account(["access_token": "offline-test"])!)
    session.start()
    session.accounts = Accounts()
    session.stop(error: "连接失败")
    precondition(session.failure == "连接失败" && session.dives.first != dive && !Dive.all().contains { $0.outcome == "连接失败" })
  }
}
