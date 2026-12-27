import AppKit
import SwiftUI

/// Search state for the panel. It is separate from the main window, which keeps its own query and selection.
@MainActor @Observable
final class QuickSearch {
  var query = "" { didSet { if query != oldValue { refresh() } } }
  private(set) var hits = [Hit]()
  private(set) var terms = [String]()
  private(set) var selected: String?
  /// Rises each time the panel opens, to replay its entrance and focus the field.
  private(set) var opened = 0
  private let store: Library
  @ObservationIgnored private var task: Task<Void, Never>?

  init(store: Library) { self.store = store }

  func open() {
    opened += 1
    refresh()
  }
  func refresh() {
    guard let index = store.index else { return }
    task?.cancel()
    let query = query, smart = store.smart
    task = Task {
      guard let found = try? await index.find(query, smart: smart), !Task.isCancelled else { return }
      hits = Array(found.hits.prefix(query.isEmpty ? 5 : 8))
      terms = found.terms
      selected = hits.first?.id
    }
  }
  func select(_ id: String) { selected = id }
  func move(_ step: Int) {
    guard let at = hits.firstIndex(where: { $0.id == selected }) else { return }
    selected = hits[min(max(0, at + step), hits.count - 1)].id
  }
  /// Waits for the current query, so a quick Return never opens an older result.
  func open(original: Bool, close: @escaping () -> Void) {
    Task {
      await task?.value
      guard let selected else { return }
      close()
      // Without its original, a document can still be read in the main window.
      if original && store.canOpen(selected) { store.openOriginal(selected) } else { store.reveal(selected) }
    }
  }
}

final class QuickPanel: NSPanel {
  private let search: QuickSearch

  init(store: Library) {
    search = QuickSearch(store: store)
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 660, height: 460), styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: true)
    isFloatingPanel = true
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    backgroundColor = .clear
    isOpaque = false
    // The shadow is drawn in SwiftUI, because the panel is taller than its visible content.
    hasShadow = false
    hidesOnDeactivate = false
    animationBehavior = .none
    title = "Quick Search"
    contentView = NSHostingView(rootView: QuickSearchView(search: search, close: { [weak self] in self?.orderOut(nil) }))
  }
  override var canBecomeKey: Bool { true }
  override func resignKey() {
    super.resignKey()
    orderOut(nil)
  }
  override func cancelOperation(_ sender: Any?) { orderOut(nil) }

  func toggle() {
    if isVisible && isKeyWindow {
      orderOut(nil)
      return
    }
    let mouse = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
    if let area = screen?.visibleFrame {
      setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: area.maxY - area.height * 0.16 - frame.height))
    }
    search.open()
    makeKeyAndOrderFront(nil)
  }
}

private struct QuickSearchView: View {
  @Bindable var search: QuickSearch
  let close: () -> Void
  @FocusState private var focused: Bool
  @State private var shown = false
  @Namespace private var selection

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(ink)
        TextField("Search Recall", text: $search.query).textFieldStyle(.plain).font(.system(size: 21)).focused($focused)
          .onSubmit { search.open(original: false, close: close) }
          .searchKeys(move: search.move) { if search.query.isEmpty { close() } else { search.query = "" } }
      }.padding(.horizontal, 18).frame(height: 58)
      if !search.hits.isEmpty {
        Divider()
        VStack(spacing: 2) {
          ForEach(search.hits) { hit in row(hit) }
        }.padding(7)
      } else if !search.query.isEmpty {
        Divider()
        Text("No matches").foregroundStyle(.secondary).padding(18)
      }
      Divider()
      HStack(spacing: 6) {
        Keycap("↩")
        Text("Show in Recall")
        Keycap("⌘↩").padding(.leading, 8)
        Text("Open")
        Spacer()
        Keycap("esc")
        Text(search.query.isEmpty ? "Close" : "Clear")
      }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: 32)
    }
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    .overlay(RoundedRectangle(cornerRadius: 18).stroke(.primary.opacity(0.12)))
    .clipShape(RoundedRectangle(cornerRadius: 18))
    .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
    .background {
      Button("") { search.open(original: true, close: close) }.keyboardShortcut(.return).opacity(0).accessibilityHidden(true)
    }
    .animation(Motion.quick, value: search.hits)
    .animation(Motion.quick, value: search.selected)
    .scaleEffect(shown ? 1 : 0.96, anchor: .top).opacity(shown ? 1 : 0)
    .padding(24).frame(maxHeight: .infinity, alignment: .top).tint(ink)
    .onChange(of: search.opened, initial: true) {
      focused = true
      shown = Motion.reduced
      withAnimation(Motion.lively) { shown = true }
    }
  }

  private func row(_ hit: Hit) -> some View {
    let active = search.selected == hit.id
    return Button {
      search.select(hit.id)
      search.open(original: false, close: close)
    } label: {
      HStack(spacing: 11) {
        Thumbnail(id: hit.id, kind: hit.kind, date: hit.date, size: 28)
        VStack(alignment: .leading, spacing: 1) {
          highlighted(hit.title, search.terms).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
          highlighted(hit.snippet, hit.passage == nil ? search.terms : []).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        Spacer(minLength: 6)
        if hit.pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(ink) }
      }
      .padding(.horizontal, 10).frame(height: 42)
      .background {
        if active {
          RoundedRectangle(cornerRadius: 10).fill(ink.opacity(0.17)).matchedGeometryEffect(id: "row", in: selection)
        }
      }.contentShape(Rectangle())
    }
    .buttonStyle(.plain).accessibilityLabel("\(hit.title), \(hit.kind)").accessibilityAddTraits(active ? .isSelected : [])
  }
}
