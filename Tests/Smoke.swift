import AppKit
import PDFKit

func check(_ ok: Bool, _ name: String) throws {
  if !ok { throw RecallError("FAILED: " + name) }
  print("PASS", name)
}
@main
enum Smoke {
  static func main() async throws {
    setbuf(stdout, nil)
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("recall-smoke-" + UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let source = dir.appendingPathComponent("query.sql")
    try "SELECT count(*) FROM tickets".write(to: source, atomically: true, encoding: .utf8)
    for name in ["secret.json", ".env.txt", "credentials.yaml", "backup.xyz"] {
      try "do not index".write(
        to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    try fm.createSymbolicLink(at: dir.appendingPathComponent("link.md"), withDestinationURL: source)
    let scan = try Reader.files([dir, source])
    try check(
      scan.files == [source.resolvingSymlinksInPath()] && scan.skipped.count == 4,
      "filter hidden, sensitive, unsupported files and symlinks")
    let large = dir.appendingPathComponent("large.txt")
    let broken = dir.appendingPathComponent("broken.png")
    let unsupported = dir.appendingPathComponent("backup.xyz")
    try Data().write(to: large)
    let handle = try FileHandle(forWritingTo: large)
    try handle.truncate(atOffset: 20 * 1024 * 1024 + 1)
    try handle.close()
    try Data("not an image".utf8).write(to: broken)
    let batch = try Search(path: ":memory:", semantic: false)
    let report = try await batch.importFiles(.selection([source, large, unsupported, broken])) { _, _ in }
    try check(
      report.indexed == scan.files && report.skipped[unsupported.resolvingSymlinksInPath()]?.contains("Unsupported") == true
        && report.failed[large.resolvingSymlinksInPath()]?.contains("20 MiB") == true
        && report.failed[broken.resolvingSymlinksInPath()]?.contains("Unreadable image") == true,
      "mixed import reports each file and reason")
    try "repaired note".write(to: large, atomically: true, encoding: .utf8)
    let retry = try await batch.importFiles(.retry(report)) { _, _ in }
    try check(
      retry.indexed.count == 2 && retry.failed.count == 1 && retry.skipped == report.skipped
        && retry.failed[broken.resolvingSymlinksInPath()] != nil,
      "retry recovers repaired files and keeps unresolved issues")
    try fm.removeItem(at: broken)
    try fm.createSymbolicLink(at: broken, withDestinationURL: source)
    let replaced = try await batch.importFiles(.retry(retry)) { _, _ in }
    try check(
      replaced.failed.values.first?.contains("symlinks") == true,
      "retry rejects a file replaced by a symlink")
    let path = dir.appendingPathComponent("db.sqlite").path
    let index = try Search(path: path)
    let first = try Reader.read(source)
    try await index.put(first)
    try await index.put(first)
    try check(try await index.find("", filter: "Code").hits.count == 1, "idempotent import")
    try check(
      try await index.find("select tic", smart: false).hits.count == 1,
      "FTS prefix and multiple terms")
    try check(try await index.find("(*", smart: false).hits.count == 1, "literal code punctuation")
    try await index.toggle(first.id)
    try fm.removeItem(at: source)
    let missing = try await index.importFiles(.refresh) { _, _ in }
    let retained = try await index.find("tickets", filter: "Pinned", smart: false)
    try check(
      missing.failed.count == 1 && retained.hits.first?.id == first.id,
      "failed refresh keeps pinned text and reports the missing file")
    try "SELECT COUNT(*) FROM invoices".write(to: source, atomically: true, encoding: .utf8)
    let refreshed = try await index.importFiles(.refresh) { _, _ in }
    try check(refreshed.indexed.count == 1 && refreshed.failed.isEmpty, "refresh restored file")
    try check(try await index.find("tickets", smart: false).hits.isEmpty, "old terms removed")
    let disk = try Search(path: path, semantic: false)
    try check(
      try await disk.find("invo", filter: "Pinned").hits.count == 1, "persistent pins and index")
    try await index.remove(first.id)
    try check(fm.fileExists(atPath: source.path), "remove from Recall keeps original file")
    try check(try await disk.find("").total == 0, "remove contents")
    try check(
      (try? Entry.bookmark("file:///tmp/test", title: "", notes: "")) == nil,
      "reject unsafe bookmarks")
    try await index.put(
      Entry.bookmark("https://example.com", title: "Swift", notes: "book chapter"))
    try check(
      try await index.find("chap", filter: "Links", smart: false).hits.count == 1, "bookmark notes")
    for item in Entry.samples { try await index.put(item) }
    try check(
      try await index.find("Docker", filter: "Notes").hits.first?.title == "Local services.txt",
      "rank exact match first")
    let similar = try await index.find("seaside vacation and pictures")
    print("On-device English model:", similar.smart, "related hits:", similar.hits.map { $0.title })
    if similar.smart {
      let semantic = try await index.find(
        "Beach photographs at sunset. Pack the camera and a small notebook for passport stamps. Save one morning for a slow walk along the shoreline."
      )
      try check(
        semantic.hits.contains { $0.concept && $0.title == "Weekend in Goa" },
        "vector retrieval without exact match")
    }
    try await index.clear()
    try check(try await index.find("Docker").total == 0, "clear all indexed data")
    let page = dir.appendingPathComponent("demo.pdf")
    var box = CGRect(x: 0, y: 0, width: 950, height: 160)
    let label = NSAttributedString(
      string: "Mountain View 394",
      attributes: [.font: NSFont.systemFont(ofSize: 63), .foregroundColor: NSColor.black])
    let line = CTLineCreateWithAttributedString(label)
    func draw(_ ctx: CGContext) {
      ctx.setFillColor(CGColor(gray: 1, alpha: 1))
      ctx.fill(box)
      ctx.textPosition = CGPoint(x: 30, y: 60)
      CTLineDraw(line, ctx)
    }
    let pdf = CGContext(page as CFURL, mediaBox: &box, nil)!
    pdf.beginPDFPage(nil)
    draw(pdf)
    pdf.endPDFPage()
    pdf.closePDF()
    let pdfDoc = try Reader.read(page)
    try check(pdfDoc.text.contains("Mountain"), "PDFKit extraction")
    let img = CGContext(
      data: nil, width: 950, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(img)
    let png = dir.appendingPathComponent("shot.png")
    try NSBitmapImageRep(cgImage: img.makeImage()!).representation(using: .png, properties: [:])!
      .write(to: png)
    if let dest = ProcessInfo.processInfo.environment["RECALL_FIXTURES"] {
      for src in [png, page] {
        try Data(contentsOf: src).write(
          to: URL(fileURLWithPath: dest).appendingPathComponent(src.lastPathComponent))
      }
    }
    let ocrDoc: Entry
    do { ocrDoc = try Reader.read(png) } catch {
      if ProcessInfo.processInfo.environment["RECALL_SKIP_VISION"] == "1" {
        print("SKIP Vision OCR and combined search —", error.localizedDescription)
        return
      }
      throw error
    }
    try check(ocrDoc.text.localizedCaseInsensitiveContains("Mountain"), "Vision screenshot OCR")
    img.fill(box)
    let blank = dir.appendingPathComponent("blank.png")
    try NSBitmapImageRep(cgImage: img.makeImage()!).representation(using: .png, properties: [:])!
      .write(to: blank)
    let empty = try await batch.importFiles(.selection([blank])) { _, _ in }
    try check(
      empty.failed.values.first?.contains("No text detected") == true,
      "blank screenshot has a distinct reason from OCR failure")
    try await index.put(pdfDoc)
    try await index.put(ocrDoc)
    try check(
      try await index.find("Mountain", smart: false).hits.count == 2, "search across PDF and OCR")
  }
}
