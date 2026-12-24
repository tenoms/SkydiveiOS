import AudioToolbox

/// What the phone tells the hand. The user is usually in another app by then, where UIKit's own feedback stays silent.
enum Pulse: SystemSoundID {
  case tick = 1519  // noticed
  case thump = 1520  // your turn: the assistant is listening, or done
  case alarm = 1521  // look here: it has a question, or something went wrong

  func play() { AudioServicesPlaySystemSound(rawValue) }
}
