import AppKit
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
  var url: URL? { Self.url(for: id) }
  static func url(for id: String) -> URL? {
    if id.hasPrefix("example:") { return nil }
    if id.hasPrefix("link:") { return URL(string: String(id.dropFirst(5))) }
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
  enum Kind {
    case lasting
    /// Trying again later may work without any change to the file.
    case temporary
    /// Recall refuses the file, so nothing from it may stay in the index.
    case privacy
  }
  let message: String
  let kind: Kind
  var errorDescription: String? { message }
  init(_ message: String, _ kind: Kind = .lasting) {
    self.message = message
    self.kind = kind
  }
}

/// What one read produced. `note` says which part of the file was left out, if any.
struct Reading {
  let entry: Entry
  let bytes: Int
  let note: String?
}

enum Reader {
  static let imageTypes = Set(["png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "webp", "gif", "bmp", "avif"])
  private static let richTypes: [String: NSAttributedString.DocumentType] = [
    "rtf": .rtf, "docx": .officeOpenXML, "doc": .docFormat, "odt": .openDocument,
  ]
  static let noteTypes = Set(["txt", "text", "md", "markdown", "csv", "tsv", "log", "org", "rst", "tex"])
    .union(richTypes.keys)
  static let codeTypes = Set([
    "sql", "sh", "zsh", "bash", "js", "mjs", "cjs", "jsx", "ts", "tsx", "py", "rs", "go", "swift", "java", "kt",
    "json", "yaml", "yml", "html", "css", "scss", "cpp", "cc", "c", "h", "hpp", "m", "mm", "cs", "rb", "php",
    "lua", "scala", "dart", "vue", "svelte", "graphql", "proto", "tf", "xml", "toml",
  ])
  private static let plainNames = [
    "readme": "Notes", "license": "Notes", "changelog": "Notes", "makefile": "Code", "dockerfile": "Code",
  ]
  private static let generated = Set([
    "node_modules", "build", "deriveddata", "target", "dist", "vendor", "venv", "__pycache__", "pods",
  ])
  private static let privateFolders = Set(["secrets", "credentials"])
  static let fileLimit = 2_000
  static let sizeLimit = 20 * 1024 * 1024
  private static let textLimit = 120_000
  private static let byteLimit = 240_000
  private static let pageLimit = 120
  private static let scannedPageLimit = 25

  static func kind(of url: URL) -> String? {
    let ext = url.pathExtension.lowercased()
    if ext.isEmpty { return plainNames[url.lastPathComponent.lowercased()] }
    if ext == "pdf" { return "PDFs" }
    if imageTypes.contains(ext) { return "Images" }
    if noteTypes.contains(ext) { return "Notes" }
    return codeTypes.contains(ext) ? "Code" : nil
  }

  // MARK: Privacy

  /// Judges a filename by its words, so `secretary.md` passes and `aws-accessKeys.csv` does not.
  static func looksSensitive(_ url: URL) -> Bool {
    let split = url.deletingPathExtension().lastPathComponent
      .replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
    let words = split.lowercased().split { !$0.isLetter }.map(String.init)
    let stem = words.joined(separator: " ")
    if ["secret", "credential", "password", "token"].contains(where: { stem == $0 || stem == $0 + "s" }) { return true }
    let ext = url.pathExtension.lowercased()
    if codeTypes.contains(ext), !["json", "yaml", "yml", "toml", "xml"].contains(ext) {
      // Source files such as PasswordResetView.swift are named after a feature. Scripts named after
      // several secrets, such as db_passwords.py, tend to hold them.
      let scripts = ["sh", "zsh", "bash", "py", "rb", "js", "mjs", "cjs", "php", "lua", "tf"]
      return scripts.contains(ext) && ["secrets", "credentials", "passwords"].contains(words.last ?? "")
    }
    let phrase = " " + stem + " "
    let phrases = [
      "private key", "id rsa", "id ed", "access key", "access keys", "api key", "api keys", "rootkey", "root key",
      "recovery codes", "backup codes", "service account", "kubeconfig", "access token", "auth token", "secret",
      "secrets", "keychain",
    ]
    // These are also written as part of a longer word, such as mypasswords or apikeys.
    let joined = ["password", "credential", "apikey", "privatekey", "accesskey"]
    return phrases.contains { phrase.contains(" " + $0 + " ") }
      || words.contains { word in
        joined.contains { word.hasPrefix($0) || word.hasSuffix($0) || word.hasSuffix($0 + "s") }
      }
  }
  private static let secretContent = try! NSRegularExpression(
    // Keys inside JSON have a written \n in place of the line break.
    pattern: "-----BEGIN [A-Z ]*PRIVATE KEY(?: BLOCK)?-----(?:\\s|\\\\[nr])*(?:[A-Za-z0-9+/=]{16}|Proc-Type:|Version:|Comment:)"
      + "|\\bAKIA(?![A-Z0-9]*EXAMPLE)[0-9A-Z]{16}\\b")

  private static func exclusion(_ url: URL) -> String? {
    if url.lastPathComponent.hasPrefix(".") { return "Hidden files are excluded." }
    if looksSensitive(url) { return "This filename may contain sensitive data. Recall excludes it for privacy." }
    if kind(of: url) == nil { return "Unsupported format. Export as text, PDF or an image." }
    return nil
  }

  // MARK: Finding files

  static func files(_ urls: [URL]) throws -> (files: [URL], skipped: [URL: String]) {
    var files = Set<URL>()
    var skipped = [URL: String]()
    let keys: [URLResourceKey] = [
      .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .ubiquitousItemDownloadingStatusKey,
    ]
    func include(_ url: URL, _ values: URLResourceValues) throws {
      let file = url.resolvingSymlinksInPath()
      if let reason = exclusion(file) {
        skipped[file] = reason
      } else if values.ubiquitousItemDownloadingStatus == .notDownloaded {
        // Reading it would make macOS fetch the file.
        skipped[file] = "Stored in iCloud only. Download it in Finder, then add it again."
      } else {
        files.insert(file)
        if files.count > fileLimit {
          throw RecallError("More than \(fileLimit.formatted()) supported files, so none were read. Use a smaller folder.")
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
        if let reason = refusal(root) {
          skipped[root] = reason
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
          let name = url.lastPathComponent.lowercased()
          if values.isSymbolicLink == true {
            skipped[url] = "Symlink excluded. Choose the original file directly."
            walk.skipDescendants()
          } else if values.isDirectory == true && privateFolders.contains(name) {
            skipped[url] = "This folder name suggests sensitive data. Recall excludes it for privacy."
            walk.skipDescendants()
          } else if values.isDirectory == true && generated.contains(name) {
            skipped[url] = "Build and dependency folders are excluded. Add this folder directly to include it."
            walk.skipDescendants()
          } else if values.isRegularFile == true {
            try include(url, values)
          }
        }
      } else if r.isRegularFile == true {
        try include(root, r)
      } else {
        skipped[root] = "Choose a regular file or a folder."
      }
    }
    return (files.sorted { $0.path < $1.path }, skipped)
  }

  /// Why a folder cannot be added, or nil when it can.
  static func refusal(_ root: URL) -> String? {
    let path = root.standardizedFileURL.path
    let home = NSHomeDirectory()
    if (try? root.resourceValues(forKeys: [.isPackageKey]).isPackage) == true { return "App and document packages are excluded. Choose a folder of documents." }
    if privateFolders.contains(root.lastPathComponent.lowercased()) {
      return "This folder name suggests sensitive data. Recall excludes it for privacy."
    }
    let library = home + "/Library"
    let drive = library + "/Mobile Documents"
    let system = ["/System", "/Library", library].contains { path == $0 || path.hasPrefix($0 + "/") }
    if path == "/" || path == home || path == "/Users" || (system && !path.hasPrefix(drive + "/")) {
      return "This folder holds system or app data. Choose a smaller folder of documents."
    }
    return nil
  }

  // MARK: Reading one file

  /// False when the path now leads somewhere else, for example through a new symlink.
  static func isOriginal(_ url: URL) -> Bool {
    url.resolvingSymlinksInPath().path == url.path
      && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
  }

  static func read(_ url: URL) throws -> Reading {
    if let reason = exclusion(url) { throw RecallError(reason, looksSensitive(url) ? .privacy : .lasting) }
    // A file may have been replaced since enumeration or a previous attempt.
    var url = url
    url.removeAllCachedResourceValues()
    let r = try url.resourceValues(forKeys: [
      .fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey,
    ])
    guard r.isRegularFile == true, r.isSymbolicLink != true else {
      throw RecallError("Restore the original file. Recall skips symlinks and directories.")
    }
    guard url.resolvingSymlinksInPath().path == url.path else {
      throw RecallError("This folder has moved. Add the file again from its new location.")
    }
    guard let size = r.fileSize else { throw RecallError("Check file access and retry.", .temporary) }
    guard size <= sizeLimit else {
      throw RecallError("File exceeds 20 MiB. Reduce its size or split it into smaller files.")
    }
    let ext = url.pathExtension.lowercased()
    let kind = kind(of: url) ?? "Notes"
    var notes = [String]()
    var text: String
    if kind == "PDFs" {
      (text, notes) = try pdf(url)
    } else if kind == "Images" {
      text = try image(url)
    } else if let type = richTypes[ext] {
      guard let document = try? NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil)
      else { throw RecallError("Unreadable document. Re-export it as PDF or text and retry.") }
      text = document.string
    } else {
      let data = try Data(contentsOf: url, options: .mappedIfSafe)
      if ext == "html" {
        // Saved pages can start with more script than the limit allows, so that goes before the cut.
        text = try visibleMarkup(decode(data[...]))
      } else {
        text = try decode(data.prefix(byteLimit), truncated: data.count > byteLimit)
        if data.count > byteLimit { notes.append("Only the beginning of this file is indexed.") }
      }
    }
    // SQLite reads text as C strings, so a NUL would silently cut off everything after it.
    text = text.replacingOccurrences(of: "\u{0}", with: " ")
    if secretContent.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
      throw RecallError("This file contains a private key or access key. Recall excludes it for privacy.", .privacy)
    }
    if text.count > textLimit, notes.isEmpty { notes.append("Only the beginning of this file is indexed.") }
    let body = String(text.prefix(textLimit)).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !body.isEmpty else {
      if kind == "Images" { throw RecallError("No text detected. Try a clearer screenshot.") }
      if kind == "PDFs" { throw RecallError("No readable text in this PDF.") }
      throw RecallError("No text found. Add some text and retry.")
    }
    return Reading(
      entry: Entry(
        id: url.path, title: url.lastPathComponent, kind: kind, text: body, date: r.contentModificationDate ?? Date()),
      bytes: size, note: notes.isEmpty ? nil : notes.joined(separator: " "))
  }

  /// Drops scripts, styles and comments. An unclosed one runs to the end, as it does in a browser.
  static func visibleMarkup(_ html: String) throws -> String {
    let source = html as NSString
    let opening = try NSRegularExpression(pattern: "<(script|style)\\b|<!--", options: .caseInsensitive)
    var out = "", start = 0
    while let match = opening.firstMatch(in: html, range: NSRange(location: start, length: source.length - start)) {
      try Task.checkCancellation()
      out += source.substring(with: NSRange(location: start, length: match.range.location - start))
      let name = match.range(at: 1)
      func find(_ text: String, from: Int) -> Int? {
        let range = source.range(of: text, options: .caseInsensitive, range: NSRange(location: from, length: source.length - from))
        return range.location == NSNotFound ? nil : NSMaxRange(range)
      }
      let from = NSMaxRange(match.range)
      let end = name.location == NSNotFound
        ? find("-->", from: from)
        : find("</" + source.substring(with: name), from: from).flatMap { find(">", from: $0) }
      guard let end else { return out }
      start = end
    }
    return out + source.substring(from: start)
  }

  static func decode(_ bytes: Data, truncated: Bool = false) throws -> String {
    if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
      if let text = String(data: bytes.prefix(bytes.count & ~1), encoding: .utf16) { return text }
    }
    guard !bytes.prefix(8192).contains(0) else {
      throw RecallError("Binary content. Save the file as UTF-8 text.")
    }
    var whole = bytes
    if truncated {
      // Do not leave half of a multi-byte character at the cut.
      if let lead = bytes.suffix(4).lastIndex(where: { $0 & 0xC0 != 0x80 }), bytes[lead] >= 0xC0 {
        let length = bytes[lead] >= 0xF0 ? 4 : bytes[lead] >= 0xE0 ? 3 : 2
        if lead + length > bytes.endIndex { whole = bytes[..<lead] }
      }
    }
    if let text = String(data: whole, encoding: .utf8) { return text }
    // One bad byte in a UTF-8 log should not make the whole file look like a legacy encoding.
    let lossy = String(decoding: whole, as: UTF8.self)
    let broken = lossy.unicodeScalars.reduce(0) { $1 == "\u{FFFD}" ? $0 + 1 : $0 }
    let accented = lossy.unicodeScalars.reduce(0) { $1.value > 127 && $1 != "\u{FFFD}" ? $0 + 1 : $0 }
    if accented >= broken { return lossy }
    var converted: NSString?
    var guessed: ObjCBool = false
    let encoding = NSString.stringEncoding(
      for: Data(whole), encodingOptions: [.allowLossyKey: false], convertedString: &converted, usedLossyConversion: &guessed)
    if encoding != 0, let converted { return converted as String }
    return String(data: whole, encoding: .windowsCP1252) ?? lossy
  }

  // MARK: PDF and OCR

  private static func pdf(_ url: URL) throws -> (text: String, notes: [String]) {
    guard let pdf = PDFDocument(url: url), !pdf.isLocked else {
      throw RecallError("Locked or unreadable PDF. Unlock or re-export it and retry.")
    }
    var text = "", notes = [String]()
    var read = 0, scanned = 0, unread = 0
    for i in 0..<min(pageLimit, pdf.pageCount) {
      try Task.checkCancellation()
      if text.utf8.count >= byteLimit { break }
      read += 1
      autoreleasepool {
        guard let page = pdf.page(at: i) else { return }
        var content = page.string ?? ""
        // Scans often carry only a stamped line or nothing in their text layer.
        if content.trimmingCharacters(in: .whitespacesAndNewlines).count < 50 {
          if scanned == scannedPageLimit {
            unread += 1
          } else if let image = page.thumbnail(of: CGSize(width: 1700, height: 2200), for: .mediaBox)
            .cgImage(forProposedRect: nil, context: nil, hints: nil)
          {
            scanned += 1
            let seen = (try? recognize(image)) ?? ""
            if seen.count > content.count { content = seen }
          }
        }
        text += content + "\n"
      }
    }
    if read < pdf.pageCount || text.count > textLimit {
      notes.append("Only the beginning is indexed (\(read) of \(pdf.pageCount) pages read).")
    }
    if unread > 0 { notes.append("\(unread) scanned pages were not read.") }
    return (text, notes)
  }

  private static func image(_ url: URL) throws -> String {
    // Bounds memory: about 40 megapixels decoded at most.
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let size = pixelSize(source), let image = thumbnail(source, longest: longestSide(size, pixels: 40_000_000))
    else { throw RecallError("Unreadable image. Re-export it as PNG or JPEG.") }
    return try recognize(image)
  }

  private static func pixelSize(_ source: CGImageSource) -> CGSize? {
    guard let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let w = p[kCGImagePropertyPixelWidth] as? Double, let h = p[kCGImagePropertyPixelHeight] as? Double, w > 0, h > 0
    else { return nil }
    return CGSize(width: w, height: h)
  }
  private static func longestSide(_ size: CGSize, pixels: Double) -> Int {
    Int(max(size.width, size.height) * min(1, sqrt(pixels / (size.width * size.height))))
  }
  static func thumbnail(_ source: CGImageSource, longest: Int) -> CGImage? {
    CGImageSourceCreateThumbnailAtIndex(source, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: longest,
    ] as CFDictionary)
  }

  /// Vision shrinks its input, so small text vanishes from large captures. Those are read in overlapping tiles.
  static func recognize(_ image: CGImage) throws -> String {
    guard max(image.width, image.height) > 3_100 else { return try lines(image).map(\.text).joined(separator: "\n") }
    var found = [String]()
    // Rows overlap by more than a line of text, and columns by more than a long word.
    for row in tiles(image.height, size: 1_400, overlap: 160) {
      for column in tiles(image.width, size: 2_000, overlap: 500) {
        try Task.checkCancellation()
        let frame = CGRect(x: column.start, y: row.start, width: column.length, height: row.length)
        guard let part = image.cropping(to: frame) else { continue }
        for line in try autoreleasepool(invoking: { try lines(part) }) {
          // Each word belongs to the tile that owns its middle. So overlaps add no duplicates, and a word
          // cut off at the edge of one tile is taken whole from the next.
          guard row.owned.contains(frame.minY + (1 - line.box.midY) * frame.height) else { continue }
          let words = column.length == image.width
            ? line.text : line.words { column.owned.contains(frame.minX + $0.midX * frame.width) }
          if !words.isEmpty { found.append(words) }
        }
      }
    }
    return found.joined(separator: "\n")
  }
  /// Splits a side into equal overlapping tiles of at most `size`.
  private static func tiles(_ side: Int, size: Int, overlap: Int) -> [(start: Int, length: Int, owned: Range<Double>)] {
    let count = max(1, Int((Double(side - overlap) / Double(size - overlap)).rounded(.up)))
    let length = (side + (count - 1) * overlap + count - 1) / count
    return (0..<count).map { i in
      let start = min(i * (length - overlap), side - length)
      let from = i == 0 ? 0 : Double(start + overlap / 2)
      let to = i == count - 1 ? Double(side) + 1 : Double(start + length - overlap / 2)
      return (start, length, from..<to)
    }
  }

  private static func lines(_ image: CGImage) throws -> [Line] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    request.automaticallyDetectsLanguage = true
    do {
      try VNImageRequestHandler(cgImage: image).perform([request])
    } catch {
      request.recognitionLevel = .fast
      request.usesLanguageCorrection = false
      do {
        try VNImageRequestHandler(cgImage: image).perform([request])
      } catch {
        throw RecallError("OCR failed. Retry on this Mac. \(error.localizedDescription)", .temporary)
      }
    }
    return (request.results ?? []).compactMap { seen in
      seen.topCandidates(1).first.map { Line(recognized: $0, box: seen.boundingBox) }
    }
  }
  /// A recognized line. Boxes are fractions of the image, measured from its lower left corner.
  private struct Line {
    let recognized: VNRecognizedText
    let box: CGRect
    var text: String { recognized.string }

    func words(where belongs: (CGRect) -> Bool) -> String {
      text.split(separator: " ").filter { word in
        let place = try? recognized.boundingBox(for: word.startIndex..<word.endIndex)?.boundingBox
        return belongs(place ?? box)
      }.joined(separator: " ")
    }
  }

  /// macOS compiles the text recognizer the first time an app uses it, which can take a minute.
  /// Running it once on a drawn word moves that wait away from the first import.
  static func prepareRecognition() {
    let size = CGSize(width: 420, height: 90)
    let image = NSImage(size: size, flipped: false) { rect in
      NSColor.white.setFill()
      rect.fill()
      ("Recall reads text" as NSString).draw(
        at: CGPoint(x: 20, y: 25), withAttributes: [.font: NSFont.systemFont(ofSize: 34), .foregroundColor: NSColor.black])
      return true
    }
    if let image = image.cgImage(forProposedRect: nil, context: nil, hints: nil) { _ = try? recognize(image) }
  }
}
