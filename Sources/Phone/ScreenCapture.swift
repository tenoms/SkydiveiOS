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
  private var send: (CVPixelBuffer) -> Void = { _ in }, pace = 0.25, seen: CVPixelBuffer?  // at the last look, sent or not
  private var due: (change: TimeInterval, still: TimeInterval)?  // until when to wait for a new picture, and for it to stand still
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
    (self.send, pace) = (send, 1 / Double(fps))
    timer = DispatchSource.makeTimerSource(queue: queue)
    timer?.schedule(deadline: .now(), repeating: pace)
    timer?.setEventHandler { [weak self] in self?.update() }
    timer?.resume()
  }

  func stop() { timer?.cancel() }

  /// Shows the assistant nothing for so many seconds, as it would act on what is about to change. Then it gets the new picture as soon as that stands still,
  /// or the old one if nothing comes of it: it waits for a picture that is newer than the last thing it did.
  func look(in seconds: TimeInterval, forChange: Bool) {
    queue.async { [self] in
      let start = ProcessInfo.processInfo.systemUptime + seconds
      due = (start + (forChange ? 0.5 : 0), start + 0.9)
      timer?.schedule(deadline: .now() + seconds, repeating: pace)
    }
  }

  private func update() {
    let now = ProcessInfo.processInfo.systemUptime
    guard let frame = frame(onlyIfChanged: due == nil && now - lastSent <= 1) else { return }
    let isNew = last.map { Self.difference($0, frame) > 0.0005 } ?? true, isStill = seen.map { Self.difference($0, frame) < 0.03 } ?? true
    seen = frame
    if let due {
      if now < (isNew ? isStill ? 0 : due.still : due.change) { return timer!.schedule(deadline: .now() + 0.025, repeating: pace) }
    } else if !isNew, now - lastSent <= 1 { return }
    (due, lastSent, sent, last) = (nil, now, sent + 1, frame)
    send(frame)
  }

  /// How much of two pictures differs, from 0 to 1, judged by some five thousand spots.
  private static func difference(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Double {
    let size = CVPixelBufferGetDataSize(a)
    guard size == CVPixelBufferGetDataSize(b), CVPixelBufferGetWidth(a) == CVPixelBufferGetWidth(b) else { return 1 }
    for frame in [a, b] { CVPixelBufferLockBaseAddress(frame, .readOnly) }
    defer { for frame in [a, b] { CVPixelBufferUnlockBaseAddress(frame, .readOnly) } }
    let one = CVPixelBufferGetBaseAddress(a)!.assumingMemoryBound(to: UInt8.self), other = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
    let spots = stride(from: 1, to: size, by: 4 * 61)  // greens
    return Double(spots.reduce(0) { $0 + (abs(Int(one[$1]) - Int(other[$1])) > 12 ? 1 : 0) }) / Double(size / (4 * 61))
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
