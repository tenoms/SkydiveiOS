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
  /// Matches the struct in Sky.metal, field for field.
  private struct Scene {
    var size = SIMD2<Float>(), tilt = SIMD2<Float>(), orb = SIMD2<Float>()  // of the ball: the height of its middle, from -1 to 1, and its radius
    var time: Float = 0, depth: Float = 0, fall: Float = 0, glow: Float = 0, fresh: Float = 1, flare: Float = 0, turn: Float = 0
  }

  var pace = Sky.Pace.floating, isDark = false, isTouched = false, loudness: () -> Float = { 0 }
  var isCovered = false { didSet { rest() } }
  private var tools: SkyTools?, picture: MTLTexture?
  private var scene = Scene(), palette = [SIMD3<Float>](), speed: Float = 0, last = CACurrentMediaTime()
  private var detail = 0.5, cost = 0.0  // cloud pixels per point, and the seconds a frame takes the GPU
  private let motion = CMMotionManager()
  private var hand = SIMD2<Float>(), sway: Float = 0  // which way it is held, and how much that is changing
  private var isAway = false { didSet { rest() } }

  init() {
    super.init(frame: .zero, device: MTLCreateSystemDefaultDevice())
    (autoResizeDrawable, alpha, motion.deviceMotionUpdateInterval) = (false, 0, 0.05)
    for (moment, isAway) in [(UIApplication.didEnterBackgroundNotification, true), (UIApplication.willEnterForegroundNotification, false)] {
      NotificationCenter.default.addObserver(forName: moment, object: nil, queue: .main) { [weak self] _ in self?.isAway = isAway }
    }
    DispatchQueue.global(qos: .userInitiated).async { [weak self, device] in
      let tools = device.flatMap(SkyTools.init)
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
    paint(tools.clouds, from: tools.grain, in: pass, CGSize(width: picture.width, height: picture.height), buffer)
    guard let screen = currentRenderPassDescriptor, let drawable = currentDrawable else { return }
    paint(tools.screen, from: picture, in: screen, drawableSize, buffer)
    buffer.present(drawable)
    buffer.addCompletedHandler { [weak self] done in
      let seconds = done.gpuEndTime - done.gpuStartTime
      DispatchQueue.main.async { self?.adapt(to: seconds) }
    }
    buffer.commit()
  }

  private func paint(_ pipeline: MTLRenderPipelineState, from texture: MTLTexture, in pass: MTLRenderPassDescriptor, _ size: CGSize, _ buffer: MTLCommandBuffer) {
    guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
    scene.size = SIMD2(Float(size.width), Float(size.height))
    encoder.setRenderPipelineState(pipeline)
    encoder.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
    encoder.setFragmentBytes(palette, length: MemoryLayout<SIMD3<Float>>.stride * palette.count, index: 1)
    encoder.setFragmentTexture(texture, index: 0)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
  }

  /// Moves everything a little closer to where it is heading.
  private func advance() {
    let now = CACurrentMediaTime(), step = Float(min(0.1, now - last)), isStill = UIAccessibility.isReduceMotionEnabled
    last = now
    func share(_ rate: Float) -> Float { 1 - exp(-step * rate) }
    let fall: Float = pace == .floating ? 0 : 1, light = Daylight.palette(isDark: isDark)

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

/// What the GPU needs to draw the sky. Takes a moment to prepare.
private struct SkyTools {
  let queue: MTLCommandQueue, clouds: MTLRenderPipelineState, screen: MTLRenderPipelineState, grain: MTLTexture

  init?(_ device: MTLDevice) {
    let side = 128, block = MTLTextureDescriptor()
    (block.textureType, block.pixelFormat, block.width, block.height, block.depth) = (.type3D, .r8Unorm, side, side, side)
    (block.usage, block.storageMode) = ([.shaderRead, .shaderWrite], .private)
    func pipeline(_ name: String, _ format: MTLPixelFormat, adds: Bool, _ library: MTLLibrary) throws -> MTLRenderPipelineState {
      let plan = MTLRenderPipelineDescriptor(), target = plan.colorAttachments[0]!
      (plan.vertexFunction, plan.fragmentFunction) = (library.makeFunction(name: "skyVertex"), library.makeFunction(name: name))
      (target.pixelFormat, target.isBlendingEnabled, target.sourceRGBBlendFactor, target.destinationRGBBlendFactor) = (format, adds, .sourceAlpha, .oneMinusSourceAlpha)
      return try device.makeRenderPipelineState(descriptor: plan)
    }
    guard let library = device.makeDefaultLibrary(), let bake = library.makeFunction(name: "skyGrain").flatMap({ try? device.makeComputePipelineState(function: $0) }),
          let clouds = try? pipeline("skyClouds", .rgba16Float, adds: true, library), let screen = try? pipeline("skyScreen", .bgra8Unorm, adds: false, library),
          let queue = device.makeCommandQueue(), let grain = device.makeTexture(descriptor: block),
          let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeComputeCommandEncoder() else { return nil }
    (self.queue, self.clouds, self.screen, self.grain) = (queue, clouds, screen, grain)
    encoder.setComputePipelineState(bake)
    encoder.setTexture(grain, index: 0)
    encoder.dispatchThreadgroups(MTLSize(width: side / 8, height: side / 8, depth: side / 8), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 8))
    encoder.endEncoding()
    buffer.commit()
  }
}

/// The colours outside: straight up, at the horizon and straight down, the sunny and the shady side of a cloud, and the stars.
enum Daylight {
  private static let dawn = colours(0x24386F, 0xF0A58F, 0xE8C6CF, 0xFFE9DC, 0x9C93BE, 0), day = colours(0x0F4FAE, 0x8CC8F2, 0x7DBDF0, 0xFFFFFF, 0x8FB4DE, 0)
  private static let dusk = colours(0x231F58, 0xEE8465, 0xF0A98C, 0xFFD2AE, 0x8A6A9C, 0), night = colours(0x050A20, 0x2A4684, 0x070E28, 0x7083BC, 0x162248, 0xFFFFFF)
  private static let hours = [(4.5, dusk), (6.5, dawn), (8.5, day), (16.5, day), (18.5, dusk)]

  /// Night whenever the phone is set to dark. Otherwise by the clock, with a sunset that lasts until morning.
  static func palette(isDark: Bool, at date: Date = Date()) -> [SIMD3<Float>] {
    let hour = date.timeIntervalSince(Calendar.current.startOfDay(for: date)) / 3600
    guard !isDark, let next = hours.firstIndex(where: { $0.0 > hour }), next > 0 else { return isDark ? night : dusk }
    let (from, to) = (hours[next - 1], hours[next]), share = Float((hour - from.0) / (to.0 - from.0))
    return zip(from.1, to.1).map { $0 + ($1 - $0) * share }
  }

  /// The same for the interface, by its place in the list.
  static func colour(_ i: Int, isDark: Bool) -> Color {
    let c = palette(isDark: isDark)[i]
    return Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z))
  }

  private static func colours(_ hex: UInt32...) -> [SIMD3<Float>] { hex.map { SIMD3(Float($0 >> 16 & 255), Float($0 >> 8 & 255), Float($0 & 255)) / 255 } }
}
