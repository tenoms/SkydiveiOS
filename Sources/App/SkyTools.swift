import Metal

/// What the GPU needs to draw the sky. Takes a moment to prepare.
struct SkyTools {
  /// Matches the struct in Sky.metal, field for field.
  struct Scene {
    var size = SIMD2<Float>(), tilt = SIMD2<Float>(), orb = SIMD2<Float>()  // of the ball: the height of its middle, from -1 to 1, and its radius
    var time: Float = 0, depth: Float = 0, fall: Float = 0, glow: Float = 0, fresh: Float = 1, flare: Float = 0, turn: Float = 0
  }
  let queue: MTLCommandQueue, clouds: MTLRenderPipelineState, screen: MTLRenderPipelineState, grain: MTLTexture

  init?(_ library: MTLLibrary) {
    let device = library.device, side = 128, block = MTLTextureDescriptor()
    (block.textureType, block.pixelFormat, block.width, block.height, block.depth) = (.type3D, .r8Unorm, side, side, side)
    (block.usage, block.storageMode) = ([.shaderRead, .shaderWrite], .private)
    func pipeline(_ name: String, _ format: MTLPixelFormat, adds: Bool) throws -> MTLRenderPipelineState {
      let plan = MTLRenderPipelineDescriptor(), target = plan.colorAttachments[0]!
      (plan.vertexFunction, plan.fragmentFunction) = (library.makeFunction(name: "skyVertex"), library.makeFunction(name: name))
      (target.pixelFormat, target.isBlendingEnabled, target.sourceRGBBlendFactor, target.destinationRGBBlendFactor) = (format, adds, .sourceAlpha, .oneMinusSourceAlpha)
      return try device.makeRenderPipelineState(descriptor: plan)
    }
    guard let bake = library.makeFunction(name: "skyGrain").flatMap({ try? device.makeComputePipelineState(function: $0) }),
          let clouds = try? pipeline("skyClouds", .rgba16Float, adds: true), let screen = try? pipeline("skyScreen", .bgra8Unorm, adds: false),
          let queue = device.makeCommandQueue(), let grain = device.makeTexture(descriptor: block),
          let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeComputeCommandEncoder() else { return nil }
    (self.queue, self.clouds, self.screen, self.grain) = (queue, clouds, screen, grain)
    encoder.setComputePipelineState(bake)
    encoder.setTexture(grain, index: 0)
    encoder.dispatchThreadgroups(MTLSize(width: side / 8, height: side / 8, depth: side / 8), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 8))
    encoder.endEncoding()
    buffer.commit()
  }

  func paint(_ scene: Scene, _ palette: [SIMD3<Float>], with pipeline: MTLRenderPipelineState, from texture: MTLTexture, in pass: MTLRenderPassDescriptor, _ size: CGSize, _ buffer: MTLCommandBuffer) {
    guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
    var scene = scene
    scene.size = SIMD2(Float(size.width), Float(size.height))
    encoder.setRenderPipelineState(pipeline)
    encoder.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
    encoder.setFragmentBytes(palette, length: MemoryLayout<SIMD3<Float>>.stride * palette.count, index: 1)
    encoder.setFragmentTexture(texture, index: 0)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
  }
}
