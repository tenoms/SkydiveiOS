import Foundation

/// Listens to the microphone ahead of the service, and knows what became of the user's voice: the service only ever answers, it never
/// says that it heard something. The phone also records speech so quietly that the service can miss it, so every voice is brought to
/// the same loudness here.
@MainActor final class Ear: ObservableObject {
  enum State: String, Codable { case closed, listening, hearing, waiting, unanswered, reading, deaf }

  static let slice = 480  // 20 ms at 24 kHz
  @Published private(set) var state = State.closed
  var onChange: () -> Void = {}

  /// How loud each of the latest slices was, from 0 to 1, for whoever draws them.
  private var levels = [Float](), total = 0, end = Date.distantPast
  private var room: Float = 0.001, peak: Float = 0, gain: Float = 12, applied: Float = 4  // the background noise, and the voice above it
  private var isSpeech = false, streak = 0, spoken = 0  // slices with a voice in a row, or without one if negative; and since it began
  private var lastSound = Date(), lastWords = Date()

  /// Whether the user says something. Anything shorter than 0.3 s was a cough.
  var isSpoken: Bool { state == .hearing && spoken > 15 }

  func open(at now: Date = Date()) {
    (lastSound, isSpeech, streak) = (now, false, 0)
    turn(.listening)
  }
  func close() { turn(.closed) }

  /// The service did something, so it has heard the user.
  func answered() { if state == .waiting || state == .unanswered { turn(.listening) } }

  /// Notices what does not happen: no sound from the microphone, or no answer.
  func check(isBusy: Bool, at now: Date = Date()) {
    if state != .closed, now.timeIntervalSince(lastSound) > 2 { return turn(.deaf) }
    guard state == .waiting else { return }
    if isBusy { turn(.listening) } else if now.timeIntervalSince(lastWords) > 10 { turn(.unanswered) }
  }

  /// Takes in a piece of 16-bit speech and returns it evened out, or nothing while the microphone only picks up the assistant.
  func listen(to data: Data, isEchoing: Bool = false, at now: Date = Date()) -> Data? {
    guard state != .closed else { return nil }
    lastSound = now
    var samples = data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
    if isEchoing { (isSpeech, streak) = (false, 0) }
    let heard = stride(from: 0, to: samples.count, by: Self.slice).map { isEchoing ? 0 : even(&samples, $0..<min($0 + Self.slice, samples.count)) }
    // The pieces arrive in bursts. This tells when each slice was really spoken.
    let due = end + Double(heard.count) * 0.02, drift = now.timeIntervalSince(due), isNew = abs(drift) > 0.25
    (levels, total, end) = (isNew ? heard : (levels + heard).suffix(400), total + heard.count, isNew ? now : due + drift * 0.1)

    switch state {
    case _ where isEchoing: turn(.reading)
    case _ where isSpeech: turn(.hearing)
    case .hearing:
      lastWords = now
      turn(isSpoken ? .waiting : .listening)
    case .reading, .deaf: turn(.listening)
    default: break
    }
    return isEchoing ? nil : samples.withUnsafeBytes { Data($0) }
  }

  /// Brings one slice to the usual loudness, and returns how loud it is now.
  private func even(_ samples: inout [Int16], _ range: Range<Int>) -> Float {
    var sum: Float = 0, top: Float = 0.0001
    for i in range {
      let x = abs(Float(samples[i])) / 32768
      (sum, top) = (sum + x * x, max(top, x))
    }
    let level = (sum / Float(range.count)).squareRoot(), isVoice = level > max(0.0012, room * 3.2)
    room = min(0.02, max(0.0002, level < room ? room + (level - room) * 0.2 : room * 1.004))  // sinks quickly, rises slowly
    streak = isVoice ? max(1, streak + 1) : min(-1, streak - 1)
    if isVoice {
      (peak, spoken) = (max(top, peak * 0.985), isSpeech ? spoken + 1 : streak)
      gain = min(24, max(1, min(0.5 / peak, gain * 1.03)))
    }
    if streak >= 5 { isSpeech = true } else if streak <= -35 { isSpeech = false }  // 0.1 s to begin, 0.7 s to end

    // Between words the room is kept down. Nothing is ever pushed past full scale.
    let wanted = min(isVoice || isSpeech ? gain : gain / 3, 0.9 / top), from = min(applied, 0.95 / top)
    for (n, i) in range.enumerated() { samples[i] = Int16(Float(samples[i]) * (from + (wanted - from) * Float(n + 1) / Float(range.count))) }
    applied = wanted
    return min(isVoice ? 1 : 0.1, level * gain * 4.5)
  }

  private func turn(_ new: State) {
    guard new != state else { return }
    if new == .closed || new == .deaf { levels = [] }
    state = new
    onChange()
  }
}

// MARK: What there is to see

extension Ear {
  /// All of it, for the app when the call runs in a process of its own.
  struct Sound: Codable { let state: State, levels: [Float], total: Int, end: Date }
  var sound: Sound {
    get { Sound(state: state, levels: levels, total: total, end: end) }
    set {
      (levels, total, end) = (newValue.levels, newValue.total, newValue.end)
      if state != newValue.state { state = newValue.state }
    }
  }
  /// Of the user's voice right now, 0...1.
  var loudness: Float { state == .hearing ? levels.suffix(5).max() ?? 0 : 0 }
  /// How many slices had been spoken at that moment.
  func position(at time: Date) -> Double { Double(total) + time.timeIntervalSince(end) / 0.02 }
  /// How loud the loudest of these slices is. Those not heard, or long forgotten, are silent.
  func level(_ slices: Range<Int>) -> Float {
    let forgotten = total - levels.count
    return slices.reduce(0) { $1 >= forgotten && $1 < total ? max($0, levels[$1 - forgotten]) : $0 }
  }
  /// For the log.
  var report: String { String(format: "最响 %.0f dB，放大 %.0f 倍", 20 * log10(max(peak, 0.0001)), gain) }
}

extension Ear.State {
  var needsAttention: Bool { self == .deaf || self == .unanswered }

  var text: String {
    switch self {
    case .closed: return "麦克风已静音"
    case .listening: return "正在聆听"
    case .hearing: return "听到你在说话"
    case .waiting: return "听到了，等待回应"
    case .unanswered: return "没有等到回应"
    case .reading: return "正在朗读"
    case .deaf: return "麦克风没有声音"
    }
  }

  /// What the user can do about it.
  var advice: String? {
    switch self {
    case .closed: return "点下面的麦克风，继续说话"
    case .unanswered: return "请再说一次。一直这样的话，结束后重新开始"
    case .reading: return "读完继续听，碰一下屏幕可以打断"
    case .deaf: return "正在重新打开，可能有别的 App 占用了它"
    default: return nil
    }
  }
}
