import AppKit
import QuickLook
import SwiftUI

struct LibraryView: View {
  @Bindable var store: Library
  @Environment(\.openWindow) private var openWindow
  @State private var columns = NavigationSplitViewVisibility.all
  @State private var dropping = false

  var body: some View {
    NavigationSplitView(columnVisibility: $columns) {
      Sidebar(store: store).navigationSplitViewColumnWidth(min: 176, ideal: 200, max: 240)
    } detail: {
      VStack(spacing: 0) {
        switch store.phase {
        case .opening:
          ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let reason):
          EmptyState(symbol: "exclamationmark.triangle", title: "Recall can’t open its index", detail: reason) {
            Button("Try Again") { store.open() }.buttonStyle(.borderedProminent)
          }
        case .ready:
          if store.place == .ask {
            AskView(store: store, conversation: store.conversation, inset: columns == .detailOnly)
          } else {
            SearchHeader(store: store, inset: columns == .detailOnly)
            Divider()
            LibraryContent(store: store)
          }
        }
        Divider()
        StatusBar(store: store)
      }
      .ignoresSafeArea(.container, edges: .top)
      .background(Color(nsColor: .windowBackgroundColor))
      .overlay(alignment: .bottom) { NoticeView(store: store) }
    }
    .overlay { if dropping { DropTarget().transition(.opacity.combined(with: .scale(scale: 0.97))) } }
    .animation(Motion.lively, value: dropping)
    .dropDestination(for: URL.self) { urls, _ in
      let files = urls.filter(\.isFileURL)
      guard !files.isEmpty, !store.importing else { return false }
      store.load(.selection(files))
      return true
    } isTargeted: { dropping = $0 && !store.importing }
    .quickLookPreview($store.quickLook)
    .sheet(item: $store.link) { LinkSheet(store: store, draft: $0) }
    .sheet(item: $store.presentedReport) { ImportDetails(store: store, report: $0) }
    .alert("Recall", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
      Button("OK") { store.error = nil }
    } message: {
      Text(store.error ?? "")
    }
    .alert("Clear the local index?", isPresented: $store.showClear) {
      Button("Cancel", role: .cancel) {}
      Button("Clear Index", role: .destructive) { store.clear() }
    } message: {
      Text("This removes all saved links, pins, tracked folders and indexed text from Recall. Your original files stay in place.")
    }
    .onAppear {
      store.showWindow = {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "recall")
      }
    }
  }
}

// MARK: Sidebar

private struct Sidebar: View {
  let store: Library

  var body: some View {
    List(selection: Binding<Library.Place?>(get: { store.place }, set: { if let place = $0 { store.place = place } })) {
      Label("Ask", systemImage: "sparkles").listItemTint(ink).tag(Library.Place.ask)
      Section("Library") {
        row("All Items", "square.grid.2x2", ink, .all, store.results.total)
        row("Pinned", "pin", ink, .pinned, store.results.saved)
      }
      Section("Types") {
        ForEach(kinds, id: \.self) { kind in row(kind, symbol(kind), hue(kind), .kind(kind), store.results.kinds[kind] ?? 0) }
      }
      if !store.folders.isEmpty {
        Section("Folders") {
          ForEach(store.folders) { folder in
            Label {
              Text(folder.name).lineLimit(1).truncationMode(.middle)
            } icon: {
              Image(systemName: folder.watched ? "arrow.triangle.2.circlepath" : "folder")
                .contentTransition(.symbolEffect(.replace))
            }
            .listItemTint(ink).tag(Library.Place.scope(.folder(folder.path)))
            .help(folder.path + (folder.watched ? "\nKept in sync" : "\nNot synced automatically"))
            .contextMenu { FolderActions(store: store, folder: folder) }
          }
        }
      }
    }
    .listStyle(.sidebar)
    .animation(Motion.gentle, value: store.folders)
  }
  private func row(_ title: String, _ symbol: String, _ color: Color, _ scope: Scope, _ count: Int) -> some View {
    Label(title, systemImage: symbol).badge(count).monospacedDigit().listItemTint(color).tag(Library.Place.scope(scope))
  }
}

struct FolderActions: View {
  let store: Library
  let folder: Folder
  var body: some View {
    Toggle("Keep in Sync", isOn: Binding(get: { folder.watched }, set: { store.setWatched(folder.path, $0) }))
    Button("Sync Now") { store.syncNow([folder.path]) }.disabled(store.busy)
    Button("Show in Finder") { store.show(folder.path) }
    Divider()
    Button("Stop Tracking") { store.untrack(folder.path) }
  }
}

// MARK: Header and status

/// The strip beside the window buttons. `inset` leaves room for them when the sidebar is hidden.
struct HeaderBar<Content: View>: View {
  let inset: Bool
  @ViewBuilder var content: Content
  var body: some View {
    HStack(spacing: 10) { content }
      .padding(.leading, inset ? 146 : 16).padding(.trailing, 16).frame(height: 58)
      .animation(Motion.gentle, value: inset)
  }
}

private struct SearchHeader: View {
  @Bindable var store: Library
  let inset: Bool
  @FocusState private var focused: Bool

  var body: some View {
    HeaderBar(inset: inset) {
      HStack(spacing: 9) {
        Image(systemName: "magnifyingglass").foregroundStyle(focused ? ink : .secondary)
        TextField("Search your library", text: $store.query)
          .font(.system(size: 15)).textFieldStyle(.plain).focused($focused)
          .onSubmit { store.submit() }
          .searchKeys(move: store.move) { store.query = "" }
        if store.query.isEmpty {
          Keycap("⌘K").accessibilityHidden(true)
        } else {
          Button {
            store.query = ""
            focused = true
          } label: {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
          }
          .buttonStyle(.plain).accessibilityLabel("Clear search").transition(.scale.combined(with: .opacity))
        }
      }
      .padding(.horizontal, 12).frame(height: 36)
      .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
      .overlay(
        RoundedRectangle(cornerRadius: 10)
          .stroke(focused ? ink.opacity(0.75) : .secondary.opacity(0.25), lineWidth: focused ? 1.5 : 1))
      .shadow(color: focused ? ink.opacity(0.14) : .clear, radius: 5)
      .animation(Motion.quick, value: focused)
      .animation(Motion.quick, value: store.query.isEmpty)

      Toggle(isOn: Binding(get: { store.smart && store.results.smart }, set: { store.smart = $0 })) {
        Label("Smart", systemImage: "sparkles")
      }
      .toggleStyle(.button).disabled(!store.results.smart)
      .help(
        store.results.smart
          ? "Also find related English passages with the on-device language model"
          : "The English language model is unavailable. Keyword search is active.")
      Button { store.newLink() } label: { Label("Save Link", systemImage: "link.badge.plus").labelStyle(.iconOnly) }
        .help("Save a link (⌘L)")
      Button { store.choose() } label: { Label("Add", systemImage: "plus") }
        .buttonStyle(.borderedProminent).disabled(store.importing).help("Add files or folders (⌘O)")
    }
    .controlSize(.large)
    .onAppear { focused = true }
    .onChange(of: store.searchFocus) { focused = true }
    .leavesFileDropsToWindow(focused)
  }
}

private struct StatusBar: View {
  let store: Library
  var body: some View {
    HStack(spacing: 9) {
      Label("On this Mac", systemImage: "internaldrive").help("Recall never sends your documents anywhere")
      if store.preparingRecognition {
        Label("Preparing text recognition", systemImage: "text.viewfinder")
          .help("macOS prepares its text recognizer the first time an app uses it. This can take a minute.")
          .transition(.opacity)
      } else if store.waiting > 0 {
        Label("Smart search: \(store.waiting) left", systemImage: "sparkles").monospacedDigit()
          .contentTransition(.numericText(countsDown: true))
          .help("Keyword search already covers these documents").transition(.opacity)
      }
      Spacer()
      if store.busy { ProgressView().controlSize(.small).transition(.opacity) }
      if let progress = store.importProgress {
        Text("\(progress.current) of \(progress.total)").monospacedDigit().contentTransition(.numericText())
      }
      Text(store.message).lineLimit(1).truncationMode(.middle)
      if let report = store.report {
        Button("Details") { store.presentedReport = report }.buttonStyle(.link)
      }
      if store.busy { Button("Stop") { store.stopImport() }.disabled(store.stopping) }
    }
    .font(.callout).foregroundStyle(.secondary).controlSize(.small).padding(.horizontal, 16).frame(height: 32)
    .overlay(alignment: .top) {
      if let progress = store.importProgress {
        GeometryReader { area in
          Rectangle().fill(ink).frame(width: area.size.width * CGFloat(progress.current) / CGFloat(max(1, progress.total)))
        }
        .frame(height: 2).transition(.opacity).accessibilityHidden(true)
      }
    }
    .animation(Motion.gentle, value: store.importProgress?.current)
    .animation(Motion.gentle, value: store.busy)
    .animation(Motion.gentle, value: store.waiting)
    .animation(Motion.gentle, value: store.preparingRecognition)
    // Without this the labels animate from the window's centre when it first appears.
    .geometryGroup()
  }
}

private struct NoticeView: View {
  let store: Library
  var body: some View {
    ZStack {
      if let notice = store.notice {
        HStack(spacing: 12) {
          Text(notice.text).lineLimit(1).truncationMode(.middle)
          if notice.canUndo {
            // Once something is typed after the removal, Command-Z belongs to the text again.
            let typed = store.place == .ask || store.query != notice.query
            Button("Undo") { store.undoRemove() }.buttonStyle(.link).keyboardShortcut(typed ? nil : KeyboardShortcut("z"))
          }
        }
        .font(.callout.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule()).overlay(Capsule().stroke(.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4).frame(maxWidth: 420).padding(.bottom, 46)
        .transition(.move(edge: .bottom).combined(with: .opacity)).id(notice.id)
      }
    }.animation(Motion.lively, value: store.notice)
  }
}

private struct DropTarget: View {
  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: "square.and.arrow.down").font(.system(size: 38, weight: .light))
        .symbolEffect(.pulse, isActive: !Motion.reduced)
      Text("Drop to index on this Mac").font(.title3.weight(.semibold))
    }
    .foregroundStyle(ink).frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(ink, style: StrokeStyle(lineWidth: 2, dash: [9, 6])))
    .padding(14).allowsHitTesting(false)
  }
}

// MARK: Results

private struct LibraryContent: View {
  let store: Library

  var body: some View {
    if store.results.total == 0 {
      Welcome(store: store)
    } else if store.results.hits.isEmpty {
      empty.id(store.place)
    } else {
      // Complete limits let the split view size its panes without measuring everything inside them.
      HSplitView {
        ResultList(store: store).frame(minWidth: 290, idealWidth: 340, maxWidth: 420, minHeight: 0, maxHeight: .infinity)
        Preview(store: store).frame(minWidth: 400, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
          .layoutPriority(1)
      }
    }
  }

  @ViewBuilder private var empty: some View {
    if !store.query.isEmpty {
      EmptyState(symbol: "text.magnifyingglass", title: "No matches", detail: "Nothing here matches “\(store.query)”.") {
        if store.scope != .all { Button("Search All Items") { store.place = .scope(.all) } }
        Button("Ask Instead") {
          store.conversation.draft = store.query
          store.place = .ask
        }
      }
    } else {
      switch store.scope {
      case .pinned:
        EmptyState(symbol: "pin", title: "No pinned items", detail: "Pin a document with ⌘D to keep it at hand.") {}
      case .kind("Links"):
        EmptyState(symbol: "link", title: "No links yet", detail: "Save an address with your own title and notes.") {
          Button("Save a Link…") { store.newLink() }
        }
      case .kind(let kind):
        EmptyState(symbol: symbol(kind), title: "No \(kind.lowercased()) yet", detail: "Add files or drop them anywhere in this window.") {
          Button("Add Files…") { store.choose() }.disabled(store.importing)
        }
      default:
        EmptyState(symbol: "folder", title: "Nothing indexed here", detail: "Sync the folder to look for supported files.") {
          Button("Sync Now") { store.syncNow() }.disabled(store.busy)
        }
      }
    }
  }
}

private struct ResultList: View {
  let store: Library
  @Namespace private var selection

  var body: some View {
    let hits = store.results.hits
    let firstLoose = hits.first?.loose == false ? hits.first { $0.loose }?.id : nil
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 7) {
        Text(title).font(.headline).lineLimit(1)
        Text("\(store.results.matched)").font(.caption.monospacedDigit().weight(.semibold))
          .foregroundStyle(.secondary).padding(.horizontal, 7).padding(.vertical, 2).background(.quaternary, in: Capsule())
          .contentTransition(.numericText())
        Spacer()
      }.padding(.horizontal, 18).frame(height: 42)
      ScrollViewReader { reader in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 3) {
            ForEach(hits) { hit in
              VStack(alignment: .leading, spacing: 3) {
                if hit.id == firstLoose {
                  Text("Related").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.leading, 10).padding(.top, 10).padding(.bottom, 3)
                }
                ResultRow(store: store, hit: hit, terms: store.results.terms, active: store.selected == hit.id, selection: selection)
              }
              .id(hit.id).transition(.opacity.combined(with: .offset(y: Motion.reduced ? 0 : 8)))
            }
            if store.results.matched > hits.count {
              Text("Showing the first \(hits.count) of \(store.results.matched). Add a word to narrow the search.")
                .font(.caption).foregroundStyle(.secondary).padding(12)
            }
          }.padding(.horizontal, 8).padding(.bottom, 12)
        }
        .onChange(of: store.selected) { _, id in reveal(id, reader) }
        // Not when new files arrive, which would pull the list away from whoever is scrolling it.
        .onChange(of: store.searches) {
          let id = store.selected
          Task {
            // The new rows need to be laid out before the list can scroll to one of them.
            try? await Task.sleep(for: .milliseconds(50))
            reveal(id, reader)
          }
        }
      }
    }
    .background(ink.opacity(0.03))
    // Results of a new search appear at once. Only items that arrive or leave under the same search move.
    .transaction(value: store.searches) { $0.animation = nil }
    .animation(Motion.quick, value: hits.map(\.id))
    .animation(Motion.quick, value: store.selected)
  }
  private func reveal(_ id: String?, _ reader: ScrollViewProxy) {
    if let id { withAnimation(Motion.quick) { reader.scrollTo(id) } }
  }
  private var title: String {
    if !store.query.isEmpty { return "Matches" }
    switch store.scope {
    case .all: return "All Items"
    case .pinned: return "Pinned"
    case .kind(let kind): return kind
    case .folder(let path): return (path as NSString).lastPathComponent
    }
  }
}

private struct ResultRow: View {
  let store: Library
  let hit: Hit
  let terms: [String]
  let active: Bool
  let selection: Namespace.ID
  @State private var hovering = false

  var body: some View {
    Button { store.select(hit.id) } label: {
      HStack(alignment: .top, spacing: 10) {
        Thumbnail(id: hit.id, kind: hit.kind, date: hit.date)
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 5) {
            highlighted(hit.title, terms).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 2)
            if hit.pinned {
              Image(systemName: "pin.fill").font(.caption2).foregroundStyle(ink).transition(.scale.combined(with: .opacity))
            }
          }
          highlighted(hit.snippet, hit.passage == nil ? terms : []).font(.system(size: 12)).foregroundStyle(.secondary)
            .lineLimit(2).lineSpacing(1.5).multilineTextAlignment(.leading)
          HStack(spacing: 5) {
            if hit.passage != nil { Image(systemName: "sparkles").foregroundStyle(ink).help("Found by meaning") }
            Text(hit.id.hasPrefix("example:") ? "Example" : hit.kind)
            Text("·")
            Text(hit.date.formatted(.dateTime.month(.abbreviated).day().year()))
          }.font(.caption).foregroundStyle(.secondary)
        }
      }
      .padding(10).frame(maxWidth: .infinity, alignment: .leading)
      .background {
        if active {
          RoundedRectangle(cornerRadius: 11).fill(ink.opacity(0.14))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(ink.opacity(0.25)))
            .matchedGeometryEffect(id: "selection", in: selection)
        } else if hovering {
          RoundedRectangle(cornerRadius: 11).fill(.primary.opacity(0.045))
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovering = $0 }
    .simultaneousGesture(TapGesture(count: 2).onEnded { store.openOriginal(hit.id) })
    .contextMenu { ItemActions(store: store, hit: hit) }
    .accessibilityLabel("\(hit.title), \(hit.kind)\(hit.pinned ? ", pinned" : "")").accessibilityValue(hit.snippet)
    .accessibilityAddTraits(active ? .isSelected : [])
  }
}

// MARK: Welcome

private struct Welcome: View {
  let store: Library
  @State private var shown = Motion.reduced

  var body: some View {
    VStack(spacing: 18) {
      ZStack {
        card("photo", .orange, angle: -14, x: -46)
        card("chevron.left.forwardslash.chevron.right", .purple, angle: 14, x: 46)
        card("doc.text", .blue, angle: 0, x: 0)
      }
      .frame(height: 110)
      .phaseAnimator([0, 1]) { cards, phase in
        cards.offset(y: Motion.reduced ? 0 : phase == 0 ? -3 : 3)
      } animation: { _ in .easeInOut(duration: 2.4) }
      if store.busy {
        Text("Reading your files").font(.system(size: 28, weight: .bold, design: .rounded))
        ProgressView(value: Double(store.importProgress?.current ?? 0), total: Double(max(1, store.importProgress?.total ?? 1)))
          .frame(width: 280)
        Text(
          store.preparingRecognition
            ? "macOS is preparing text recognition. This happens once and can take a minute." : store.message
        ).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
      } else {
        Text("Find it again.").font(.system(size: 30, weight: .bold, design: .rounded))
        Text("Drop a folder of notes, a PDF or a screenshot here.\nRecall keeps a searchable copy of the text on this Mac.")
          .multilineTextAlignment(.center).lineSpacing(4).foregroundStyle(.secondary)
        HStack(spacing: 12) {
          Button("Try Six Examples") { store.loadExamples() }
          Button("Choose Files or a Folder…") { store.choose() }.buttonStyle(.borderedProminent)
        }.controlSize(.large).padding(.top, 4)
      }
    }
    .padding(24).opacity(shown ? 1 : 0).frame(maxWidth: .infinity, maxHeight: .infinity)
    .animation(Motion.gentle, value: store.busy)
    .onAppear { withAnimation(Motion.lively?.delay(0.05)) { shown = true } }
  }
  private func card(_ symbol: String, _ color: Color, angle: Double, x: CGFloat) -> some View {
    Image(systemName: symbol).font(.system(size: 26, weight: .medium)).foregroundStyle(color)
      .frame(width: 70, height: 88)
      .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
      .overlay(RoundedRectangle(cornerRadius: 12).stroke(color.opacity(0.25)))
      .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
      .rotationEffect(.degrees(shown ? angle : 0)).offset(x: shown ? x : 0, y: angle == 0 ? 0 : 8)
      .accessibilityHidden(true)
  }
}
