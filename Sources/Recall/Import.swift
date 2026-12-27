import Foundation

enum ImportSource {
  case selection([URL])
  case refresh
  case retry(ImportReport)
}

struct ImportReport {
  var indexed = [URL]()
  var skipped = [URL: String]()
  var failed = [URL: String]()
  var stopped = false

  var summary: String {
    var parts = ["\(indexed.count) indexed"]
    if stopped { parts.insert("Stopped", at: 0) }
    if !skipped.isEmpty { parts.append("\(skipped.count) skipped") }
    if !failed.isEmpty { parts.append("\(failed.count) failed") }
    return parts.joined(separator: " · ")
  }
}

extension Search {
  func importFiles(_ source: ImportSource, progress: @MainActor (Int, Int) -> Void) async throws
    -> ImportReport
  {
    var report = ImportReport()
    let files: [URL]
    switch source {
    case .selection(let urls):
      (files, report.skipped) = try Reader.files(urls)
    case .refresh:
      files = try find("").hits.compactMap { $0.id.hasPrefix("/") ? URL(fileURLWithPath: $0.id) : nil }
    case .retry(let previous):
      report = previous
      files = previous.failed.keys.sorted { $0.path < $1.path }
    }
    for (offset, file) in files.enumerated() {
      await progress(offset + 1, files.count)
      if Task.isCancelled {
        report.stopped = true
        break
      }
      do {
        let entry = try autoreleasepool { try Reader.read(file) }
        try put(entry)
        report.indexed.append(file)
        report.failed[file] = nil
      } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
        report.failed[file] = "File unavailable. Restore it at this path and retry."
      } catch CocoaError.fileReadNoPermission {
        report.failed[file] = "Access denied. Check read permissions and retry."
      } catch {
        report.failed[file] = error.localizedDescription
      }
    }
    return report
  }
}
