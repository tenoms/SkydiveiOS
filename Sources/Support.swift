import os
import UIKit

let appLog = Logger(subsystem: "io.github.tenoms.skydive-ios", category: "app")

/// An error in words the user can read.
func issue(_ text: String) -> NSError { NSError(domain: "Skydive", code: 0, userInfo: [NSLocalizedDescriptionKey: text]) }

func after(_ seconds: TimeInterval, _ work: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work) }

/// One of the app's own files.
func appFile(_ name: String) -> URL {
  let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SkydiveiOS")
  try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  return folder.appendingPathComponent(name)
}

private func load(_ framework: String) -> UnsafeMutableRawPointer? { dlopen("/System/Library/PrivateFrameworks/\(framework).framework/\(framework)", RTLD_LAZY) }

/// A class of a private framework, seen through a protocol that lists only what is used of it.
func systemClass<T>(_ name: String, in framework: String, as type: T.Type) -> T? {
  _ = load(framework)
  return NSClassFromString(name).map { unsafeBitCast($0, to: type) }
}

func systemFunction<T>(_ name: String, in framework: String, as type: T.Type) -> T? { dlsym(load(framework), name).map { unsafeBitCast($0, to: type) } }

/// The portrait screen in points, and the size of the video sent to the service. Commands use video pixels.
struct PhoneScreen {
  let bounds: CGRect, video: CGSize

  init(bounds: CGRect = UIScreen.main.fixedCoordinateSpace.bounds) {
    self.bounds = bounds
    let scale = min(1, 960 / max(bounds.width, bounds.height)), fit = { (side: CGFloat) in max(16, (side * scale / 16).rounded(.down) * 16) }
    video = CGSize(width: fit(bounds.width), height: fit(bounds.height))
  }

  /// Video pixels to points. Not clamped, so shapes may run off the edge without being distorted.
  func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * bounds.width / video.width, y: p.y * bounds.height / video.height) }
}

/// A JSON object.
typealias Message = [String: Any]

extension Message {
  init?(json: Data) {
    guard let object = try? JSONSerialization.jsonObject(with: json) as? Message else { return nil }
    self = object
  }
  var json: Data { (try? JSONSerialization.data(withJSONObject: self)) ?? Data() }

  /// What a command asks for: "click" for "computer.click".
  var kind: String { text("type").hasPrefix("computer.") ? String(text("type").dropFirst(9)) : "" }
  func text(_ key: String) -> String { self[key] as? String ?? "" }
  /// A finite number, sent either as a number or as text.
  func num(_ key: String) -> Double? {
    let value = (self[key] as? NSNumber)?.doubleValue ?? Double(text(key).trimmed)
    return value?.isFinite == true ? value : nil
  }
}

extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }
