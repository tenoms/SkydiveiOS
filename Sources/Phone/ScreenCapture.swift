import Accelerate
import UIKit

/// Silent pictures of whatever the display shows, scaled to the video size.
final class ScreenCapture {
  private let queue = DispatchQueue(label: "io.github.tenoms.skydive-ios.capture", qos: .userInitiated, autoreleaseFrequency: .workItem)
  private let size: CGSize, native = UIScreen.main.nativeBounds.size, surface: IOSurfaceRef?
  private var timer: DispatchSourceTimer?, lastChange = -1, lastSent = 0.0, sent = 0, last: CVPixelBuffer?
  var count: Int { queue.sync { sent } }
  /// The picture sent most recently.
  var latest: CVPixelBuffer? { queue.sync { last } }

  init(size: CGSize) {
    self.size = size
    let width = Int(native.width), height = Int(native.height), stride = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4)
    surface = IOSurfaceCreate([
      kIOSurfaceWidth: width, kIOSurfaceHeight: height, kIOSurfaceBytesPerElement: 4, kIOSurfaceBytesPerRow: stride,
      kIOSurfaceAllocSize: stride * height, kIOSurfacePixelFormat: kCVPixelFormatType_32BGRA,
      kIOSurfaceColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!.copyPropertyList()!,
    ] as [CFString: Any] as CFDictionary)
  }

  /// A still screen is resent once a second, so the assistant always has a recent frame to act on.
  func start(fps: Int, _ send: @escaping (CVPixelBuffer) -> Void) {
    timer = DispatchSource.makeTimerSource(queue: queue)
    timer?.schedule(deadline: .now(), repeating: 1 / Double(fps))
    timer?.setEventHandler { [weak self] in
      let now = ProcessInfo.processInfo.systemUptime
      guard let self, let frame = self.frame(onlyIfChanged: now - self.lastSent <= 1) else { return }
      (self.lastSent, self.sent, self.last) = (now, self.sent + 1, frame)
      send(frame)
    }
    timer?.resume()
  }

  func stop() { timer?.cancel() }

  func frame(onlyIfChanged: Bool = false) -> CVPixelBuffer? {
    let change = CARenderServerGetDirtyFrameCount(nil)
    guard let surface, !onlyIfChanged || change != lastChange else { return nil }
    CARenderServerRenderDisplay(0, "LCD" as CFString, surface, 0, 0)
    lastChange = change

    var frame: CVPixelBuffer?
    CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &frame)
    guard let frame else { return nil }
    IOSurfaceLock(surface, .readOnly, nil)
    CVPixelBufferLockBaseAddress(frame, [])
    var source = vImage_Buffer(data: IOSurfaceGetBaseAddress(surface), height: vImagePixelCount(native.height),
                               width: vImagePixelCount(native.width), rowBytes: IOSurfaceGetBytesPerRow(surface))
    var target = vImage_Buffer(data: CVPixelBufferGetBaseAddress(frame), height: vImagePixelCount(size.height),
                               width: vImagePixelCount(size.width), rowBytes: CVPixelBufferGetBytesPerRow(frame))
    vImageScale_ARGB8888(&source, &target, nil, 0)
    CVPixelBufferUnlockBaseAddress(frame, [])
    IOSurfaceUnlock(surface, .readOnly, nil)
    return frame
  }
}
