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
    annotations()
    actions()
    conversation()
    speech()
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
    let phone = PhoneActions(video: screen.video, enabled: true)
    func run(_ cmds: Message..., expecting outcome: PhoneActions.Outcome = .done) {
      cmds.forEach { precondition(phone.execute($0, captured: Date().timeIntervalSince1970) == outcome, "\($0)") }
    }
    func move(_ x: Int, _ y: Int) -> Message { ["type": "computer.move", "x": ["absolute": x], "y": ["absolute": y]] }
    let click: Message = ["type": "computer.click", "button": "left"], drag: Message = ["type": "computer.drag"], release: Message = ["type": "computer.release"]

    // A swipe and a tap delivered in the same instant must not overlap.
    run(move(192, 636), drag, move(192, 212), release, move(96, 424), click)
    wait(0.1)
    precondition(events.count > 1 && !events.contains { $0.hasPrefix("up") }, "the swipe was rushed")
    wait(phone.remaining + 0.1)
    precondition(recent() == ["down 0.50,0.75", "move 0.50,0.25", "up 0.50,0.25", "down 0.25,0.50", "up 0.25,0.50"])

    // Text is pasted before the Return that follows it. Held modifiers apply to the next key.
    run(["type": "computer.text", "text": "你好"], ["type": "computer.press", "key": "enter"])
    wait(phone.remaining + 0.1)
    precondition(recent() == ["key+E3", "key+19", "key-19", "key-E3", "key+28", "key-28"])
    run(["type": "computer.hold", "key": "cmd"])
    precondition(phone.heldModifiers == ["cmd"])
    run(["type": "computer.press", "character": "a"], release, ["type": "computer.press", "character": "7"])
    precondition(phone.heldModifiers.isEmpty)
    wait(phone.remaining + 0.1)
    precondition(recent() == ["key+E3", "key+04", "key-04", "key-E3", "key+24", "key-24"])
    run(["type": "computer.press", "key": "volume_up"], ["type": "computer.press", "key": "lock"], expecting: .invalid)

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

  static func conversation() {
    let session = Session()
    (session.auth, session.speaksReplies, session.showOverlay) = (Account(Data(#"{"tokens":{"access_token":"offline-test"}}"#.utf8)), true, true)
    session.start()
    func receive(_ json: String) { Peer.current?.onEvent(.message(json)) }
    func results() -> [String] {
      recent().compactMap { (Message(json: Data($0.utf8))?["results"] as? [Message])?.first?["status"] as? String }
    }
    receive(#"{"type":"session.created"}"#)
    precondition(session.ready && session.status == "正在聆听")

    // An active task is announced by its request until a title exists. The outcome is read aloud.
    receive(#"{"type":"memory.update","update":{"update_id":"u","base_revision":0,"upsert_tasks":[{"id":1,"title":"","request":"打开设置","state":"active"}]}}"#)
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

    // The assistant asks, and stops when it is refused.
    receive(#"{"type":"computer.commands","updates":[{"op":"ready","command_id":"c","input_video_capture_ntp_ms":2,"command":{"type":"computer.confirm","message":"删除？"}}]}"#)
    precondition(session.question?.text == "删除？")
    session.auth = nil  // or the app would look up the quota
    session.call?.decide(false)
    precondition(!session.active && results() == ["failed"])
  }
}
