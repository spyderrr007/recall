import Accelerate
import Foundation
import NaturalLanguage
import SQLite3

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
private func column(_ s: OpaquePointer, _ i: Int32) -> String {
  guard let ptr = sqlite3_column_text(s, i) else { return "" }
  return String(cString: ptr)
}

/// The part of the library a search looks at.
enum Scope: Hashable {
  case all, pinned
  case kind(String)
  case folder(String)

  fileprivate var condition: (sql: String, values: [String]) {
    switch self {
    case .all: return ("1", [])
    case .pinned: return ("d.pin=1", [])
    case .kind(let kind): return ("d.kind=?", [kind])
    // "0" is the character after "/", so this range is every path below the folder.
    case .folder(let path): return ("d.id>? AND d.id<?", [path + "/", path + "0"])
    }
  }
}

struct Hit: Identifiable, Equatable {
  let id: String, title: String, kind: String, snippet: String
  let date: Date
  let pinned: Bool
  /// The passage that made Smart search pick this document. Nil for keyword matches.
  var passage: String?
  /// True when the document matches only part of the query or only its meaning.
  var loose = false
}

struct Results {
  var hits: [Hit] = []
  var matched = 0
  var total = 0, saved = 0
  var kinds: [String: Int] = [:]
  var smart = false
  var terms: [String] = []

  /// Finds the terms at the start of words. A term that never starts a word is marked wherever it occurs.
  static func highlights(in text: String, terms: [String]) -> [Range<String.Index>] {
    var ranges = [Range<String.Index>]()
    for term in terms {
      guard let first = term.first else { continue }
      let prefix = first.isLetter || first.isNumber
      var leading = [Range<String.Index>](), inner = [Range<String.Index>]()
      var start = text.startIndex
      while start < text.endIndex, let match = text.range(
        of: term, options: [.caseInsensitive, .diacriticInsensitive], range: start..<text.endIndex
      ), !match.isEmpty {
        start = match.upperBound
        if prefix && match.lowerBound > text.startIndex {
          let previous = text[text.index(before: match.lowerBound)]
          if previous.isLetter || previous.isNumber {
            inner.append(match)
            continue
          }
        }
        leading.append(match)
      }
      ranges += leading.isEmpty ? inner : leading
      // "docker/compose" also finds "Docker Compose", so mark its words when the term itself is not there.
      let parts = Search.parts(of: term)
      if leading.isEmpty && inner.isEmpty && parts.count > 1 { ranges += highlights(in: text, terms: parts) }
    }
    return ranges
  }
}

/// A numbered excerpt the assistant may quote.
struct Source: Identifiable, Equatable {
  let number: Int
  let document: String, title: String, kind: String, excerpt: String
  var id: Int { number }
}

struct Folder: Identifiable, Equatable {
  let path: String
  var watched: Bool
  var id: String { path }
  var name: String { (path as NSString).lastPathComponent }
}

/// Size and date of a file when Recall last read it, and why reading failed if it did.
struct Known: Equatable {
  let date: Date
  let bytes: Int?
  var indexed = true
  var failure: String?
  /// The user removed this file from a tracked folder, so syncing leaves it out even if it changes.
  var removed: Bool { failure != nil && bytes == nil }

  static func now(_ url: URL) -> Known? {
    guard let r = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
      let date = r.contentModificationDate, let bytes = r.fileSize
    else { return nil }
    return Known(date: date, bytes: bytes)
  }
  func matches(_ url: URL) -> Bool {
    guard let bytes, let now = Self.now(url) else { return false }
    return now.bytes == bytes && abs(now.date.timeIntervalSince(date)) < 0.001
  }
}

/// Apple's sentence model crashes when two threads use it at once, so the process shares this one actor.
actor Encoder {
  static let english = Encoder()
  static let revision = NLEmbedding.currentSentenceEmbeddingRevision(for: .english)
  private lazy var model = NLEmbedding.sentenceEmbedding(for: .english)
  var isAvailable: Bool { model != nil }

  func vector(for text: String) -> [Float]? {
    guard let values = model?.vector(for: text) else { return nil }
    let vector = values.map { Float($0) }
    let norm = sqrt(vDSP.sumOfSquares(vector))
    return norm > 0 ? vDSP.divide(vector, norm) : nil
  }
}

actor Search {
  private static let version: Int32 = 1
  private static let pageSize = 200, browseSize = 500
  private var db: OpaquePointer?
  private let encoder: Encoder?

  init(path: String, semantic: Bool = true) throws {
    var raw: OpaquePointer?
    guard sqlite3_open(path, &raw) == SQLITE_OK, let raw else {
      sqlite3_close(raw)
      throw RecallError("Unable to open the local index.")
    }
    do { try Self.prepare(raw) } catch {
      sqlite3_close(raw)
      throw error
    }
    db = raw
    encoder = semantic ? .english : nil
  }
  deinit { sqlite3_close(db) }

  /// Creates the schema or upgrades an older one. Upgrades only add to it, so no indexed text is rewritten.
  private static func prepare(_ db: OpaquePointer) throws {
    func run(_ sql: String) throws {
      guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
        throw RecallError("Could not open the Recall index. \(String(cString: sqlite3_errmsg(db)))")
      }
    }
    func isCurrent() throws -> Bool {
      var stmt: OpaquePointer?
      defer { sqlite3_finalize(stmt) }
      guard sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &stmt, nil) == SQLITE_OK,
        sqlite3_step(stmt) == SQLITE_ROW
      else { throw RecallError("Could not read the Recall index. \(String(cString: sqlite3_errmsg(db)))") }
      let found = sqlite3_column_int(stmt, 0)
      guard found <= version else {
        throw RecallError("This index was made by a newer version of Recall. Update the app to open it.")
      }
      return found == version
    }
    sqlite3_busy_timeout(db, 3000)
    try run("PRAGMA secure_delete=ON; PRAGMA foreign_keys=ON;")
    guard try !isCurrent() else { return }
    try run("BEGIN IMMEDIATE")
    do {
      // Another copy of the app may have upgraded the index while this one waited for the lock.
      if try isCurrent() {
        try run("ROLLBACK")
        return
      }
      try run(
        """
        CREATE TABLE IF NOT EXISTS docs(id TEXT PRIMARY KEY,title TEXT NOT NULL,kind TEXT,body TEXT,stamp REAL,pin INTEGER DEFAULT 0);
        CREATE VIRTUAL TABLE IF NOT EXISTS ft USING fts5(id UNINDEXED, title, body, tokenize='unicode61 remove_diacritics 2');
        CREATE TABLE IF NOT EXISTS vectors(doc TEXT REFERENCES docs(id) ON DELETE CASCADE, excerpt TEXT, embedding BLOB);
        CREATE INDEX IF NOT EXISTS vec_doc ON vectors(doc);
        ALTER TABLE docs ADD COLUMN size INTEGER;
        ALTER TABLE docs ADD COLUMN note TEXT;
        ALTER TABLE docs ADD COLUMN embedded INTEGER NOT NULL DEFAULT 0;
        CREATE INDEX docs_recent ON docs(pin DESC, stamp DESC, id);
        CREATE INDEX docs_kind ON docs(kind, pin);
        CREATE INDEX docs_embedded ON docs(embedded);
        CREATE TABLE folders(path TEXT PRIMARY KEY, watched INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE failures(id TEXT PRIMARY KEY, stamp REAL, size INTEGER, reason TEXT);
        INSERT INTO ft(ft, rank) VALUES('secure-delete', 1);
        INSERT INTO ft(ft) VALUES('optimize');
        PRAGMA user_version=\(version);
        """)
      try run("COMMIT")
    } catch {
      try? run("ROLLBACK")
      throw error
    }
  }

  // MARK: SQLite

  private func error() -> RecallError { RecallError(String(cString: sqlite3_errmsg(db))) }
  private func statement(_ sql: String, _ values: [String?] = []) throws -> OpaquePointer {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw error() }
    for (i, value) in values.enumerated() {
      if let value { sqlite3_bind_text(stmt, Int32(i + 1), value, -1, transient) }
    }
    return stmt
  }
  /// False means the rows ran out. Anything else SQLite reports is an error, never an empty result.
  private func next(_ s: OpaquePointer) throws -> Bool {
    switch sqlite3_step(s) {
    case SQLITE_ROW: return true
    case SQLITE_DONE: return false
    default: throw error()
    }
  }
  private func rows<T>(_ sql: String, _ values: [String?] = [], _ read: (OpaquePointer) -> T) throws -> [T] {
    let s = try statement(sql, values)
    defer { sqlite3_finalize(s) }
    var out = [T]()
    while try next(s) {
      try Task.checkCancellation()
      out.append(read(s))
    }
    return out
  }
  private func run(_ sql: String, _ values: [String?] = []) throws {
    let s = try statement(sql, values)
    defer { sqlite3_finalize(s) }
    while try next(s) {}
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

  // MARK: Writing

  func put(_ entry: Entry, bytes: Int? = nil, note: String? = nil) throws {
    try transaction { try write(entry, bytes: bytes, note: note) }
  }
  /// Stores a file that a sync or refresh has read. Meanwhile the user may have removed the file, stopped
  /// tracking its folder or cleared the index, so this checks again before it adds anything.
  func update(_ entry: Entry, bytes: Int, note: String?, wasIndexed: Bool) throws -> Bool {
    var kept = false
    try transaction {
      let excluded = try count("SELECT count(*) FROM failures WHERE id=? AND size IS NULL", [entry.id]) > 0
      let present = try count("SELECT count(*) FROM docs WHERE id=?", [entry.id]) > 0
      let tracked = try count(
        "SELECT count(*) FROM folders WHERE substr(?1,1,length(path)+1)=path||'/'", [entry.id]) > 0
      guard !excluded, present || (!wasIndexed && tracked) else { return }
      try write(entry, bytes: bytes, note: note)
      kept = true
    }
    return kept
  }
  private func write(_ entry: Entry, bytes: Int?, note: String?) throws {
    let stamp = String(entry.date.timeIntervalSince1970), size = bytes.map(String.init)
    try run("DELETE FROM failures WHERE id=?", [entry.id])
    let same = try rows(
      "SELECT 1 FROM docs WHERE id=? AND title=? AND kind=? AND body=?",
      [entry.id, entry.title, entry.kind, entry.text]) { _ in true }
    if !same.isEmpty {
      try run("UPDATE docs SET stamp=?,size=?,note=? WHERE id=?", [stamp, size, note, entry.id])
      return
    }
    try run("DELETE FROM ft WHERE id=?", [entry.id])
    try run("DELETE FROM vectors WHERE doc=?", [entry.id])
    try run(
      """
      INSERT INTO docs(id,title,kind,body,stamp,size,note) VALUES(?,?,?,?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET title=excluded.title,kind=excluded.kind,body=excluded.body,
        stamp=excluded.stamp,size=excluded.size,note=excluded.note,embedded=0
      """,
      [entry.id, entry.title, entry.kind, entry.text, stamp, size, note])
    try run("INSERT INTO ft(id,title,body) VALUES(?,?,?)", [entry.id, entry.title, entry.text])
  }
  /// Follows a file whose path changed only in letter case, keeping its pin and vectors.
  func rename(_ old: String, to new: String) throws {
    try transaction {
      if try count("SELECT count(*) FROM docs WHERE id=?", [new]) > 0 {
        try run("UPDATE docs SET pin=max(pin,(SELECT pin FROM docs WHERE id=?)) WHERE id=?", [old, new])
        try run("DELETE FROM ft WHERE id=?", [old])
        try run("DELETE FROM docs WHERE id=?", [old])
        return
      }
      let title = (new as NSString).lastPathComponent
      try run("PRAGMA defer_foreign_keys=ON")
      try run("UPDATE docs SET id=?,title=? WHERE id=?", [new, title, old])
      try run("UPDATE vectors SET doc=? WHERE doc=?", [new, old])
      try run("UPDATE ft SET id=?,title=? WHERE id=?", [new, title, old])
    }
  }
  func renameExclusion(_ old: String, to new: String) throws {
    try run("UPDATE OR REPLACE failures SET id=? WHERE id=?", [new, old])
  }

  /// Adds Smart search vectors for one waiting document and returns how many still wait.
  /// Progress is stored per document, so this resumes after a restart.
  func embedNext() async throws -> Int {
    guard let encoder, await encoder.isAvailable else { return 0 }
    let revision = String(Encoder.revision)
    guard let item = try rows(
      "SELECT id,title,kind,body FROM docs WHERE embedded<>CAST(? AS INTEGER) LIMIT 1", [revision],
      { (id: column($0, 0), title: column($0, 1), kind: column($0, 2), body: column($0, 3)) }).first
    else { return 0 }
    var made = [(String, [Float])]()
    // Sentence vectors of source code match unrelated questions, so code stays keyword-only.
    if item.kind != "Code" {
      for (passage, context) in Self.passages(title: item.title, body: item.body) {
        try Task.checkCancellation()
        if let vector = await encoder.vector(for: context) { made.append((passage, vector)) }
      }
    }
    try transaction {
      // The document may have changed or gone while the model was working.
      try run(
        "UPDATE docs SET embedded=CAST(? AS INTEGER) WHERE id=? AND title=? AND body=?",
        [revision, item.id, item.title, item.body])
      guard sqlite3_changes(db) == 1 else { return }
      try run("DELETE FROM vectors WHERE doc=?", [item.id])
      for (passage, vector) in made {
        let s = try statement("INSERT INTO vectors(doc,excerpt,embedding) VALUES(?,?,?)", [item.id, passage])
        defer { sqlite3_finalize(s) }
        _ = vector.withUnsafeBytes { sqlite3_bind_blob(s, 3, $0.baseAddress, Int32($0.count), transient) }
        _ = try next(s)
      }
    }
    return try waiting()
  }
  func waiting() throws -> Int {
    guard encoder != nil else { return 0 }
    return try rows(
      "SELECT count(*) FROM docs WHERE embedded<>CAST(? AS INTEGER)", [String(Encoder.revision)]
    ) { Int(sqlite3_column_int64($0, 0)) }.first ?? 0
  }
  private static func passages(title: String, body: String) -> [(passage: String, context: String)] {
    var out = [(String, String)]()
    if let opening = body.prefix(240).split(whereSeparator: { ".!?\n".contains($0) }).first, opening.count > 10 {
      out.append((String(opening), String(opening)))
    }
    var rest = body[...]
    for _ in 0..<12 where !rest.isEmpty {
      let part = String(rest.prefix(700))
      out.append((part, title + " " + part))
      rest = rest.dropFirst(650)
    }
    return out
  }

  /// `exclude` keeps a file in a tracked folder from returning with the next sync.
  func remove(_ id: String, exclude: Bool = true) throws {
    try transaction {
      try run("DELETE FROM ft WHERE id=?", [id])
      try run("DELETE FROM docs WHERE id=?", [id])
      if exclude {
        try run(
          """
          INSERT OR REPLACE INTO failures(id,reason)
          SELECT ?1,'Removed from Recall' WHERE EXISTS(SELECT 1 FROM folders WHERE substr(?1,1,length(path)+1)=path||'/')
          """, [id])
      }
    }
  }
  func clear() throws {
    try transaction {
      for table in ["ft", "docs", "vectors", "folders", "failures"] { try run("DELETE FROM \(table)") }
      try run("INSERT INTO ft(ft) VALUES('optimize')")
    }
    try run("VACUUM")
  }
  func setPinned(_ id: String, _ pinned: Bool) throws {
    try run("UPDATE docs SET pin=\(pinned ? 1 : 0) WHERE id=?", [id])
  }

  // MARK: Files and folders

  /// Remembers a file whose contents cannot be indexed. `seen` is its state from before it was read.
  func recordFailure(_ url: URL, _ reason: String, seen: Known) throws {
    guard let bytes = seen.bytes else { return }
    // An exclusion by the user outranks a failure.
    try run(
      """
      INSERT INTO failures(id,stamp,size,reason) VALUES(?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET stamp=excluded.stamp,size=excluded.size,reason=excluded.reason WHERE size IS NOT NULL
      """, [url.path, String(seen.date.timeIntervalSince1970), String(bytes), reason])
  }
  /// Every indexed or failed file, by path. A failure is newer than the text indexed before it.
  func known() throws -> [String: Known] {
    func read(_ s: OpaquePointer) -> (String, Known) {
      (
        column(s, 0),
        Known(
          date: Date(timeIntervalSince1970: sqlite3_column_double(s, 1)),
          bytes: sqlite3_column_type(s, 2) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(s, 2)))
      )
    }
    var out = Dictionary(
      try rows("SELECT id,stamp,size FROM docs WHERE id>='/' AND id<'0'") { read($0) }, uniquingKeysWith: { $1 })
    for (path, failed, reason) in try rows("SELECT id,stamp,size,reason FROM failures", [], { s in
      (column(s, 0), read(s).1, column(s, 3))
    }) {
      out[path] = Known(date: failed.date, bytes: failed.bytes, indexed: out[path] != nil, failure: reason)
    }
    return out
  }
  func folders() throws -> [Folder] {
    try rows("SELECT path,watched FROM folders ORDER BY path") {
      Folder(path: column($0, 0), watched: sqlite3_column_int($0, 1) == 1)
    }
  }
  /// Remembers a folder. Adding a known folder again keeps its sync setting.
  func track(_ path: String) throws { try run("INSERT OR IGNORE INTO folders(path) VALUES(?)", [path]) }
  func setWatched(_ path: String, _ watched: Bool) throws {
    try run("UPDATE folders SET watched=\(watched ? 1 : 0) WHERE path=?", [path])
  }
  func untrack(_ path: String) throws {
    try transaction {
      try run("DELETE FROM folders WHERE path=?", [path])
      try run(
        """
        DELETE FROM failures WHERE id>? AND id<?
        AND NOT EXISTS(SELECT 1 FROM folders WHERE substr(failures.id,1,length(path)+1)=path||'/')
        """, [path + "/", path + "0"])
    }
  }

  // MARK: Reading

  func get(_ id: String) throws -> (entry: Entry, note: String?, pinned: Bool)? {
    try rows("SELECT id,title,kind,body,stamp,note,pin FROM docs WHERE id=?", [id]) { s in
      (
        Entry(
          id: column(s, 0), title: column(s, 1), kind: column(s, 2), text: column(s, 3),
          date: Date(timeIntervalSince1970: sqlite3_column_double(s, 4))),
        sqlite3_column_type(s, 5) == SQLITE_NULL ? nil : column(s, 5), sqlite3_column_int(s, 6) == 1
      )
    }.first
  }

  func find(_ query: String, in scope: Scope = .all, smart: Bool = true) async throws -> Results {
    try Task.checkCancellation()
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let words = Self.words(q), parts = words.flatMap(Self.parts)
    // Single words are answered better by the keyword index than by a sentence model.
    let vector = smart && parts.count > 1 ? await encoder?.vector(for: q) : nil
    var out = Results(smart: await encoder?.isAvailable ?? false)
    try Task.checkCancellation()

    for (kind, count, pinned) in try rows(
      "SELECT kind,count(*),sum(pin) FROM docs GROUP BY kind", [],
      { (column($0, 0), Int(sqlite3_column_int64($0, 1)), Int(sqlite3_column_int64($0, 2))) })
    {
      out.kinds[kind] = count
      out.total += count
      out.saved += pinned
    }
    let (condition, values) = scope.condition
    if q.isEmpty {
      out.hits = try rows(
        "SELECT \(Self.fields),substr(d.body,1,250) FROM docs d WHERE \(condition) ORDER BY d.pin DESC,d.stamp DESC,d.id LIMIT \(Self.browseSize)",
        values, Self.hit)
      out.matched = out.hits.count < Self.browseSize ? out.hits.count
        : try count("SELECT count(*) FROM docs d WHERE \(condition)", values)
      return out
    }
    guard !words.isEmpty else {
      out.terms = [q]
      out.hits = try containing([q], scope)
      out.matched = out.hits.count
      return out
    }
    out.terms = words
    let source = "FROM ft CROSS JOIN docs d ON d.id=ft.id WHERE ft MATCH ? AND \(condition)"
    func ranked(_ match: String) throws -> [Hit] {
      try rows(
        "SELECT \(Self.fields),snippet(ft,2,'','',' … ',20) \(source) AND rank MATCH 'bm25(0,6.0,1.0)' ORDER BY rank LIMIT \(Self.pageSize)",
        [match] + values, Self.hit)
    }
    let every = words.map(Self.prefix).joined(separator: " AND ")
    out.hits = try ranked(every)
    out.matched = out.hits.count < Self.pageSize ? out.hits.count : try count("SELECT count(*) \(source)", [every] + values)

    // The tokenizer drops symbols, so "C++" matches every word with a c. Documents that contain the term
    // as typed come first, including those beyond the first page.
    if out.hits.count > 1, words.contains(where: { $0.contains { !$0.isLetter && !$0.isNumber } }) {
      let typed = try containing(words, scope), literal = Set(typed.map(\.id)), paged = Set(out.hits.map(\.id))
      out.hits = out.hits.filter { literal.contains($0.id) } + typed.filter { !paged.contains($0.id) }
        + out.hits.filter { !literal.contains($0.id) }
    }
    var seen = Set(out.hits.map(\.id))
    func add(_ hits: [Hit]) {
      for hit in hits where seen.insert(hit.id).inserted { out.hits.append(hit) }
    }
    if out.hits.count < 5 {
      if out.hits.isEmpty && parts != words {
        add(try ranked(parts.map(Self.prefix).joined(separator: " AND ")))
      }
      // Finds "profile" inside getUserProfile, and text in scripts without spaces between words.
      if words.contains(where: { $0.count > 2 || $0.unicodeScalars.contains { $0.value > 0x2E80 } }) {
        add(try containing(words, scope))
      }
      out.matched = out.hits.count
      // Unrelated short texts score up to about 0.52, like many related ones. So a guess needs a
      // clearly higher score to stand next to real matches than when there is nothing else to show.
      let alone = out.hits.isEmpty
      add(try loose(parts, vector, scope, limit: alone ? 8 : 3, floor: alone ? 0.47 : 0.56).map(\.hit))
    }
    return out
  }

  /// One document as a list row, if it is within the scope.
  func hit(_ id: String, in scope: Scope) throws -> Hit? {
    let (condition, values) = scope.condition
    return try rows("SELECT \(Self.fields),substr(d.body,1,250) FROM docs d WHERE d.id=? AND \(condition)", [id] + values, Self.hit).first
  }

  /// Picks the passages that best fit a question, from different documents.
  func sources(for question: String, limit: Int = 6) async throws -> [Source] {
    let vector = await encoder?.vector(for: question)
    try Task.checkCancellation()
    return try loose(Self.words(question).flatMap(Self.parts), vector, .all, limit: limit, floor: 0.42, words: 60).enumerated().map { i, item in
      let whole = try rows("SELECT body FROM docs WHERE id=? AND length(body)<=900", [item.hit.id]) { column($0, 0) }.first
      return Source(
        number: i + 1, document: item.hit.id, title: item.hit.title, kind: item.hit.kind,
        excerpt: whole ?? item.excerpt)
    }
  }

  private static let fields = "d.id,d.title,d.kind,d.stamp,d.pin"
  private static func hit(_ s: OpaquePointer) -> Hit {
    Hit(
      id: column(s, 0), title: column(s, 1), kind: column(s, 2), snippet: flat(column(s, 5)),
      date: Date(timeIntervalSince1970: sqlite3_column_double(s, 3)), pinned: sqlite3_column_int(s, 4) == 1)
  }
  private static func flat(_ text: String) -> String {
    text.prefix(280).split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }
  private func count(_ sql: String, _ values: [String?]) throws -> Int {
    try rows(sql, values) { Int(sqlite3_column_int64($0, 0)) }.first ?? 0
  }

  private static func words(_ query: String) -> [String] {
    query.lowercased().split(whereSeparator: \.isWhitespace)
      .map { $0.replacingOccurrences(of: "\"", with: "") }
      .filter { $0.contains { $0.isLetter || $0.isNumber } }.prefix(24).map { $0 }
  }
  /// The words inside a term such as "docker/compose".
  static func parts(of term: String) -> [String] { term.split { !$0.isLetter && !$0.isNumber }.map(String.init) }
  private static func prefix(_ word: String) -> String { "\"\(word)\"*" }
  private static let common = Set(
    "a about an and any are as at be by can did do does for from had has have how i if in into is it its me my of on or our should that the their there this to was we were what when where which who why will with would you your"
      .split(separator: " ").map(String.init))

  /// Documents that contain every term anywhere in the text or title.
  private func containing(_ terms: [String], _ scope: Scope) throws -> [Hit] {
    let (condition, values) = scope.condition
    let patterns = terms.map { term in
      "%" + term.map { "\\%_".contains($0) ? "\\\($0)" : String($0) }.joined() + "%"
    }
    let each = patterns.map { _ in "(d.body LIKE ? ESCAPE '\\' OR d.title LIKE ? ESCAPE '\\')" }
    let first = terms[0]
    return try rows(
      """
      SELECT \(Self.fields),substr(d.body,max(1,instr(lower(d.body),lower(?))-60),250) FROM docs d
      WHERE \(each.joined(separator: " AND ")) AND \(condition) ORDER BY d.pin DESC,d.stamp DESC,d.id LIMIT \(Self.pageSize)
      """, [first] + patterns.flatMap { [$0, $0] } + values, Self.hit)
  }

  /// Ranks documents by any of the words and by meaning, then merges both orders.
  private func loose(
    _ words: [String], _ vector: [Float]?, _ scope: Scope, limit: Int = 8, floor: Double = 0.47, words length: Int = 20
  ) throws -> [(hit: Hit, excerpt: String)] {
    let (condition, values) = scope.condition
    var found = [String: (hit: Hit, excerpt: String, score: Double)]()
    func merge(_ hit: Hit, _ excerpt: String, rank: Int) {
      let score = 1 / Double(20 + rank)
      if var known = found[hit.id] {
        known.hit.passage = known.hit.passage ?? hit.passage
        known.score += score
        found[hit.id] = known
      } else {
        var hit = hit
        hit.loose = true
        found[hit.id] = (hit, excerpt, score)
      }
    }
    let telling = words.filter { !Self.common.contains($0) }
    if !telling.isEmpty {
      let any = telling.map(Self.prefix).joined(separator: " OR ")
      let hits = try rows(
        """
        SELECT \(Self.fields),snippet(ft,2,'','',' … ',\(length)) FROM ft CROSS JOIN docs d ON d.id=ft.id
        WHERE ft MATCH ? AND \(condition) AND rank MATCH 'bm25(0,6.0,1.0)' ORDER BY rank LIMIT \(limit)
        """, [any] + values) { (Self.hit($0), column($0, 5)) }
      for (rank, hit) in hits.enumerated() { merge(hit.0, hit.1, rank: rank) }
    }
    if let vector {
      var best = [String: (similarity: Double, row: Int64)]()
      let s = try statement(
        "SELECT v.doc,v.rowid,v.embedding FROM vectors v"
          + (scope == .all ? "" : " JOIN docs d ON d.id=v.doc WHERE \(condition)"), values)
      defer { sqlite3_finalize(s) }
      while try next(s) {
        try Task.checkCancellation()
        guard sqlite3_column_bytes(s, 2) == Int32(vector.count * MemoryLayout<Float>.stride),
          let data = sqlite3_column_blob(s, 2)
        else { continue }
        let stored = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: vector.count)
        let similarity = Double(vDSP.dot(vector, stored))
        guard similarity > floor else { continue }
        let id = column(s, 0)
        if similarity > best[id]?.similarity ?? 0 { best[id] = (similarity, sqlite3_column_int64(s, 1)) }
      }
      let top = best.sorted { ($0.value.similarity, $1.key) > ($1.value.similarity, $0.key) }.prefix(min(limit, 6))
      for (rank, match) in top.enumerated() {
        let hits = try rows(
          "SELECT \(Self.fields),v.excerpt FROM vectors v JOIN docs d ON d.id=v.doc WHERE v.rowid=\(match.value.row)"
        ) { s -> (Hit, String) in
          var hit = Self.hit(s)
          hit.passage = column(s, 5)
          return (hit, column(s, 5))
        }
        if let hit = hits.first { merge(hit.0, hit.1, rank: rank) }
      }
    }
    return found.values.sorted { ($0.score, $1.hit.id) > ($1.score, $0.hit.id) }.prefix(limit).map { ($0.hit, $0.excerpt) }
  }
}
