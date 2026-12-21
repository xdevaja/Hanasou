import Foundation
import SQLite3

// Recent rows expire with History. Only durable rows participate in export.
struct ExampleStore {
  let directory: URL
  private var temporary = false
  init(directory: URL) { self.directory = directory }
  var recent: ExampleStore {
    var copy = self
    copy.temporary = true
    return copy
  }
  private var table: String { temporary ? "recent" : "examples" }
  private var url: URL { directory.appendingPathComponent("examples.sqlite") }
  private let failure = CocoaError(.fileWriteUnknown)

  private func open(create: Bool) throws -> OpaquePointer? {
    let fm = FileManager.default
    if create {
      try fm.createDirectory(
        at: directory, withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
    } else if !fm.fileExists(atPath: url.path) {
      if access(url.path, F_OK) != 0 && errno == ENOENT { return nil }
      throw failure
    }
    guard try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
      throw failure
    }
    var connection: OpaquePointer?
    let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW | (create ? SQLITE_OPEN_CREATE : 0)
    guard let parent = realpath(directory.path, nil) else { throw failure }
    defer { free(parent) }
    let path = String(cString: parent) + "/" + url.lastPathComponent
    let status = sqlite3_open_v2(path, &connection, flags, nil)
    guard status == SQLITE_OK, let db = connection else {
      sqlite3_close(connection)
      throw failure
    }
    do {
      sqlite3_busy_timeout(db, 3000)
      try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
      guard
        sqlite3_exec(db, "PRAGMA secure_delete=ON; PRAGMA trusted_schema=OFF;", nil, nil, nil)
          == SQLITE_OK
      else { throw failure }
      let version = try statement(db, "PRAGMA user_version") { s in
        guard sqlite3_step(s) == SQLITE_ROW else { throw failure }
        return sqlite3_column_int(s, 0)
      }
      if version == 0 && create {
        guard
          sqlite3_exec(
            db,
            """
            PRAGMA auto_vacuum=FULL;
            BEGIN IMMEDIATE;
            CREATE TABLE examples(id TEXT PRIMARY KEY NOT NULL, record BLOB NOT NULL, flac BLOB);
            PRAGMA user_version=1;
            COMMIT;
            """, nil, nil, nil) == SQLITE_OK
        else { throw failure }
      } else if version != 1 && version != 2 {
        throw failure
      }
      if version < 2 {
        guard
          sqlite3_exec(
            db,
            """
            BEGIN IMMEDIATE;
            CREATE TABLE IF NOT EXISTS recent(id TEXT PRIMARY KEY NOT NULL, record BLOB NOT NULL, flac BLOB);
            PRAGMA user_version=2;
            COMMIT;
            """, nil, nil, nil) == SQLITE_OK
        else { throw failure }
      }
      return db
    } catch {
      sqlite3_close(db)
      throw error
    }
  }

  private func statement<T>(
    _ db: OpaquePointer, _ sql: String, id: UUID? = nil,
    _ work: (OpaquePointer) throws -> T
  ) throws -> T {
    var raw: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &raw, nil) == SQLITE_OK, let s = raw else {
      throw failure
    }
    defer { sqlite3_finalize(s) }
    if let id,
      sqlite3_bind_text(
        s, 1, id.uuidString, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) != SQLITE_OK
    {
      throw failure
    }
    return try work(s)
  }

  private func bind(_ data: Data, _ s: OpaquePointer, _ i: Int32) throws {
    let status = data.withUnsafeBytes {
      sqlite3_bind_blob(
        s, i, $0.baseAddress, Int32($0.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }
    guard status == SQLITE_OK else { throw failure }
  }

  func save(_ example: Example, inserting: Bool, audio: Data? = nil, promote: Bool = false) throws {
    guard let db = try open(create: inserting) else { throw failure }
    defer { sqlite3_close(db) }
    if promote {
      guard !temporary, example.isTyped || audio != nil,
        sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK
      else { throw failure }
    }
    let sql =
      inserting
      ? "INSERT INTO \(table)(id,record,flac) VALUES(?1,?2,?3)"
      : "UPDATE \(table) SET record=?2" + (audio == nil ? "" : ",flac=?3") + " WHERE id=?1"
    try statement(db, sql, id: example.id) { s in
      try bind(JSONEncoder().encode(example), s, 2)
      if let audio { try bind(audio, s, 3) }
      guard sqlite3_step(s) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure }
    }
    if promote {
      try statement(db, "DELETE FROM recent WHERE id=?1", id: example.id) { s in
        guard sqlite3_step(s) == SQLITE_DONE else { throw failure }
      }
      guard sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else { throw failure }
    }
  }

  // Commit split protection before the staged folder can become visible.
  func freezeSplits(_ changes: [Example]) throws {
    guard !changes.isEmpty else { return }
    guard !temporary, let db = try open(create: false) else { throw failure }
    defer { sqlite3_close(db) }
    guard sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else { throw failure }
    do {
      for row in changes {
        try statement(db, "UPDATE examples SET record=?2 WHERE id=?1", id: row.id) { s in
          try bind(JSONEncoder().encode(row), s, 2)
          guard sqlite3_step(s) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure }
        }
      }
      guard sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else { throw failure }
    } catch {
      sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
      throw error
    }
  }

  func hasRows() throws -> Bool {
    guard let db = try open(create: false) else { return false }
    defer { sqlite3_close(db) }
    return try statement(db, "SELECT 1 FROM examples LIMIT 1") { s in
      switch sqlite3_step(s) {
      case SQLITE_ROW: return true
      case SQLITE_DONE: return false
      default: throw failure
      }
    }
  }

  func index(matching ids: Set<UUID>? = nil) throws -> [UUID: Bool] {
    guard let db = try open(create: false) else { return [:] }
    defer { sqlite3_close(db) }
    let filter =
      ids.map {
        " WHERE id IN (" + $0.map { "'" + $0.uuidString + "'" }.joined(separator: ",") + ")"
      } ?? ""
    return try statement(db, "SELECT id,flac IS NOT NULL FROM \(table)" + filter) { s in
      var ids = [UUID: Bool]()
      while true {
        let status = sqlite3_step(s)
        if status == SQLITE_DONE { return ids }
        guard status == SQLITE_ROW, let value = sqlite3_column_text(s, 0),
          let id = UUID(uuidString: String(cString: value))
        else { throw failure }
        ids[id] = sqlite3_column_int(s, 1) != 0
      }
    }
  }

  func load(_ id: UUID) throws -> Example? {
    guard let db = try open(create: false) else { return nil }
    defer { sqlite3_close(db) }
    return try statement(db, "SELECT record FROM \(table) WHERE id=?1", id: id) { s in
      let result = sqlite3_step(s)
      if result == SQLITE_DONE { return nil }
      guard result == SQLITE_ROW, let bytes = sqlite3_column_blob(s, 0) else { throw failure }
      let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(s, 0)))
      let row = try JSONDecoder().decode(Example.self, from: data)
      guard row.id == id else { throw failure }
      return row
    }
  }

  func audio(_ id: UUID) throws -> Data? {
    guard let db = try open(create: false) else { return nil }
    defer { sqlite3_close(db) }
    return try statement(db, "SELECT flac FROM \(table) WHERE id=?1", id: id) { s in
      let result = sqlite3_step(s)
      if result == SQLITE_DONE { return nil }
      guard result == SQLITE_ROW else { throw failure }
      guard let bytes = sqlite3_column_blob(s, 0) else { return nil }
      return Data(bytes: bytes, count: Int(sqlite3_column_bytes(s, 0)))
    }
  }

  func delete(_ id: UUID) throws {
    guard let db = try open(create: false) else { throw failure }
    defer { sqlite3_close(db) }
    if !temporary {
      guard sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else { throw failure }
      try statement(db, "DELETE FROM recent WHERE id=?1", id: id) { s in
        guard sqlite3_step(s) == SQLITE_DONE else { throw failure }
      }
    }
    try statement(db, "DELETE FROM \(table) WHERE id=?1", id: id) { s in
      guard sqlite3_step(s) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure }
    }
    if !temporary, sqlite3_exec(db, "COMMIT", nil, nil, nil) != SQLITE_OK { throw failure }
  }

  var databaseBytes: Int {
    (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
  }

  func catalog() throws -> DatasetCatalog {
    guard let db = try open(create: false) else { return DatasetCatalog() }
    defer { sqlite3_close(db) }
    var catalog = DatasetCatalog()
    catalog.bytes = databaseBytes
    // STREAMINFO holds the sample count. Avoid loading the audio collection into memory.
    try statement(db, "SELECT id,record,substr(flac,1,42) FROM \(table) ORDER BY rowid DESC") { s in
      while true {
        let status = sqlite3_step(s)
        if status == SQLITE_DONE { break }
        guard status == SQLITE_ROW, let id = sqlite3_column_text(s, 0),
          let bytes = sqlite3_column_blob(s, 1)
        else { throw failure }
        let example = try JSONDecoder().decode(
          Example.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(s, 1))))
        guard example.id.uuidString == String(cString: id) else { throw failure }
        let header = sqlite3_column_blob(s, 2).map {
          Data(bytes: $0, count: Int(sqlite3_column_bytes(s, 2)))
        }
        catalog.examples.append(example)
        if let header {
          catalog.clips[example.id] = DatasetClip(header)
        }
      }
    }
    return catalog
  }

  func clear(audioOnly: Bool) throws {
    guard let db = try open(create: false) else { return }
    defer { sqlite3_close(db) }
    let sql: String
    if temporary {
      sql = audioOnly ? "UPDATE recent SET flac=NULL" : "DELETE FROM recent"
    } else {
      let changes =
        audioOnly
        ? "UPDATE recent SET flac=NULL; UPDATE examples SET flac=NULL WHERE flac IS NOT NULL;"
        : "DELETE FROM recent WHERE id IN (SELECT id FROM examples); DELETE FROM examples;"
      sql = "BEGIN IMMEDIATE; " + changes + " COMMIT;"
    }
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure }
  }
}
