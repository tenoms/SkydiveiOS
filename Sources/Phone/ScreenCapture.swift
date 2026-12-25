import Accelerate
import UIKit

/// Silent pictures of whatever the display shows, scaled to the video size and turned upright.
final class ScreenCapture {
  private let queue = DispatchQueue(label: "io.github.tenoms.skydive-ios.capture", qos: .userInitiated, autoreleaseFrequency: .workItem)
  private let native = UIScreen.main.nativeBounds.size, surface: IOSurfaceRef?
  private let observer = systemClass("FBSOrientationObserver", in: "FrontBoardServices", as: OrientationObserver.Type.self)?.init()
  private let upright: CGSize
  private var screen: PhoneScreen
  private var timer: DispatchSourceTimer?, lastChange = -1, lastSent = 0.0, sent = 0, last: CVPixelBuffer?
  var count: Int { queue.sync { sent } }
  /// The picture sent most recently.
  var latest: CVPixelBuffer? { queue.sync { last } }
  private var send: (CVPixelBuffer) -> Void = { _ in }
  /// The app in front has turned the screen. Comes right before the first picture of the new shape.
  var onTurn: (PhoneScreen) -> Void = { _ in }

  init(_ screen: PhoneScreen) {
    (self.screen, upright) = (screen, screen.video)
    let width = Int(native.width), height = Int(native.height), stride = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4)
    surface = IOSurfaceCreate([
      kIOSurfaceWidth: width, kIOSurfaceHeight: height, kIOSurfaceBytesPerElement: 4, kIOSurfaceBytesPerRow: stride,
      kIOSurfaceAllocSize: stride * height, kIOSurfacePixelFormat: kCVPixelFormatType_32BGRA,
      kIOSurfaceColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!.copyPropertyList()!,
    ] as [CFString: Any] as CFDictionary)
  }

  /// A still screen is resent once a second, so the assistant always has a recent frame to act on.
  func start(fps: Int, _ send: @escaping (CVPixelBuffer) -> Void) {
    self.send = send
    timer = DispatchSource.makeTimerSource(queue: queue)
    timer?.schedule(deadline: .now(), repeating: 1 / Double(fps))
    timer?.setEventHandler { [weak self] in self?.update() }
    timer?.resume()
  }

  func stop() { timer?.cancel() }

  /// Does not wait for the next frame to be due. The assistant can go on once it has seen what came of its last step.
  func refresh() { queue.async { [weak self] in self?.update() } }

  private func update() {
    let now = ProcessInfo.processInfo.systemUptime
    guard timer?.isCancelled == false, let frame = frame(onlyIfChanged: now - lastSent <= 1) else { return }
    (lastSent, sent, last) = (now, sent + 1, frame)
    send(frame)
  }

  func frame(onlyIfChanged: Bool = false) -> CVPixelBuffer? {
    let change = CARenderServerGetDirtyFrameCount(nil)
    guard let surface, !onlyIfChanged || change != lastChange else { return nil }
    CARenderServerRenderDisplay(0, "LCD" as CFString, surface, 0, 0)
    lastChange = change
    let quarters: [UIInterfaceOrientation: Int] = [.landscapeRight: 1, .portraitUpsideDown: 2, .landscapeLeft: 3]
    let turns = observer.flatMap { quarters[$0.activeInterfaceOrientation()] } ?? 0
    if turns != screen.turns {
      screen.turns = turns
      onTurn(screen)
    }

    let size = screen.video
    var frame: CVPixelBuffer?
    CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &frame)
    guard let frame, var scaled = try? vImage_Buffer(size: upright, bitsPerPixel: 32) else { return nil }
    defer { scaled.free() }
    IOSurfaceLock(surface, .readOnly, nil)
    CVPixelBufferLockBaseAddress(frame, [])
    var source = vImage_Buffer(data: IOSurfaceGetBaseAddress(surface), height: vImagePixelCount(native.height),
                               width: vImagePixelCount(native.width), rowBytes: IOSurfaceGetBytesPerRow(surface))
    var target = vImage_Buffer(data: CVPixelBufferGetBaseAddress(frame), height: vImagePixelCount(size.height),
                               width: vImagePixelCount(size.width), rowBytes: CVPixelBufferGetBytesPerRow(frame))
    vImageScale_ARGB8888(&source, &scaled, nil, 0)
    vImageRotate90_ARGB8888(&scaled, &target, UInt8(turns), [0, 0, 0, 0], 0)  // it counts the other way round, and so turns back
    CVPixelBufferUnlockBaseAddress(frame, [])
    IOSurfaceUnlock(surface, .readOnly, nil)
    return frame
  }
}

/// Tells which way the app in front is turned. Asking takes less than a tenth of a millisecond.
@objc private protocol OrientationObserver {
  init()
  func activeInterfaceOrientation() -> UIInterfaceOrientation
}
