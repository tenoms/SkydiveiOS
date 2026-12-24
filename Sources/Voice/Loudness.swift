import AVFoundation

/// Brings a synthetic voice to the loudness of a podcast. The synthesizers leave plenty of room above theirs, which is lost at a low volume.
/// The limiter that comes with the system adds the gain, and keeps the peaks from distorting.
final class Loudness {
  static let target: Float = -15, most: Float = 15  // dB: of the words in full scale, and to add at most
  let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
    componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
  private(set) var gain: Float = 0  // dB
  private var power: Float = 0, slices: Float = 0  // of everything heard so far that was not a pause

  /// Takes the next piece into account, before it is played.
  func hear(_ pcm: AVAudioPCMBuffer) {
    guard let samples = pcm.floatChannelData?[0] else { return }
    let slice = Int(pcm.format.sampleRate / 50)
    for start in stride(from: 0, to: Int(pcm.frameLength) - slice + 1, by: slice) {
      let mean = (start..<start + slice).reduce(Float(0)) { $0 + samples[$1] * samples[$1] } / Float(slice)
      if mean > 1e-5 { (power, slices) = (power + mean, slices + 1) }  // -50 dB
    }
    guard slices > 0 else { return }
    gain = max(0, min(Self.most, Self.target - 10 * log10(power / slices)))
    AudioUnitSetParameter(limiter.audioUnit, kLimiterParam_PreGain, kAudioUnitScope_Global, 0, gain, 0)
  }
}
