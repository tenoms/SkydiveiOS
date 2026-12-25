import UIKit
import VideoToolbox

/// One session with the assistant, from start to stop, and everything that happened in it.
struct Dive: Codable, Identifiable, Hashable {
  struct Entry: Codable, Identifiable, Hashable {
    /// Requests and decisions come from the user, a stage says what the assistant is busy with, steps are what it did to the phone.
    enum Kind: String, Codable { case request, decision, stage, step, reply, result, takeover, failure }
    var id = UUID().uuidString, time = Date()
    let kind: Kind, text: String
    var symbol: String?, touch: CGPoint?, hasPicture = false  // for a step: its icon, where it landed in 0...1, and the screen before it
  }

  let id: String, start: Date
  var end: Date, entries = [Entry]()

  init(start: Date = Date()) { (id, self.start, end) = (String(Int(start.timeIntervalSince1970 * 1000)), start, start) }

  var title: String { ([.request, .stage, .reply] as [Entry.Kind]).lazy.compactMap { kind in entries.first { $0.kind == kind }?.text }.first ?? "没有交代任务" }
  var outcome: String? { ([.result, .reply, .failure] as [Entry.Kind]).lazy.compactMap { kind in entries.last { $0.kind == kind }?.text }.first }
  var steps: [Entry] { entries.filter { $0.kind == .step } }
  var pictured: [Entry] { entries.filter(\.hasPicture) }
  /// Nothing is left behind by one that failed before it got going.
  var isWorthKeeping: Bool { entries.contains { $0.kind != .failure } }
  /// The entries in order, with steps that follow each other taken together.
  var scenes: [[Entry]] { entries.split(keeping: { $0.kind == .step && $1.kind == .step }) }

  /// The conversation so far, for an assistant that has to be told: it remembers nothing of an earlier call.
  var minutes: String {
    let voices: [Entry.Kind: String] = [.request: "User asked", .decision: "User decided", .reply: "You said", .result: "Outcome"]
    return entries.compactMap { entry in voices[entry.kind].map { "- \($0): \(entry.text.prefix(500))\n" } }.suffix(30).joined()
  }

  /// Adds an entry, or replaces the one with the same id.
  mutating func note(_ entry: Entry) {
    if let i = entries.firstIndex(where: { $0.id == entry.id }) { entries[i] = entry } else { entries.append(entry) }
    end = Date()
  }

  // MARK: Storage. Each dive has a folder with its entries and pictures.

  private static let shelf = appFile("Dives")
  private var folder: URL { Self.shelf.appendingPathComponent(id) }
  func picture(of entry: Entry) -> URL { folder.appendingPathComponent("\(entry.id).jpg") }

  /// Newest first.
  static func all() -> [Dive] {
    let folders = (try? FileManager.default.contentsOfDirectory(at: shelf, includingPropertiesForKeys: nil)) ?? []
    return folders.compactMap { try? JSONDecoder().decode(Dive.self, from: Data(contentsOf: $0.appendingPathComponent("dive.json"))) }.sorted { $0.start > $1.start }
  }

  func save() {
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? JSONEncoder().encode(self).write(to: folder.appendingPathComponent("dive.json"), options: .atomic)
  }

  /// Whether the picture could be stored.
  func save(_ frame: CVPixelBuffer, for entry: Entry) -> Bool {
    guard let jpeg = UIImage(frame: frame)?.jpegData(compressionQuality: 0.6) else { return false }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return (try? jpeg.write(to: picture(of: entry))) != nil
  }

  func delete() { try? FileManager.default.removeItem(at: folder) }
}

extension UIImage {
  convenience init?(frame: CVPixelBuffer) {
    var image: CGImage?
    VTCreateCGImageFromCVPixelBuffer(frame, options: nil, imageOut: &image)
    guard let image else { return nil }
    self.init(cgImage: image)
  }
}

extension Array {
  /// Splits wherever two neighbours do not belong together.
  func split(keeping together: (Element, Element) -> Bool) -> [[Element]] {
    reduce(into: []) { groups, next in
      if let last = groups.last?.last, together(last, next) { groups[groups.count - 1].append(next) } else { groups.append([next]) }
    }
  }
}

extension Message {
  /// What the user would say this command does, or nil if it is only preparation.
  var deed: (text: String, symbol: String, touches: Bool)? {
    switch kind {
    case "click":
      if ["right", "secondary"].contains(text("button")) { return ("长按", "hand.tap.fill", true) }
      return ((num("count") ?? num("clicks") ?? 1) >= 2 ? "双击" : "轻点", "hand.tap.fill", true)
    case "drag": return ("拖动", "hand.draw.fill", true)
    case "scroll":
      let dx = num("dx") ?? 0, dy = num("dy") ?? 0
      if abs(dx) > abs(dy) { return dx > 0 ? ("向右翻", "arrow.right", true) : ("向左翻", "arrow.left", true) }
      return dy > 0 ? ("向下翻", "arrow.down", true) : ("向上翻", "arrow.up", true)
    case "text": return ("输入“\(text("text"))”", "keyboard.fill", false)
    case "open": return ("打开\(text("text").trimmed)", "arrow.up.forward.app.fill", false)
    case "press", "hotkey", "symbolic_hotkey":
      let key = key ?? ""
      if let deed = Destination(named: key)?.deed ?? Gesture(rawValue: key)?.deed { return (deed.text, deed.symbol, false) }
      switch key.lowercased() {
      case "enter", "return": return ("按回车", "return", false)
      case "backspace", "delete": return ("删除", "delete.left.fill", false)
      default: return ("按 \(key)", "keyboard.fill", false)
      }
    case "ink" where text("tool").hasPrefix("pen"), "line", "arrow", "circle", "box": return ("画标注", "pencil.tip", false)
    default: return nil
    }
  }
}
