import Accelerate
import Foundation
import NaturalLanguage
import SQLite3

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
private func bind(_ s: OpaquePointer, _ i: Int32, _ v: String) {
  sqlite3_bind_text(s, i, v, -1, transient)
}
private func column(_ s: OpaquePointer, _ i: Int32) -> String {
  guard let ptr = sqlite3_column_text(s, i) else { return "" }
  return String(cString: ptr)
}
struct Hit: Identifiable {
  let id: String, title: String, kind: String, snippet: String
  let date: Date
  let pinned: Bool, concept: Bool
  let score: Double
}
struct Results {
  var hits: [Hit] = []
  var total = 0, saved = 0
  var smart = false
}

actor Search {
  private var db: OpaquePointer?
  private let encoder: NLEmbedding?
  init(path: String, semantic: Bool = true) throws {
    var raw: OpaquePointer?
    guard sqlite3_open(path, &raw) == SQLITE_OK, let raw else {
      sqlite3_close(raw)
      throw RecallError("Unable to open the local index.")
    }
    sqlite3_busy_timeout(raw, 3000)
    let schema = """
      PRAGMA secure_delete=ON;
      PRAGMA foreign_keys=ON;
      CREATE TABLE IF NOT EXISTS docs(id TEXT PRIMARY KEY,title TEXT NOT NULL,kind TEXT,body TEXT,stamp REAL,pin INTEGER DEFAULT 0);
      CREATE VIRTUAL TABLE IF NOT EXISTS ft USING fts5(id UNINDEXED, title, body, tokenize='unicode61 remove_diacritics 2');
      CREATE TABLE IF NOT EXISTS vectors(doc TEXT REFERENCES docs(id) ON DELETE CASCADE, excerpt TEXT, embedding BLOB);
      CREATE INDEX IF NOT EXISTS vec_doc ON vectors(doc);
      """
    guard sqlite3_exec(raw, schema, nil, nil, nil) == SQLITE_OK else {
      sqlite3_close(raw)
      throw RecallError("Could not create the Recall index.")
    }
    db = raw
    encoder = semantic ? NLEmbedding.sentenceEmbedding(for: .english) : nil
  }
  deinit { sqlite3_close(db) }
  private func error() -> RecallError { RecallError(String(cString: sqlite3_errmsg(db))) }
  private func statement(_ sql: String) throws -> OpaquePointer {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw error() }
    return stmt
  }
  private func run(_ sql: String, _ args: [String] = []) throws {
    let s = try statement(sql)
    defer { sqlite3_finalize(s) }
    for (i, arg) in args.enumerated() { bind(s, Int32(i + 1), arg) }
    guard sqlite3_step(s) == SQLITE_DONE else { throw error() }
  }
  private func transaction(_ actions: () throws -> Void) throws {
    try run("BEGIN IMMEDIATE")
    do {
      try actions()
      try run("COMMIT")
    } catch {
      try? run("ROLLBACK")
      throw error
    }
  }
  private func normalized(_ text: String) -> [Float]? {
    guard let values = encoder?.vector(for: text) else { return nil }
    let vector = values.map { Float($0) }
    let norm = sqrt(vDSP.sumOfSquares(vector))
    guard norm > 0 else { return nil }
    return vDSP.divide(vector, norm)
  }
  func put(_ entry: Entry) throws {
    var excerpts: [(String, [Float])] = []
    if encoder != nil {
      if let opening = entry.text.prefix(240).split(whereSeparator: { ".!?\n".contains($0) }).first,
        opening.count > 10, let v = normalized(String(opening))
      {
        excerpts.append((String(opening), v))
      }
      var body = entry.text[...]
      for _ in 0..<12 where !body.isEmpty {
        let part = String(body.prefix(700))
        if let v = normalized(entry.title + " " + part) { excerpts.append((part, v)) }
        body = body.dropFirst(650)
      }
    }
    try transaction {
      try run("DELETE FROM ft WHERE id=?", [entry.id])
      try run("DELETE FROM vectors WHERE doc=?", [entry.id])
      try run(
        """
        INSERT INTO docs(id,title,kind,body,stamp) VALUES(?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET title=excluded.title,kind=excluded.kind,body=excluded.body,stamp=excluded.stamp
        """,
        [entry.id, entry.title, entry.kind, entry.text, String(entry.date.timeIntervalSince1970)])
      try run("INSERT INTO ft(id,title,body) VALUES(?,?,?)", [entry.id, entry.title, entry.text])
      let s = try statement("INSERT INTO vectors(doc,excerpt,embedding) VALUES(?,?,?)")
      defer { sqlite3_finalize(s) }
      for (part, v) in excerpts {
        sqlite3_reset(s)
        bind(s, 1, entry.id)
        bind(s, 2, part)
        _ = v.withUnsafeBytes {
          sqlite3_bind_blob(s, 3, $0.baseAddress, Int32($0.count), transient)
        }
        guard sqlite3_step(s) == SQLITE_DONE else { throw error() }
      }
    }
  }
  func remove(_ id: String) throws {
    try transaction {
      try run("DELETE FROM ft WHERE id=?", [id])
      try run("DELETE FROM docs WHERE id=?", [id])
    }
  }
  func clear() throws {
    try transaction {
      try run("DELETE FROM ft")
      try run("DELETE FROM docs")
      try run("INSERT INTO ft(ft) VALUES('optimize')")
    }
    try run("VACUUM")
  }
  func toggle(_ id: String) throws { try run("UPDATE docs SET pin=1-pin WHERE id=?", [id]) }
  func get(_ id: String) throws -> Entry? {
    let s = try statement("SELECT id,title,kind,body,stamp FROM docs WHERE id=?")
    defer { sqlite3_finalize(s) }
    bind(s, 1, id)
    guard sqlite3_step(s) == SQLITE_ROW else { return nil }
    return Entry(
      id: column(s, 0), title: column(s, 1), kind: column(s, 2), text: column(s, 3),
      date: Date(timeIntervalSince1970: sqlite3_column_double(s, 4)))
  }
  func find(_ query: String, filter: String = "All", smart: Bool = true) throws -> Results {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    var out = Results(smart: encoder != nil)
    var matches = [String: (Double, String, Bool)]()
    let tokens = q.lowercased().split { !$0.isLetter && !$0.isNumber }.prefix(24)
    if !q.isEmpty && !tokens.isEmpty {
      let expr = tokens.map { "\"\($0)\"*" }.joined(separator: " AND ")
      let s = try statement(
        "SELECT id, snippet(ft,2,'','',' … ',20),bm25(ft,0,6,1) FROM ft WHERE ft MATCH ?")
      defer { sqlite3_finalize(s) }
      bind(s, 1, expr)
      while sqlite3_step(s) == SQLITE_ROW {
        matches[column(s, 0)] = (2 - sqlite3_column_double(s, 2), column(s, 1), false)
      }
    } else if !q.isEmpty {
      let s = try statement("SELECT id FROM docs WHERE instr(body,?) OR instr(title,?)")
      defer { sqlite3_finalize(s) }
      bind(s, 1, q)
      bind(s, 2, q)
      while sqlite3_step(s) == SQLITE_ROW { matches[column(s, 0)] = (2, "", false) }
    }
    if smart && q.count >= 3, let v = normalized(q) {
      let s = try statement("SELECT doc,excerpt,embedding FROM vectors")
      defer { sqlite3_finalize(s) }
      while sqlite3_step(s) == SQLITE_ROW {
        try Task.checkCancellation()
        let id = column(s, 0)
        if let match = matches[id], !match.2 { continue }
        guard sqlite3_column_bytes(s, 2) == Int32(v.count * MemoryLayout<Float>.stride),
          let data = sqlite3_column_blob(s, 2)
        else { continue }
        let buf = UnsafeBufferPointer(
          start: data.assumingMemoryBound(to: Float.self), count: v.count)
        let sim = Double(vDSP.dot(v, buf))
        if sim > max(0.47, matches[id]?.0 ?? 0) { matches[id] = (sim, column(s, 1), true) }
      }
    }
    let s = try statement(
      "SELECT id,title,kind,substr(body,1,250),stamp,pin FROM docs ORDER BY stamp DESC,id")
    defer { sqlite3_finalize(s) }
    while sqlite3_step(s) == SQLITE_ROW {
      let id = column(s, 0)
      let kind = column(s, 2)
      let pinned = sqlite3_column_int(s, 5) == 1
      out.total += 1
      if pinned { out.saved += 1 }
      guard filter == "All" || filter == kind || (filter == "Pinned" && pinned),
        q.isEmpty || matches[id] != nil
      else { continue }
      let m = matches[id]
      let snippet = (m?.1.isEmpty == false ? m!.1 : column(s, 3))
      out.hits.append(
        Hit(
          id: id, title: column(s, 1), kind: kind,
          snippet: String(snippet.prefix(280)).split(whereSeparator: { $0.isWhitespace }).joined(
            separator: " "), date: Date(timeIntervalSince1970: sqlite3_column_double(s, 4)),
          pinned: pinned, concept: m?.2 ?? false, score: m?.0 ?? 0))
    }
    out.hits.sort { a, b in
      if a.score != b.score { return a.score > b.score }
      if a.pinned != b.pinned { return a.pinned }
      return a.date > b.date
    }
    return out
  }
}
