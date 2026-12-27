import Foundation
import ImageIO
import PDFKit
import Vision

struct Entry: Identifiable, Equatable {
  let id: String
  let title: String
  let kind: String
  let text: String
  let date: Date
  var isSample: Bool { id.hasPrefix("example:") }
  var isLink: Bool { id.hasPrefix("link:") }
  var url: URL? {
    if isSample { return nil }
    if isLink { return URL(string: String(id.dropFirst(5))) }
    return URL(fileURLWithPath: id)
  }
  var location: String {
    if isSample { return "Example" }
    if isLink { return url?.host ?? "Bookmark" }
    return url?.deletingLastPathComponent().lastPathComponent ?? ""
  }
  static func bookmark(_ address: String, title: String, notes: String) throws -> Entry {
    let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: address), let host = url.host, !host.isEmpty,
      ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.user == nil,
      url.password == nil
    else {
      throw RecallError("Enter an http or https URL without embedded credentials.")
    }
    let label = title.trimmingCharacters(in: .whitespacesAndNewlines)
    return Entry(
      id: "link:" + url.absoluteString, title: label.isEmpty ? host : label, kind: "Links",
      text: [notes, url.absoluteString].filter { !$0.isEmpty }.joined(separator: "\n\n"),
      date: Date())
  }
  static var samples: [Entry] {
    [
      (
        "Backfill without duplicates.md", "Notes",
        "To safely retry an import, reuse the original event ID. Deduplicate by project and event ID before adding to the billing ledger.\n\nReplaying a batch should leave the invoice unchanged."
      ),
      (
        "Weekend in Goa", "Notes",
        "Beach photographs at sunset. Pack the camera and a small notebook for passport stamps. Save one morning for a slow walk along the coast."
      ),
      (
        "Recent orders.sql", "Code",
        "SELECT customer_id, COUNT(*) AS order_count\nFROM orders\nWHERE created_at >= CURRENT_DATE - INTERVAL '7 days'\nGROUP BY customer_id\nORDER BY order_count DESC;"
      ),
      (
        "Local services.txt", "Notes",
        "Start the local development environment with Docker Compose. Use docker compose ps to check which containers are running and docker compose logs to see why a service stopped."
      ),
      (
        "Workshop notes.pdf", "PDFs",
        "Binary search on a sorted list. Keep the left boundary inclusive and the right boundary exclusive. Test empty lists and repeated values first."
      ),
      (
        "Camera settings.png", "Images",
        "Night photography • Stabilize the phone, reduce exposure slightly and look for soft light. Save the original photograph before editing."
      ),
    ].enumerated().map { i, item in
      Entry(
        id: "example:\(i)", title: item.0, kind: item.1, text: item.2,
        date: Date().addingTimeInterval(Double(-i * 8400)))
    }
  }
}

struct RecallError: LocalizedError {
  let message: String
  var errorDescription: String? { message }
  init(_ message: String) { self.message = message }
}

enum Reader {
  static let imageTypes = Set(["png", "jpg", "jpeg", "heic", "tiff", "webp"])
  static let noteTypes = Set(["txt", "md", "markdown", "csv", "log", "org", "rst"])
  static let codeTypes = Set([
    "sql", "sh", "js", "jsx", "ts", "tsx", "py", "rs", "go", "swift", "java", "kt", "json", "yaml",
    "yml", "html", "css", "cpp", "cc", "c", "h", "hpp", "rb", "xml", "toml",
  ])
  static let ignored = Set([
    "library", "node_modules", "build", "deriveddata", "target", "dist", "vendor", "venv",
    "__pycache__", "secrets", "credentials", "pods",
  ])
  private static func exclusion(_ url: URL) -> String? {
    let ext = url.pathExtension.lowercased()
    let name = url.lastPathComponent.lowercased()
    if name.hasPrefix(".") { return "Hidden files are excluded." }
    if ["credential", "password", "secret", "private_key", "id_rsa", "token.json", "keychain"]
      .contains(where: name.contains)
    {
      return "This filename may contain sensitive data. Recall excludes it for privacy."
    }
    guard ext == "pdf" || imageTypes.contains(ext) || noteTypes.contains(ext)
      || codeTypes.contains(ext)
    else { return "Unsupported format. Export as UTF-8 text, PDF or a screenshot." }
    return nil
  }
  static func files(_ urls: [URL]) throws -> (files: [URL], skipped: [URL: String]) {
    var files = Set<URL>()
    var skipped = [URL: String]()
    let keys: [URLResourceKey] = [
      .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey,
    ]
    func include(_ url: URL) throws {
      let file = url.resolvingSymlinksInPath()
      if let reason = exclusion(file) {
        skipped[file] = reason
      } else {
        files.insert(file)
        if files.count > 500 {
          throw RecallError("More than 500 matching files. Choose a smaller selection.")
        }
      }
    }
    func inspect(_ url: URL) -> URLResourceValues? {
      do {
        return try url.resourceValues(forKeys: Set(keys))
      } catch {
        skipped[url] = "Check that this item exists and is readable, then add it again."
        return nil
      }
    }
    for root in urls {
      try Task.checkCancellation()
      guard let r = inspect(root) else { continue }
      if r.isSymbolicLink == true || root.lastPathComponent.hasPrefix(".") {
        skipped[root] = "Choose a visible file or folder directly. Hidden items and symlinks are excluded."
        continue
      }
      if r.isDirectory == true {
        let path = root.standardizedFileURL.path
        guard path != "/", path != NSHomeDirectory(),
          !ignored.contains(root.lastPathComponent.lowercased()),
          r.isPackage != true
        else {
          skipped[root] = "Excluded folder. Choose a smaller folder of notes or documents."
          continue
        }
        guard
          let walk = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { url, _ in
              skipped[url] = "Check access to this item, then add it again."
              return true
            })
        else {
          skipped[root] = "Cannot open this folder. Check access and add it again."
          continue
        }
        for case let url as URL in walk {
          try Task.checkCancellation()
          guard let values = inspect(url) else {
            walk.skipDescendants()
            continue
          }
          if values.isSymbolicLink == true {
            skipped[url] = "Symlink excluded. Choose the original file directly."
            walk.skipDescendants()
          } else if values.isDirectory == true && ignored.contains(url.lastPathComponent.lowercased()) {
            walk.skipDescendants()
          } else if values.isRegularFile == true {
            try include(url)
          }
        }
      } else if r.isRegularFile == true {
        try include(root)
      } else {
        skipped[root] = "Choose a regular file or a folder."
      }
    }
    guard !files.isEmpty || !skipped.isEmpty else {
      throw RecallError("No supported files found. Try text, code, PDFs or screenshots.")
    }
    return (files.sorted { $0.path < $1.path }, skipped)
  }
  static func read(_ url: URL) throws -> Entry {
    if let reason = exclusion(url) { throw RecallError(reason) }
    // A file may have been replaced since enumeration or a previous attempt.
    var url = url
    url.removeAllCachedResourceValues()
    let r = try url.resourceValues(forKeys: [
      .fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey,
    ])
    guard r.isRegularFile == true, r.isSymbolicLink != true else {
      throw RecallError("Restore the original file. Recall skips symlinks and directories.")
    }
    guard let size = r.fileSize else { throw RecallError("Check file access and retry.") }
    guard size <= 20 * 1024 * 1024 else {
      throw RecallError("File exceeds 20 MiB. Reduce its size or split it into smaller files.")
    }
    let ext = url.pathExtension.lowercased()
    let text: String
    let kind: String
    if ext == "pdf" {
      guard let pdf = PDFDocument(url: url), !pdf.isLocked else {
        throw RecallError("Locked or unreadable PDF. Unlock or re-export it and retry.")
      }
      kind = "PDFs"
      var pages = ""
      for i in 0..<min(120, pdf.pageCount) {
        if pages.utf8.count >= 240_000 { break }
        if let content = pdf.page(at: i)?.string { pages += content + "\n" }
      }
      text = pages
    } else if imageTypes.contains(ext) {
      kind = "Images"
      let options =
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: 2800,
        ] as CFDictionary
      guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
        let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options)
      else { throw RecallError("Unreadable image. Re-export it as PNG or JPEG.") }
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      request.usesLanguageCorrection = true
      do {
        try VNImageRequestHandler(cgImage: image).perform([request])
      } catch {
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        do {
          try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
          throw RecallError("OCR failed. Retry on this Mac. \(error.localizedDescription)")
        }
      }
      text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(
        separator: "\n")
    } else {
      kind = noteTypes.contains(ext) ? "Notes" : "Code"
      let data = try Data(contentsOf: url, options: .mappedIfSafe)
      guard !data.prefix(8192).contains(0) else {
        throw RecallError("Binary content. Save the file as UTF-8 text.")
      }
      text = String(decoding: data.prefix(240_000), as: UTF8.self)
    }
    let body = String(text.prefix(120_000)).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !body.isEmpty else {
      if kind == "Images" { throw RecallError("No text detected. Try a clearer screenshot.") }
      if kind == "PDFs" { throw RecallError("No selectable text. Run OCR on the PDF first.") }
      throw RecallError("No text found. Add some text and retry.")
    }
    return Entry(
      id: url.resolvingSymlinksInPath().path, title: url.lastPathComponent, kind: kind, text: body,
      date: r.contentModificationDate ?? Date())
  }
}
