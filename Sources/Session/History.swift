import Foundation
import SQLite3

/// Past tasks, in the same table layout as SkydiveMac.
final class History {
  struct Entry: Identifiable { let id: String, title: String, time: Date }
  private var db: OpaquePointer?

  init?() {
    guard sqlite3_open(appFile("history.sqlite").path, &db) == SQLITE_OK else { return nil }
    sqlite3_busy_timeout(db, 2000)
    run("""
      CREATE TABLE IF NOT EXISTS tasks (id INTEGER PRIMARY KEY, title TEXT DEFAULT '', state TEXT DEFAULT 'active',
        hidden INTEGER DEFAULT 0, created REAL DEFAULT 0, activated REAL DEFAULT 0, deactivated REAL, reason TEXT)
      """)
  }
  deinit { sqlite3_close(db) }

  func save(id: Int, title: String, state: String, hidden: Bool) {
    run("""
      INSERT INTO tasks(id, title, state, hidden, created, activated) VALUES(?1, ?2, ?3, ?4, ?5, ?5) ON CONFLICT(id) DO UPDATE
      SET title=excluded.title, state=excluded.state, hidden=excluded.hidden, activated=excluded.activated
      """, "\(id)", title, state, hidden ? "1" : "0", "\(Date().timeIntervalSince1970)")
  }

  func clear() { run("DELETE FROM tasks") }

  func recent() -> [Entry] {
    var entries = [Entry]()
    run("SELECT id, title, activated FROM tasks WHERE title<>'' ORDER BY activated DESC, id DESC LIMIT 50") { row in
      let text = { String(cString: sqlite3_column_text(row, $0)) }
      entries.append(Entry(id: text(0), title: text(1), time: Date(timeIntervalSince1970: sqlite3_column_double(row, 2))))
    }
    return entries
  }

  /// Values are bound as text, which SQLite copies and converts to the type of their column.
  private func run(_ sql: String, _ values: String..., row: (OpaquePointer?) -> Void = { _ in }) {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
    for (i, value) in values.enumerated() { sqlite3_bind_text(statement, Int32(i + 1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
    while sqlite3_step(statement) == SQLITE_ROW { row(statement) }
    sqlite3_finalize(statement)
  }
}
