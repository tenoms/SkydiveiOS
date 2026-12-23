import Foundation
import SQLite3

/// Minimal zero-dependency sqlite3 wrapper compatible with SkydiveMac's history.sqlite schema.
final class HistoryStore {
  static var defaultURL: URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
    return base.appendingPathComponent("SkydiveiOS/history.sqlite")
  }

  let url: URL
  private var db: OpaquePointer?

  init?(url: URL = HistoryStore.defaultURL) {
    self.url = url
    do {
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    } catch { return nil }
    guard sqlite3_open(url.path, &db) == SQLITE_OK else { return nil }
    sqlite3_busy_timeout(db, 2000)
    exec("""
      CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT);
      CREATE TABLE IF NOT EXISTS tasks (
        id INTEGER PRIMARY KEY, title TEXT DEFAULT '', state TEXT DEFAULT 'active',
        hidden INTEGER DEFAULT 0, created REAL DEFAULT 0, activated REAL DEFAULT 0,
        deactivated REAL, reason TEXT
      );
      CREATE TABLE IF NOT EXISTS items (
        id TEXT PRIMARY KEY, owner_task_id INTEGER, kind TEXT DEFAULT '',
        revision INTEGER DEFAULT 0, record TEXT DEFAULT '{}'
      );
    """)
  }

  deinit {
    if let db { sqlite3_close(db) }
  }

  @discardableResult
  private func exec(_ sql: String) -> Bool {
    guard let db else { return false }
    return sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
  }

  func summary() -> Message {
    var tasks = 0, items = 0, rev = 0
    guard let db else { return ["tasks": 0, "items": 0, "revision": 0] }
    var st: OpaquePointer?
    if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM tasks", -1, &st, nil) == SQLITE_OK {
      if sqlite3_step(st) == SQLITE_ROW { tasks = Int(sqlite3_column_int(st, 0)) }
      sqlite3_finalize(st)
    }
    if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM items", -1, &st, nil) == SQLITE_OK {
      if sqlite3_step(st) == SQLITE_ROW { items = Int(sqlite3_column_int(st, 0)) }
      sqlite3_finalize(st)
    }
    if sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key='revision'", -1, &st, nil) == SQLITE_OK {
      if sqlite3_step(st) == SQLITE_ROW, let ptr = sqlite3_column_text(st, 0) {
        rev = Int(String(cString: ptr)) ?? 0
      }
      sqlite3_finalize(st)
    }
    return ["tasks": tasks, "items": items, "revision": rev]
  }

  func saveTask(id: Int, title: String, state: String, hidden: Bool, now: Double = Date().timeIntervalSince1970) {
    guard let db else { return }
    let sql = """
      INSERT INTO tasks(id, title, state, hidden, created, activated)
      VALUES(?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        title=excluded.title, state=excluded.state, hidden=excluded.hidden, activated=excluded.activated;
    """
    var st: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return }
    sqlite3_bind_int64(st, 1, Int64(id))
    sqlite3_bind_text(st, 2, (title as NSString).utf8String, -1, nil)
    sqlite3_bind_text(st, 3, (state as NSString).utf8String, -1, nil)
    sqlite3_bind_int(st, 4, hidden ? 1 : 0)
    sqlite3_bind_double(st, 5, now)
    sqlite3_bind_double(st, 6, now)
    sqlite3_step(st)
    sqlite3_finalize(st)
  }

  func setRevision(_ revision: Int) {
    guard let db else { return }
    var st: OpaquePointer?
    guard sqlite3_prepare_v2(db, "INSERT INTO meta(key, value) VALUES('revision', ?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", -1, &st, nil) == SQLITE_OK else { return }
    sqlite3_bind_text(st, 1, ("\(revision)" as NSString).utf8String, -1, nil)
    sqlite3_step(st)
    sqlite3_finalize(st)
  }

  func clear() {
    exec("DELETE FROM items; DELETE FROM tasks; DELETE FROM meta;")
  }

  func recentTasks(limit: Int = 50) -> [(id: Int, title: String, state: String, time: Double)] {
    guard let db else { return [] }
    var out: [(Int, String, String, Double)] = []
    var st: OpaquePointer?
    guard sqlite3_prepare_v2(db, "SELECT id, title, state, activated FROM tasks WHERE hidden=0 ORDER BY activated DESC, id DESC LIMIT ?", -1, &st, nil) == SQLITE_OK else { return out }
    sqlite3_bind_int(st, 1, Int32(limit))
    while sqlite3_step(st) == SQLITE_ROW {
      let id = Int(sqlite3_column_int64(st, 0))
      let title = sqlite3_column_text(st, 1).map { String(cString: $0) } ?? ""
      let state = sqlite3_column_text(st, 2).map { String(cString: $0) } ?? "active"
      let ts = sqlite3_column_double(st, 3)
      out.append((id, title, state, ts))
    }
    sqlite3_finalize(st)
    return out
  }
}
