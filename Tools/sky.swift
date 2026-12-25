import AppKit
import Metal

// Paints the sky with the ball of glass for the widgets, which have no access to the GPU: a picture for each light, made on the Mac by the
// shader of the app. Only needed after a change to it, or to the colours:
// swiftc -parse-as-library Tools/sky.swift Sources/App/{Daylight,SkyTools}.swift -o .build/sky && .build/sky
@main enum Painter {
  static let shader = try! String(contentsOfFile: "Sources/App/Sky.metal", encoding: .utf8)
  static let device = MTLCreateSystemDefaultDevice()!, tools = SkyTools(try! device.makeLibrary(source: shader, options: nil))!

  static func main() throws {
    let width = 1092, height = 510  // of a medium widget. The ball is in the leading square, which is all that a small one shows.
    for light in [Daylight.Light.dawn, .day, .dusk, .night] {
      let canvas = canvas(width, height)
      // The shader puts the ball in the middle, and all that it draws into the ball. So the square is drawn by itself, over a wider sky with the same middle.
      for whole in [2 * width - height, height] { canvas.draw(paint(light, whole, height), in: CGRect(x: (height - whole) / 2, y: 0, width: whole, height: height)) }
      let ball = CGRect(x: 0, y: 0, width: height, height: height).insetBy(dx: 127.5, dy: 127.5).offsetBy(dx: 0, dy: -51)
      canvas.addEllipse(in: ball)
      canvas.addEllipse(in: ball.insetBy(dx: 3, dy: 3))
      canvas.clip(using: .evenOdd)
      let edge = CGGradient(colorsSpace: nil, colors: [1, 0.35, 0.9].map { CGColor(gray: 1, alpha: $0) } as CFArray, locations: nil)!  // as in HomeView
      canvas.drawLinearGradient(edge, start: CGPoint(x: ball.maxX, y: ball.maxY), end: ball.origin, options: [])
      try NSBitmapImageRep(cgImage: canvas.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.9])!.write(to: URL(fileURLWithPath: "Widgets/Extension/\(light).jpg"))
    }
  }

  /// The same as SkyView, but until there is nothing left to gain.
  static func paint(_ light: Daylight.Light, _ width: Int, _ height: Int) -> CGImage {
    let picture = texture(.rgba16Float, width / 2, height / 2), result = texture(.bgra8Unorm, width, height), canvas = canvas(width, height)
    var scene = SkyTools.Scene(orb: SIMD2(-0.2, 0.5), time: 41)
    func pass(_ pipeline: MTLRenderPipelineState, from source: MTLTexture, to target: MTLTexture) {
      let plan = MTLRenderPassDescriptor(), buffer = tools.queue.makeCommandBuffer()!
      (plan.colorAttachments[0].texture, plan.colorAttachments[0].loadAction) = (target, .load)
      tools.paint(scene, light.palette, with: pipeline, from: source, in: plan, CGSize(width: target.width, height: target.height), buffer)
      buffer.commit()
      buffer.waitUntilCompleted()
    }
    for frame in 1...96 {
      (scene.fresh, scene.turn) = (1 / Float(frame), (Float(frame) * 0.618034).truncatingRemainder(dividingBy: 1))
      pass(tools.clouds, from: tools.grain, to: picture)
    }
    pass(tools.screen, from: picture, to: result)
    result.getBytes(canvas.data!, bytesPerRow: canvas.bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    return canvas.makeImage()!
  }

  static func texture(_ format: MTLPixelFormat, _ width: Int, _ height: Int) -> MTLTexture {
    let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
    plan.usage = [.shaderRead, .renderTarget]
    return device.makeTexture(descriptor: plan)!
  }

  static func canvas(_ width: Int, _ height: Int) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
  }
}
