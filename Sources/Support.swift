import notify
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

/// The screen in points and the size of the video sent to the service, both turned the way the app in front is. Commands use video pixels.
struct PhoneScreen {
  var turns = 0  // quarters clockwise, from how the panel is built in to how the app lies on it
  private let panel: CGSize

  init(bounds: CGRect = UIScreen.main.fixedCoordinateSpace.bounds) { panel = bounds.size }

  var bounds: CGRect { CGRect(origin: .zero, size: turns % 2 == 0 ? panel : CGSize(width: panel.height, height: panel.width)) }
  var video: CGSize {
    let scale = min(1, 960 / max(panel.width, panel.height)), fit = { (side: CGFloat) in max(16, (side * scale / 16).rounded(.down) * 16) }
    return CGSize(width: fit(bounds.width), height: fit(bounds.height))
  }
  var middle: CGPoint { CGPoint(x: video.width / 2, y: video.height / 2) }
  var rotation: CGAffineTransform { CGAffineTransform(rotationAngle: .pi / 2 * CGFloat(turns)) }

  /// Video pixels to points. Not clamped, so shapes may run off the edge without being distorted.
  func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * bounds.width / video.width, y: p.y * bounds.height / video.height) }

  /// Video pixels to a place on the panel, from 0 to 1. This is what a touch takes, and it does not turn.
  func place(_ p: CGPoint) -> CGPoint {
    CGPoint(x: p.x / video.width - 0.5, y: p.y / video.height - 0.5).applying(rotation).applying(CGAffineTransform(translationX: 0.5, y: 0.5))
  }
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
  /// The key or the hotkey a command presses.
  var key: String? { (self["key"] ?? self["character"] ?? self["name"]) as? String }
  /// A finite number, sent either as a number or as text.
  func num(_ key: String) -> Double? {
    let value = (self[key] as? NSNumber)?.doubleValue ?? Double(text(key).trimmed)
    return value?.isFinite == true ? value : nil
  }
}

/// Whether a call is going on. The system keeps it, so that the widgets can tell as well.
enum OnAir {
  private static let token: Int32 = {
    var token: Int32 = 0
    notify_register_check("io.github.tenoms.skydive-ios.on-air", &token)
    return token
  }()
  static var isOn: Bool {
    get {
      var state: UInt64 = 0
      notify_get_state(token, &state)
      return state > 0
    }
    set { notify_set_state(token, newValue ? 1 : 0) }
  }
}

extension URL { static let start = URL(string: "skydive://start")! }

/// Brings an app to the front, by default Skydive, or has it do something where the user does not see it. Waits until that has happened. False if it is refused.
@discardableResult func openApp(_ id: String = "io.github.tenoms.skydive-ios", url: URL? = nil, inBackground: Bool = false) -> Bool {
  systemFunction("SBSLaunchApplicationWithIdentifierAndURLAndLaunchOptions", in: "SpringBoardServices", as: (@convention(c) (CFString, CFURL?, CFDictionary?, CFDictionary?, Bool) -> Int32).self)?(
    id as CFString, url as CFURL?, nil, nil, inBackground) == 0
}

extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }
