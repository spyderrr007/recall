import AppKit
import PDFKit
import SwiftUI

struct Preview: View {
  let store: Library
  @AppStorage("previewText") private var prefersText = false
  @State private var narrow = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let document = store.current {
        let item = document.entry, original = document.original
        let hit = store.results.hits.first { $0.id == item.id }
        let visual = item.kind == "Images" || item.kind == "PDFs"
        let showsOriginal = visual && !prefersText && original != nil
        header(item, hit, picker: visual && original != nil).padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 12)
        if let notice = notice(document) {
          Label(notice, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
            .padding(.horizontal, 22).padding(.bottom, 10)
        }
        Divider()
        ZStack {
          if showsOriginal, let original {
            if item.kind == "PDFs" {
              PDFPreview(url: original, terms: store.results.terms, passage: hit?.passage)
            } else {
              ImagePreview(url: original)
            }
          } else {
            DocumentText(
              entry: item, terms: store.results.terms, related: hit?.passage, match: store.match,
              counted: { store.matchCount = $0 }
            ).equatable()
          }
        }
        // The date makes a file that changed on disk load again.
        .id("\(item.id) \(item.date.timeIntervalSince1970) \(showsOriginal)").transition(.opacity)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: showsOriginal, initial: true) { if showsOriginal { store.matchCount = 0 } }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color(nsColor: .textBackgroundColor))
    .onGeometryChange(for: Bool.self) { $0.size.width < 520 } action: { narrow = $0 }
    .animation(Motion.quick, value: store.current?.entry.id)
    .animation(Motion.quick, value: prefersText)
  }

  private func notice(_ document: Library.Document) -> String? {
    if document.original == nil, !document.entry.isLink, !document.entry.isSample {
      return "The original file is unavailable. This is the indexed text."
    }
    return document.note
  }

  private func header(_ item: Entry, _ hit: Hit?, picker: Bool) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 12) {
        title(item)
        if !narrow {
          matches
          if picker { modes }
        }
        actions(item, hit)
      }
      // In a narrow window the name keeps its row, and these controls move below it. ViewThatFits would do
      // this too, but it measures both layouts again on every frame of an animation.
      if narrow && (picker || store.matchCount > 0) {
        HStack(spacing: 12) {
          if picker { modes }
          matches
        }
      }
    }
    // Buttons act on this document, so they pause while another one is loading.
    .disabled(store.selected != item.id)
  }
  private func title(_ item: Entry) -> some View {
    HStack(spacing: 12) {
      Thumbnail(id: item.id, kind: item.kind, date: item.date, size: 40)
      VStack(alignment: .leading, spacing: 3) {
        Text(item.title).font(.system(size: 17, weight: .bold, design: .rounded))
          .lineLimit(1).truncationMode(.middle).help(item.title)
        Text("\(item.location) · \(item.date.formatted(date: .abbreviated, time: .omitted))")
          .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(item.isSample ? "" : item.id)
      }.frame(minWidth: 130, idealWidth: 170, maxWidth: .infinity, alignment: .leading)
    }
  }
  @ViewBuilder private var matches: some View {
    if store.matchCount > 0 {
      HStack(spacing: 4) {
        Text("\(store.match + 1) of \(store.matchCount)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
          .contentTransition(.numericText()).animation(Motion.quick, value: store.match).fixedSize()
        button("Previous match (⇧⌘G)", "chevron.up") { store.stepMatch(-1) }
        button("Next match (⌘G)", "chevron.down") { store.stepMatch(1) }
      }.transition(.opacity)
    }
  }
  private var modes: some View {
    Picker("Preview", selection: $prefersText) {
      Text("Original").tag(false)
      Text("Text").tag(true)
    }.pickerStyle(.segmented).labelsHidden().fixedSize()
  }
  private func actions(_ item: Entry, _ hit: Hit?) -> some View {
    let pinned = hit?.pinned == true
    return HStack(spacing: 10) {
      button(pinned ? "Unpin (⌘D)" : "Pin (⌘D)", pinned ? "pin.fill" : "pin", active: pinned) { store.togglePin(item.id) }
        .symbolEffect(.bounce, options: .nonRepeating, value: !Motion.reduced && pinned)
      if item.isLink {
        button("Open link", "arrow.up.right") { store.show(item.id) }
      } else if !item.isSample {
        button("Show in Finder (⇧⌘R)", "folder") { store.show(item.id) }
      }
      Menu {
        ItemActions(store: store, hit: hit)
      } label: {
        Image(systemName: "ellipsis.circle")
      }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More actions").accessibilityLabel("More actions")
    }.font(.title3)
  }
  private func button(_ help: String, _ symbol: String, active: Bool = false, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol).foregroundStyle(active ? ink : .secondary).contentTransition(.symbolEffect(.replace))
    }.buttonStyle(.borderless).help(help).accessibilityLabel(help.components(separatedBy: " (")[0])
  }
}

// MARK: Images

private struct ImagePreview: View {
  let url: URL
  @State private var image: NSImage?
  @State private var failed = false

  var body: some View {
    ZStack {
      if let image {
        ZoomableImage(image: image).transition(.opacity.combined(with: .scale(scale: Motion.reduced ? 1 : 0.985)))
      } else if failed {
        EmptyState(symbol: "photo", title: "Can’t show this image", detail: "Switch to Text to read what Recall found in it.") {}
      } else {
        ProgressView().controlSize(.small)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity).background(.primary.opacity(0.03))
    .task(id: url) {
      let loaded = await Task.detached(priority: .userInitiated) { () -> CGImage? in
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { Reader.thumbnail($0, longest: 4_000) }.map(Self.readyToDraw)
      }.value
      guard !Task.isCancelled else { return }
      withAnimation(Motion.gentle) {
        image = loaded.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        failed = loaded == nil
      }
    }
    .accessibilityLabel("Image preview of \(url.lastPathComponent)")
  }
  /// Converts an image to the screen's own format. Otherwise Core Animation does that on the main thread.
  nonisolated private static func readyToDraw(_ image: CGImage) -> CGImage {
    let space = CGDisplayCopyColorSpace(CGMainDisplayID())
    let format = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    guard let context = CGContext(
      data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: format)
    else { return image }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return context.makeImage() ?? image
  }
}

/// Fits the image to the pane, then allows pinch, double-click and scroll.
private struct ZoomableImage: NSViewRepresentable {
  let image: NSImage

  final class FittingScrollView: NSScrollView {
    var isFitted = true
    override func layout() {
      super.layout()
      if isFitted { fit() }
    }
    func fit() {
      guard let size = documentView?.frame.size, size.width > 0, size.height > 0 else { return }
      let scale = min((bounds.width - 32) / size.width, (bounds.height - 32) / size.height, 1)
      minMagnification = max(0.01, min(scale, 0.1))
      if scale > 0, abs(magnification - scale) > 0.0001 { magnification = scale }
    }
    override func magnify(with event: NSEvent) {
      isFitted = false
      super.magnify(with: event)
    }
    @objc func toggleZoom(_ click: NSClickGestureRecognizer) {
      let point = documentView.map { click.location(in: $0) } ?? .zero
      isFitted.toggle()
      NSAnimationContext.runAnimationGroup { context in
        context.duration = Motion.reduced ? 0 : 0.25
        if isFitted {
          let size = documentView?.frame.size ?? .zero
          animator().magnification = min((bounds.width - 32) / size.width, (bounds.height - 32) / size.height, 1)
        } else {
          animator().setMagnification(max(1, magnification * 2), centeredAt: point)
        }
      }
    }
  }
  /// Keeps an image smaller than the pane in the middle.
  final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
      var rect = super.constrainBoundsRect(proposed)
      guard let size = documentView?.frame.size else { return rect }
      if rect.width > size.width { rect.origin.x = (size.width - rect.width) / 2 }
      if rect.height > size.height { rect.origin.y = (size.height - rect.height) / 2 }
      return rect
    }
  }

  func makeNSView(context: Context) -> FittingScrollView {
    let scroll = FittingScrollView()
    let clip = CenteringClipView()
    clip.drawsBackground = false
    scroll.contentView = clip
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    scroll.autohidesScrollers = true
    scroll.allowsMagnification = true
    scroll.maxMagnification = 8
    let view = NSImageView(frame: NSRect(origin: .zero, size: image.size))
    view.image = image
    view.imageScaling = .scaleProportionallyUpOrDown
    scroll.documentView = view
    let click = NSClickGestureRecognizer(target: scroll, action: #selector(FittingScrollView.toggleZoom))
    click.numberOfClicksRequired = 2
    scroll.addGestureRecognizer(click)
    return scroll
  }
  func updateNSView(_ scroll: FittingScrollView, context: Context) {}
}

// MARK: PDFs

private struct PDFPreview: NSViewRepresentable {
  let url: URL
  let terms: [String]
  let passage: String?

  final class Coordinator: NSObject, PDFDocumentDelegate {
    weak var view: PDFView?
    private var terms: [String]?
    private var phrase: String?
    private var found = [PDFSelection]()

    func search(_ terms: [String]) {
      guard let view, let document = view.document, terms != self.terms else { return }
      self.terms = terms
      document.cancelFindString()
      found = []
      view.highlightedSelections = nil
      // The words side by side are a better place to start reading than the first page with one of them.
      phrase = terms.count > 1 ? terms.joined(separator: " ") : nil
      if !terms.isEmpty {
        document.beginFindStrings(terms + [phrase].compactMap { $0 }, withOptions: [.caseInsensitive, .diacriticInsensitive])
      }
    }
    // PDFKit searches in the background and reports each match on the main thread.
    func didMatchString(_ instance: PDFSelection) {
      guard found.count < 300 else { return }
      if let phrase, instance.string?.lowercased() == phrase {
        self.phrase = nil
        view?.go(to: instance)
        return
      }
      instance.color = .systemYellow.withAlphaComponent(0.45)
      found.append(instance)
      if found.count == 1 { view?.go(to: instance) }
      if found.count < 20 || found.count % 20 == 0 { view?.highlightedSelections = found }
    }
    func documentDidEndDocumentFind(_ notification: Notification) { view?.highlightedSelections = found }
  }

  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeNSView(context: Context) -> PDFView {
    let view = PDFView()
    view.autoScales = true
    view.displayMode = .singlePageContinuous
    view.backgroundColor = .clear
    view.document = PDFDocument(url: url)
    view.document?.delegate = context.coordinator
    context.coordinator.view = view
    view.setAccessibilityLabel("PDF preview")
    return view
  }
  func updateNSView(_ view: PDFView, context: Context) {
    // A passage spans lines, so its opening words locate it.
    let opening = passage.map { [$0.split(whereSeparator: \.isWhitespace).prefix(5).joined(separator: " ")] }
    context.coordinator.search(opening ?? terms)
  }
  static func dismantleNSView(_ view: PDFView, coordinator: Coordinator) { view.document?.cancelFindString() }
}

// MARK: Text and code

/// NSTextView keeps large documents selectable and can scroll to a match inside a line.
private struct DocumentText: NSViewRepresentable, Equatable {
  let entry: Entry
  let terms: [String]
  let related: String?
  let match: Int
  let counted: (Int) -> Void

  static func == (a: Self, b: Self) -> Bool {
    a.entry == b.entry && a.terms == b.terms && a.related == b.related && a.match == b.match
  }

  final class Coordinator {
    var ranges = [NSRange]()
    var content: (entry: Entry, terms: [String], related: String?)?
    var shown: Int?
  }

  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    scroll.drawsBackground = false
    let view = scroll.documentView as! NSTextView
    view.isEditable = false
    view.drawsBackground = false
    view.textContainer?.lineFragmentPadding = 0
    view.textContainerInset = NSSize(width: 22, height: 14)
    view.setAccessibilityLabel("Indexed text")
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let view = scroll.documentView as? NSTextView, let storage = view.textStorage else { return }
    let state = context.coordinator
    if state.content.map({ $0.entry != entry || $0.terms != terms || $0.related != related }) ?? true {
      state.content = (entry, terms, related)
      state.shown = nil
      state.ranges = fill(storage)
      let count = state.ranges.count
      DispatchQueue.main.async { counted(count) }
    }
    // Other updates, such as a change of appearance, must not move what the user is reading.
    guard state.shown != match else { return }
    state.shown = match
    guard !state.ranges.isEmpty else {
      view.scroll(.zero)
      return
    }
    let target = state.ranges[min(match, state.ranges.count - 1)]
    view.scrollRangeToVisible(target)
    if match > 0 || state.ranges.count > 1 { view.showFindIndicator(for: target) }
  }

  /// Styles the text and returns what to step through: the related passage first, then each search match.
  private func fill(_ storage: NSTextStorage) -> [NSRange] {
    let code = entry.kind == "Code", size: CGFloat = code ? 13 : 15
    let style = NSMutableParagraphStyle()
    style.lineSpacing = code ? 4 : 6
    let text = NSMutableAttributedString(string: entry.text, attributes: [
      .font: code ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular) : NSFont.systemFont(ofSize: size),
      .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
    ])
    for item in Highlighter.tokens(in: entry.text, ext: (entry.title as NSString).pathExtension) {
      text.addAttributes(Highlighter.attributes(for: item.token, size: size), range: item.range)
    }
    var ranges = [NSRange]()
    if let related, let passage = entry.text.range(of: related) {
      let range = NSRange(passage, in: entry.text)
      text.addAttribute(.backgroundColor, value: NSColor.systemIndigo.withAlphaComponent(0.15), range: range)
      ranges.append(NSRange(location: range.location, length: min(range.length, 1)))
    }
    let matches = Results.highlights(in: entry.text, terms: terms).map { NSRange($0, in: entry.text) }
      .sorted { $0.location < $1.location }
    for range in matches {
      text.addAttributes(
        [.backgroundColor: NSColor.systemYellow.withAlphaComponent(0.4), .foregroundColor: NSColor.labelColor], range: range)
    }
    storage.setAttributedString(text)
    return related == nil ? matches : ranges + matches
  }
}
