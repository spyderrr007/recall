import Foundation

enum ImportSource {
  case selection([URL])
  case refresh
  case sync([String])
  case retry(ImportReport)
}

struct ImportReport: Identifiable {
  let id = UUID()
  var indexed = [URL]()
  var unchanged = 0
  /// Files left out on purpose. For a sync, folders that could not be checked.
  var skipped = [URL: String]()
  var failed = [URL: String]()
  /// Indexed files with a part left out, and which part.
  var partial = [URL: String]()
  /// Files from a synced folder that are gone from disk. Their indexed text stays until the user removes it.
  var missing = [URL]()
  /// Files a stopped import never reached.
  var remaining = [URL]()
  var stopped = false

  /// Adds what a later sync found, so an import the user still has to deal with is not lost.
  mutating func merge(_ later: ImportReport) {
    for url in later.indexed { failed[url] = nil }
    remaining = Set(remaining).subtracting(later.indexed).union(later.remaining).sorted { $0.path < $1.path }
    indexed = Set(indexed).union(later.indexed).sorted { $0.path < $1.path }
    failed.merge(later.failed) { $1 }
    skipped.merge(later.skipped) { $1 }
    partial.merge(later.partial) { $1 }
    missing = Set(missing).union(later.missing).filter { Search.isGone($0.path) }.sorted { $0.path < $1.path }
    unchanged = later.unchanged
    stopped = later.stopped
  }

  var canRetry: Bool { !failed.isEmpty || !remaining.isEmpty }
  var summary: String {
    var parts = ["\(indexed.count) indexed"]
    if stopped { parts.insert("Stopped", at: 0) }
    if unchanged > 0 { parts.append("\(unchanged) unchanged") }
    if !skipped.isEmpty { parts.append("\(skipped.count) skipped") }
    if !failed.isEmpty { parts.append("\(failed.count) failed") }
    if !missing.isEmpty { parts.append("\(missing.count) missing") }
    if !remaining.isEmpty { parts.append("\(remaining.count) left") }
    return parts.joined(separator: " · ")
  }
}

extension Search {
  /// Vision deadlocks when blocking requests take every thread in Swift's pool, and gains nothing past three.
  private static let readers = max(1, min(3, ProcessInfo.processInfo.activeProcessorCount / 2))

  // File reads and Vision run on their own tasks while the search actor serves the library.
  nonisolated func importFiles(
    _ source: ImportSource, progress: @MainActor (Int, Int, URL) -> Void
  ) async throws -> ImportReport {
    var report = ImportReport()
    var files: [URL]
    var known = try await known()
    var skipUnchanged = true, background = false
    switch source {
    case .selection(let urls):
      (files, report.skipped) = try Reader.files(urls)
      if files.isEmpty && report.skipped.isEmpty {
        throw RecallError("No supported files found. Try text, code, documents, PDFs or images.")
      }
    case .refresh:
      background = true
      files = known.filter(\.value.indexed).keys.sorted().map { URL(fileURLWithPath: $0) }
    case .sync(let folders):
      background = true
      var found = Set<URL>(), checked = [String]()
      for folder in folders {
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        // A folder on a disconnected disk is unavailable, which is not the same as emptied.
        guard FileManager.default.fileExists(atPath: folder) else {
          report.skipped[url] = "This folder is unavailable. Reconnect its disk or stop tracking it."
          continue
        }
        // Folders are checked one by one, so a problem with one does not stop the others.
        do {
          found.formUnion(try Reader.files([url]).files)
          checked.append(folder)
        } catch let error as RecallError { report.skipped[url] = error.message }
      }
      files = found.sorted { $0.path < $1.path }
      let paths = Set(files.map(\.path))
      let spelled = Dictionary(paths.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
      for (path, item) in known where !paths.contains(path) && checked.contains(where: { path.hasPrefix($0 + "/") }) {
        let url = URL(fileURLWithPath: path)
        if let renamed = spelled[path.lowercased()] {
          if item.indexed { try await rename(path, to: renamed) }
          if item.removed { try await renameExclusion(path, to: renamed) }
          known[renamed] = known[renamed] ?? item
        } else if item.indexed && Reader.looksSensitive(url) {
          // Indexed by a version that did not recognize this name.
          try await remove(path, exclude: false)
          report.failed[url] = "This filename may contain sensitive data. Recall removed its indexed text."
        } else if item.indexed && Self.isGone(path) {
          report.missing.append(URL(fileURLWithPath: path))
        }
      }
      report.missing.sort { $0.path < $1.path }
    case .retry(let previous):
      report = previous
      files = Set(previous.failed.keys).union(previous.remaining).sorted { $0.path < $1.path }
      report.stopped = false
      report.failed = [:]
      report.remaining = []
      skipUnchanged = false
    }
    if skipUnchanged {
      var syncing = false
      if case .sync = source { syncing = true }
      files = files.filter { file in
        guard let item = known[file.path] else { return true }
        // Someone choosing a removed or failed file again wants another attempt. A sync does not, and has
        // already reported the failure once.
        if item.failure != nil { return !(syncing && (item.removed || item.matches(file))) }
        guard item.matches(file) else { return true }
        report.unchanged += 1
        return false
      }
    }

    // Text comes first, so notes are searchable while slower image recognition runs or is still being prepared.
    files = files.filter { Reader.kind(of: $0) != "Images" } + files.filter { Reader.kind(of: $0) == "Images" }

    var done = Set<URL>()
    let total = files.count
    await withTaskGroup(of: (URL, Known?, Result<Reading, Error>).self) { group in
      var waiting = files.makeIterator()
      var started = 0
      func start() async {
        guard !Task.isCancelled, let file = waiting.next() else { return }
        started += 1
        await progress(started, total, file)
        group.addTask {
          // Taken before reading, so a file saved meanwhile counts as changed.
          (file, Known.now(file), Result {
            try Task.checkCancellation()
            return try autoreleasepool { try Reader.read(file) }
          })
        }
      }
      for _ in 0..<Self.readers { await start() }
      while let (file, seen, result) = await group.next() {
        do {
          let reading = try result.get()
          try Task.checkCancellation()
          var kept = true
          if background {
            kept = try await update(
              reading.entry, bytes: reading.bytes, note: reading.note, wasIndexed: known[file.path]?.indexed ?? false)
          } else {
            try await put(reading.entry, bytes: reading.bytes, note: reading.note)
          }
          if kept {
            report.indexed.append(file)
            report.partial[file] = reading.note
          }
          done.insert(file)
        } catch is CancellationError {
          // Counted as remaining below.
        } catch {
          var reason = Self.explain(error)
          done.insert(file)
          // Only a verdict about the file's contents is remembered. A locked disk or missing permission may pass.
          if case .failure(let cause as RecallError) = result {
            if cause.kind == .privacy, known[file.path]?.indexed == true {
              do {
                try await remove(file.path, exclude: false)
                reason += " Its indexed text was removed."
              } catch { reason += " Its indexed text could not be removed. Remove it in Recall." }
            }
            if cause.kind != .temporary, let seen { try? await recordFailure(file, reason, seen: seen) }
          }
          report.failed[file] = reason
        }
        await start()
      }
    }
    report.stopped = Task.isCancelled
    report.remaining = files.filter { !done.contains($0) }
    report.indexed.sort { $0.path < $1.path }
    return report
  }

  /// True only when nothing is at the path. A folder without read permission does not count as deleted.
  static func isGone(_ path: String) -> Bool {
    var info = stat()
    return lstat(path, &info) != 0 && (errno == ENOENT || errno == ENOTDIR)
  }

  private static func explain(_ error: Error) -> String {
    switch error {
    case CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile:
      return "File unavailable. Restore it at this path and retry."
    case CocoaError.fileReadNoPermission:
      return "Access denied. Check read permissions and retry."
    default:
      return error.localizedDescription
    }
  }
}
