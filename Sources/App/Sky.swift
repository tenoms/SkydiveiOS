import CoreMotion
import MetalKit
import SwiftUI

/// The sky behind everything: a sea of cloud to float above, and to fall through once the assistant is called. Above it hangs a
/// ball of glass, which is the button. The way down leads through it.
struct Sky: UIViewRepresentable {
  /// Waiting for the user, on the way to the assistant, and in its company.
  enum Pace { case floating, falling, gliding }

  /// Where the ball is, in a view of this size.
  static func ball(in size: CGSize) -> CGRect { CGRect(x: size.width / 2 - 60, y: size.height * 0.635 - 60, width: 120, height: 120) }

  let pace: Pace, isCovered: Bool, isTouched: Bool
  let loudness: () -> Float
  @Environment(\.colorScheme) private var scheme

  func makeUIView(context: Context) -> SkyView { SkyView() }
  func updateUIView(_ view: SkyView, context: Context) { (view.pace, view.isCovered, view.isTouched, view.loudness, view.isDark) = (pace, isCovered, isTouched, loudness, scheme == .dark) }
}

/// Draws the clouds into a small picture that gains detail from frame to frame, then that picture onto the screen.
/// It watches what this costs: the phone has to stay quick to the touch, whatever the weather.
final class SkyView: MTKView {
  var pace = Sky.Pace.floating, isDark = false, isTouched = false, loudness: () -> Float = { 0 }
  var isCovered = false { didSet { rest() } }
  private var tools: SkyTools?, picture: MTLTexture?
  private var scene = SkyTools.Scene(), palette = [SIMD3<Float>](), speed: Float = 0, last = CACurrentMediaTime()
  private var detail = 0.5, cost = 0.0  // cloud pixels per point, and the seconds a frame takes the GPU
  private let motion = CMMotionManager()
  private var hand = SIMD2<Float>(), sway: Float = 0  // which way it is held, and how much that is changing
  private var isAway = UIApplication.isAway { didSet { rest() } }

  init() {
    super.init(frame: .zero, device: MTLCreateSystemDefaultDevice())
    (autoResizeDrawable, alpha, motion.deviceMotionUpdateInterval) = (false, 0, 0.05)
    for (moment, isAway) in [(UIApplication.didEnterBackgroundNotification, true), (UIApplication.willEnterForegroundNotification, false)] {
      NotificationCenter.default.addObserver(forName: moment, object: nil, queue: .main) { [weak self] _ in self?.isAway = isAway }
    }
    DispatchQueue.global(qos: .userInitiated).async { [weak self, device] in
      let tools = device?.makeDefaultLibrary().flatMap(SkyTools.init)
      if tools == nil { appLog.error("The sky cannot be drawn: no access to the GPU, or no shader") }
      DispatchQueue.main.async {
        self?.tools = tools
        UIView.animate(withDuration: 0.6) { self?.alpha = 1 }
      }
    }
    rest()
  }
  required init(coder: NSCoder) { fatalError() }

  /// Stops altogether while nobody can see it.
  private func rest() {
    isPaused = isCovered || isAway
    isPaused ? motion.stopDeviceMotionUpdates() : motion.startDeviceMotionUpdates()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    (drawableSize, picture) = (bounds.size, nil)  // clouds have no edges that would need more
    let ball = Sky.ball(in: bounds.size)
    scene.orb = SIMD2(Float(1 - 2 * ball.midY / bounds.height), Float(ball.height / bounds.height))
  }

  override func draw(_ rect: CGRect) {
    guard let tools, let device, min(bounds.width, bounds.height) >= 10, let buffer = tools.queue.makeCommandBuffer() else { return }
    advance()
    let isNew = picture == nil
    if isNew {
      let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: Int(bounds.width * detail), height: Int(bounds.height * detail), mipmapped: false)
      (plan.usage, plan.storageMode) = ([.renderTarget, .shaderRead], .private)
      (picture, scene.fresh) = (device.makeTexture(descriptor: plan), 1)
    }
    guard let picture else { return }
    let pass = MTLRenderPassDescriptor()
    (pass.colorAttachments[0].texture, pass.colorAttachments[0].loadAction) = (picture, isNew ? .clear : .load)  // new memory may hold anything
    tools.paint(scene, palette, with: tools.clouds, from: tools.grain, in: pass, CGSize(width: picture.width, height: picture.height), buffer)
    guard let screen = currentRenderPassDescriptor, let drawable = currentDrawable else { return }
    tools.paint(scene, palette, with: tools.screen, from: picture, in: screen, drawableSize, buffer)
    buffer.present(drawable)
    buffer.addCompletedHandler { [weak self] done in
      let seconds = done.gpuEndTime - done.gpuStartTime
      DispatchQueue.main.async { self?.adapt(to: seconds) }
    }
    buffer.commit()
  }

  /// Moves everything a little closer to where it is heading.
  private func advance() {
    let now = CACurrentMediaTime(), step = Float(min(0.1, now - last)), isStill = UIAccessibility.isReduceMotionEnabled
    last = now
    func share(_ rate: Float) -> Float { 1 - exp(-step * rate) }
    let fall: Float = pace == .floating ? 0 : 1, light = Daylight(isDark: isDark).palette

    scene.fall += (fall - scene.fall) * (isStill ? 1 : share(pace == .floating ? 2.6 : 1.7))
    speed += ([.floating: 0, .falling: 2.4, .gliding: 0.4][pace]! - speed) * share(1.4)
    scene.glow += (loudness() - scene.glow) * share(9)
    scene.flare += ((isTouched ? 1 : 0) - scene.flare) * share(isTouched ? 12 : 4)
    palette = palette.isEmpty ? light : zip(palette, light).map { $0 + ($1 - $0) * share(2.2) }
    (scene.fresh, scene.turn) = (share(3.5 + 6.5 * speed), (scene.turn + 0.618034).truncatingRemainder(dividingBy: 1))
    // Left alone, the clouds drift by less than half a point a frame. Only what moves faster is worth more.
    preferredFramesPerSecond = abs(fall - scene.fall) > 0.02 ? 60 : scene.flare > 0.02 || scene.glow > 0.02 || sway > 0.003 ? 30 : 20
    guard !isStill else { return }
    (scene.time, scene.depth) = (scene.time + step, scene.depth + step * speed)
    if let gravity = motion.deviceMotion?.gravity {
      let held = SIMD2(Float(gravity.x), Float(gravity.z))
      hand = hand == .zero ? held : hand + (held - hand) * share(0.5)  // however the phone is held soon counts as straight
      let lean = (held - hand) * 0.16 - scene.tilt
      (scene.tilt, sway) = (scene.tilt + lean * share(6), simd_length(lean))
    }
  }

  /// Rather a softer sky than a phone that lags.
  private func adapt(to seconds: Double) {
    cost += (seconds - cost) * 0.04
    guard cost > 0.006, detail > 0.2 else { return }
    appLog.notice("The sky took \(self.cost * 1000, format: .fixed(precision: 1)) ms a frame at \(self.detail, format: .fixed(precision: 2))")
    (detail, cost, picture) = (detail * 0.8, 0, nil)
  }
}
