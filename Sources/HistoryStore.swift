import Foundation
import SQLite3

/// Minimal sqlite3 store for past tasks, using the same table layout as SkydiveMac.
final class HistoryStore {
  static var defaultURL: URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
    return base.appendingPathComponent("SkydiveiOS/history.sqlite")
  }

  private var db: OpaquePointer?

  init?(url: URL = HistoryStore.defaultURL) {
    do {
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    } catch { return nil }
    guard sqlite3_open(url.path, &db) == SQLITE_OK else { return nil }
    sqlite3_busy_timeout(db, 2000)
    exec("""
      CREATE TABLE IF NOT EXISTS tasks (
        id INTEGER PRIMARY KEY, title TEXT DEFAULT '', state TEXT DEFAULT 'active',
        hidden INTEGER DEFAULT 0, created REAL DEFAULT 0, activated REAL DEFAULT 0,
        deactivated REAL, reason TEXT
      );
    """)
  }

  deinit {
    if let db { sqlite3_close(db) }
  }

  private func exec(_ sql: String) { sqlite3_exec(db, sql, nil, nil, nil) }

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

  func clear() {
    exec("DELETE FROM tasks")
  }

  func recentTasks(limit: Int = 50) -> [(id: Int, title: String, time: Date)] {
    guard let db else { return [] }
    var out: [(Int, String, Date)] = []
    var st: OpaquePointer?
    guard sqlite3_prepare_v2(db, "SELECT id, title, activated FROM tasks WHERE title<>'' ORDER BY activated DESC, id DESC LIMIT ?", -1, &st, nil) == SQLITE_OK else { return out }
    sqlite3_bind_int(st, 1, Int32(limit))
    while sqlite3_step(st) == SQLITE_ROW {
      let id = Int(sqlite3_column_int64(st, 0))
      let title = sqlite3_column_text(st, 1).map { String(cString: $0) } ?? ""
      out.append((id, title, Date(timeIntervalSince1970: sqlite3_column_double(st, 2))))
    }
    sqlite3_finalize(st)
    return out
  }
}
