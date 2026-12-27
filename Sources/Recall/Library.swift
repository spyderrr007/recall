import AppKit
import SwiftUI

/// App state shared by the main window, quick search and the menu bar.
/// Views update only for the properties they read, which keeps typing and browsing light.
@MainActor @Observable
final class Library {
  static let shared = Library()

  enum Phase: Equatable { case opening, ready, failed(String) }
  enum Place: Hashable { case ask, scope(Scope) }
  struct Notice: Equatable {
    let id = UUID()
    let text: String
    var canUndo = false
    /// What was being searched when the message appeared.
    var query = ""
  }
  /// One open document. Its parts change together, so a preview never pairs a title with another file.
  struct Document: Equatable {
    let entry: Entry
    let note: String?
    /// The file on disk, or nil when it is gone or its path now leads elsewhere.
    let original: URL?
  }
  /// The inputs that decide what a search returns.
  private struct Request: Equatable {
    let query: String, scope: Scope, smart: Bool
  }

  private(set) var phase = Phase.opening
  private(set) var results = Results()
  private(set) var selected: String?
  private(set) var current: Document?
  private(set) var folders = [Folder]()
  var query = "" { didSet { if query != oldValue { refresh() } } }
  var place = Place.scope(.all) { didSet { if place != oldValue, case .scope = place { refresh() } } }
  var smart: Bool {
    didSet {
      defaults.set(smart, forKey: "smart")
      refresh()
    }
  }

  var menuBar: Bool {
    didSet {
      defaults.set(menuBar, forKey: "menuBar")
      menuBarChanged(menuBar)
    }
  }
  @ObservationIgnored var menuBarChanged: (Bool) -> Void = { _ in }

  private(set) var busy = false
  /// True while files the user chose are being indexed, as opposed to a folder sync.
  private(set) var importing = false
  private(set) var importProgress: (current: Int, total: Int)?
  private(set) var preparingRecognition = false
  /// Documents that still need Smart search vectors.
  private(set) var waiting = 0
  private(set) var report: ImportReport?
  private(set) var message = "Ready"
  private(set) var notice: Notice?
  var presentedReport: ImportReport?
  var link: LinkDraft?
  var showClear = false
  var quickLook: URL?
  var error: String?

  private(set) var shortcut: String
  private(set) var shortcutIssue: String?

  /// Rises when the query, scope or Smart setting changes, but not when data changes under the same search.
  private(set) var searches = 0
  /// Changes when a command asks for the search field.
  private(set) var searchFocus = 0
  /// Search matches in the open document, and the one being shown.
  var matchCount = 0
  private(set) var match = 0

  let conversation = Conversation()
  /// Opens the main window. Until SwiftUI provides a better way, opening the running app again does the same.
  @ObservationIgnored var showWindow: () -> Void = { NSWorkspace.shared.open(Bundle.main.bundleURL) }
  @ObservationIgnored var showQuickSearch: () -> Void = {}

  @ObservationIgnored private(set) var index: Search?
  @ObservationIgnored private var location: URL?
  private let folder: URL?
  private let defaults: UserDefaults
  @ObservationIgnored private var shown: Request?
  @ObservationIgnored private var preferred: String?
  @ObservationIgnored private var searchTask: Task<Void, Never>?
  private var importTask: Task<Void, Never>?
  @ObservationIgnored private var embedTask: Task<Void, Never>?
  @ObservationIgnored private var noticeTask: Task<Void, Never>?
  @ObservationIgnored private var removed: (entry: Entry, note: String?, pinned: Bool)?
  @ObservationIgnored private var watcher: Watcher?
  @ObservationIgnored private var hotKey: HotKey?
  @ObservationIgnored private var changedFolders = Set<String>()
  /// Files the user chose while a folder sync was running.
  @ObservationIgnored private var queued: ImportSource?
  @ObservationIgnored private var clearing = false
  @ObservationIgnored private var lastLiveRefresh = Date.distantPast

  var scope: Scope {
    if case .scope(let scope) = place { return scope }
    return .all
  }
  var selectedHit: Hit? { results.hits.first { $0.id == selected } }
  var stopping: Bool { importTask?.isCancelled ?? false }

  /// `folder` holds the index. RECALL_DATA overrides the default location for development and tests.
  init(folder: URL? = nil, defaults: UserDefaults = .standard) {
    self.folder = folder ?? ProcessInfo.processInfo.environment["RECALL_DATA"].map { URL(fileURLWithPath: $0) }
    self.defaults = defaults
    smart = defaults.object(forKey: "smart") as? Bool ?? true
    menuBar = defaults.object(forKey: "menuBar") as? Bool ?? true
    shortcut = defaults.string(forKey: "shortcut") ?? Shortcut.choices[0].id
    open()
  }

  func open() {
    do {
      let fm = FileManager.default
      let folder = try self.folder ?? fm.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
      ).appendingPathComponent("RecallLocal", isDirectory: true)
      try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let file = folder.appendingPathComponent("index.sqlite")
      location = file
      index = try Search(path: file.path)
      try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
      phase = .ready
    } catch {
      phase = .failed(error.localizedDescription)
      return
    }
    refresh()
    embed()
    reloadFolders(sync: true)
  }

  // MARK: Searching and selection

  func refresh(prefer: String? = nil, now: Bool = false) {
    guard let index else { return }
    if let prefer { preferred = prefer }
    searchTask?.cancel()
    let request = Request(query: query.trimmingCharacters(in: .whitespacesAndNewlines), scope: scope, smart: smart)
    searchTask = Task {
      do {
        if !now, let shown, shown.query != request.query { try await Task.sleep(for: .milliseconds(90)) }
        var found = try await index.find(request.query, in: request.scope, smart: request.smart)
        // A long list shows only its newest items. The one the user is on, or asked for, is always included.
        if request.query.isEmpty, let id = preferred ?? (shown?.scope == request.scope ? selected : nil),
          !found.hits.contains(where: { $0.id == id }), let hit = try await index.hit(id, in: request.scope)
        {
          found.hits.insert(hit, at: 0)
        }
        try Task.checkCancellation()
        let before = shown
        let isNewSearch = before.map {
          $0.scope != request.scope || ($0.query != request.query && !request.query.isEmpty)
        } ?? true
        if before?.query != request.query { match = 0 }
        if before != request { searches += 1 }
        shown = request
        results = found
        let wanted = preferred ?? (isNewSearch ? nil : selected)
        preferred = nil
        let hit = found.hits.first { $0.id == wanted } ?? found.hits.first
        select(hit?.id)
        if let before, before.query != request.query, !request.query.isEmpty {
          let count = found.hits.count == 1 ? "1 result" : "\(found.hits.count) results"
          announce(hit.map { "\(count). \($0.title) selected." } ?? "No results")
        }
      } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
  }
  func focusSearch() {
    if place == .ask { place = .scope(.all) }
    searchFocus += 1
  }
  func stepMatch(_ step: Int) {
    if matchCount > 0 { match = (match + step + matchCount) % matchCount }
  }
  func select(_ id: String?) {
    if selected != id { match = 0 }
    selected = id
    guard let id, let index else {
      current = nil
      return
    }
    // The previous document stays on screen until the next one is loaded, so browsing does not flicker.
    Task {
      do {
        guard let item = try await index.get(id) else { return }
        let url = item.entry.url
        let original = await Task.detached { url.flatMap { $0.isFileURL && Reader.isOriginal($0) ? $0 : nil } }.value
        if selected == id { current = Document(entry: item.entry, note: item.note, original: original) }
      } catch { self.error = error.localizedDescription }
    }
  }
  func move(_ step: Int) {
    let hits = results.hits
    guard let at = hits.firstIndex(where: { $0.id == selected }) else { return }
    let next = min(max(0, at + step), hits.count - 1)
    select(hits[next].id)
    announce("\(hits[next].title), \(hits[next].kind), \(next + 1) of \(hits.count)")
  }
  /// Shows one document in the main window, whatever is being searched there.
  func reveal(_ id: String) {
    showWindow()
    if results.hits.contains(where: { $0.id == id }), case .scope = place {
      select(id)
    } else {
      query = ""
      place = .scope(.all)
      refresh(prefer: id, now: true)
    }
  }
  /// Opens the best match for what is typed now, even when its results have not arrived yet.
  func submit(original: Bool = false) {
    let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    Task {
      if shown?.query != typed || shown?.scope != scope {
        refresh(now: true)
        await searchTask?.value
      }
      guard let selected else { return }
      if original { openOriginal(selected) } else { show(selected) }
    }
  }

  // MARK: Items

  private func file(_ id: String?) -> URL? {
    guard let id, let url = Entry.url(for: id), url.isFileURL else { return nil }
    guard FileManager.default.fileExists(atPath: url.path) else {
      error = "The original file is unavailable. The indexed copy is still here."
      return nil
    }
    return url
  }
  /// Shows a file in Finder or opens a link in the browser.
  func show(_ id: String?) {
    if let id, let url = Entry.url(for: id), !url.isFileURL {
      NSWorkspace.shared.open(url)
    } else if let url = file(id) {
      NSWorkspace.shared.activateFileViewerSelecting([url])
    }
  }
  /// Opens the original in its default app.
  func openOriginal(_ id: String?) {
    if let id, let url = Entry.url(for: id), !url.isFileURL {
      NSWorkspace.shared.open(url)
    } else if let url = file(id) {
      NSWorkspace.shared.open(url)
    }
  }
  func canOpen(_ id: String) -> Bool {
    guard let url = Entry.url(for: id) else { return false }
    return !url.isFileURL || FileManager.default.fileExists(atPath: url.path)
  }
  func showIndex() {
    if let location { NSWorkspace.shared.activateFileViewerSelecting([location]) }
  }
  func preview(_ id: String?) {
    guard let url = file(id) else { return }
    guard Reader.isOriginal(url) else {
      error = "The original path has changed. Check it in Finder before previewing."
      return
    }
    quickLook = url
  }
  func copyText(_ id: String?) {
    guard let id, let index else { return }
    Task {
      do {
        guard let text = try await index.get(id)?.entry.text else { return }
        NSPasteboard.general.clearContents()
        tell(NSPasteboard.general.setString(text, forType: .string) ? "Text copied" : "Couldn’t copy the text")
      } catch { self.error = error.localizedDescription }
    }
  }
  func togglePin(_ id: String?) {
    guard let id, let index, let hit = results.hits.first(where: { $0.id == id }) else { return }
    Task {
      do {
        try await index.setPinned(id, !hit.pinned)
        refresh(prefer: scope == .pinned ? neighbour(of: id) : nil, now: true)
      } catch { self.error = error.localizedDescription }
    }
  }
  private func neighbour(of id: String) -> String? {
    let hits = results.hits
    guard let at = hits.firstIndex(where: { $0.id == id }) else { return nil }
    return hits.indices.contains(at + 1) ? hits[at + 1].id : (at > 0 ? hits[at - 1].id : nil)
  }
  func forget(_ id: String?) {
    guard let id, let index else { return }
    let next = selected == id ? neighbour(of: id) : nil
    Task {
      do {
        guard let item = try await index.get(id) else { return }
        try await index.remove(id)
        removed = item
        tell("Removed “\(item.entry.title)”", undo: true)
        refresh(prefer: next, now: true)
      } catch { self.error = error.localizedDescription }
    }
  }
  func undoRemove() {
    guard let index, let item = removed else { return }
    removed = nil
    notice = nil
    Task {
      do {
        try await index.put(item.entry, note: item.note)
        if item.pinned { try await index.setPinned(item.entry.id, true) }
        embed()
        refresh(prefer: item.entry.id, now: true)
      } catch { self.error = error.localizedDescription }
    }
  }
  /// Empties the index. Work in progress is stopped first, so nothing is written back behind the user's request.
  func clear() {
    guard let index, !clearing else { return }
    clearing = true
    Task {
      watcher = nil
      changedFolders = []
      queued = nil
      importTask?.cancel()
      await importTask?.value
      embedTask?.cancel()
      await embedTask?.value
      busy = true
      do {
        try await index.clear()
        conversation.clear()
        removed = nil
        report = nil
        presentedReport = nil
        query = ""
        place = .scope(.all)
        message = "Ready"
        tell("Local index cleared")
      } catch { self.error = "The index was not cleared. " + error.localizedDescription }
      busy = false
      clearing = false
      changedFolders = []
      reloadFolders()
      refresh(now: true)
    }
  }

  // MARK: Links and examples

  func newLink() {
    // A second Command-L must not throw away a link that is being written.
    if link == nil { link = LinkDraft() }
  }
  func editLink(_ id: String) {
    guard let index else { return }
    Task {
      do { if let entry = try await index.get(id)?.entry { link = LinkDraft(entry) } } catch {
        self.error = error.localizedDescription
      }
    }
  }
  /// Combines a draft with the bookmark already saved for its address, or returns nil when there is none.
  func merged(_ draft: LinkDraft) async -> LinkDraft? {
    guard let entry = try? Entry.bookmark(draft.address, title: "", notes: ""),
      entry.id != draft.original, entry.id != draft.replaces, let saved = try? await index?.get(entry.id)?.entry
    else { return nil }
    let known = LinkDraft(saved)
    var out = draft
    out.replaces = saved.id
    if out.title.isEmpty { out.title = known.title }
    if !known.notes.isEmpty, known.notes != draft.notes {
      out.notes = [known.notes, draft.notes].filter { !$0.isEmpty }.joined(separator: "\n")
    }
    return out
  }
  func saveLink(_ draft: LinkDraft) async throws {
    guard let index else { throw RecallError("The local index is not open.") }
    let entry = try Entry.bookmark(draft.address, title: draft.title, notes: draft.notes)
    // Notes exist only here, so never overwrite another bookmark's.
    if entry.id != draft.original, entry.id != draft.replaces, try await index.get(entry.id) != nil {
      throw RecallError("This link is already saved.")
    }
    try await index.put(entry)
    if let old = draft.original, old != entry.id {
      let pinned = try await index.get(old)?.pinned ?? false
      try await index.remove(old, exclude: false)
      if pinned { try await index.setPinned(entry.id, true) }
    }
    tell(draft.isNew ? "Link saved" : "Link updated")
    embed()
    query = ""
    refresh(prefer: entry.id, now: true)
  }
  func loadExamples() {
    guard let index else { return }
    Task {
      do {
        for entry in Entry.samples { try await index.put(entry) }
        embed()
        query = ""
        place = .scope(.all)
        refresh(prefer: Entry.samples[0].id, now: true)
      } catch { self.error = error.localizedDescription }
    }
  }

  // MARK: Importing

  func choose() {
    guard !importing, index != nil else { return }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = true
    panel.allowsMultipleSelection = true
    panel.prompt = "Index locally"
    panel.message =
      "Choose files or folders. Recall stores their text on this Mac until you remove it. Avoid folders with sensitive data."
    if panel.runModal() == .OK { load(.selection(panel.urls)) }
  }
  func load(_ source: ImportSource) {
    guard let index else { return }
    var background = false
    if case .sync = source { background = true }
    guard !busy else {
      // What the user chose goes ahead of a folder sync, which continues afterwards.
      if !background && !importing && !clearing {
        queued = source
        importTask?.cancel()
      }
      return
    }
    busy = true
    importing = !background
    if !background {
      presentedReport = nil
      report = nil
    }
    message = background ? "Checking folders…" : "Reading files…"
    let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Indexing files")
    importTask = Task(priority: background ? .utility : .userInitiated) {
      do {
        if case .selection(let urls) = source { try await track(urls, in: index) }
        let result = try await index.importFiles(source) { current, total, url in
          guard !Task.isCancelled else { return }
          importProgress = (current, total)
          message = (Reader.kind(of: url) == "Images" ? "Reading image text · " : "Indexing · ") + url.lastPathComponent
          showProgress()
        }
        if background {
          let quiet = result.indexed.isEmpty && result.missing.isEmpty && result.failed.isEmpty
            && result.skipped.isEmpty && !result.stopped
          message = quiet ? "Folders are up to date" : "Synced · " + result.summary
          if queued == nil {
            if report != nil { report?.merge(result) } else if !quiet { report = result }
          } else if case .sync(let paths) = source {
            changedFolders.formUnion(paths)
          }
        } else {
          report = result
          message = "Last import · " + result.summary
          announce(message)
        }
      } catch is CancellationError {
        message = "Stopped"
      } catch {
        // A folder that cannot sync should not interrupt whatever the user is doing.
        message = background ? "Sync paused · " + error.localizedDescription : "Import stopped"
        if !background { self.error = error.localizedDescription }
      }
      ProcessInfo.processInfo.endActivity(activity)
      busy = false
      importing = false
      importProgress = nil
      importTask = nil
      guard !clearing else { return }
      embed()
      refresh(now: true)
      if let next = queued {
        queued = nil
        load(next)
      } else {
        syncChanged()
      }
    }
  }
  private func showProgress() {
    guard Date().timeIntervalSince(lastLiveRefresh) > 1 else { return }
    lastLiveRefresh = Date()
    refresh()
  }
  func stopImport() {
    importTask?.cancel()
    message = "Stopping after the current files…"
  }
  func removeMissing(_ files: [URL]) {
    guard let index else { return }
    Task {
      do {
        // A file may have come back since the report was made.
        let gone = files.filter { Search.isGone($0.path) }
        for file in gone { try await index.remove(file.path, exclude: false) }
        report?.missing = []
        tell("Removed \(gone.count) missing \(gone.count == 1 ? "file" : "files")")
        refresh(now: true)
      } catch { self.error = error.localizedDescription }
    }
  }

  /// Computes Smart search vectors in the background. Keyword search works before this finishes.
  private func embed() {
    guard embedTask == nil, let index else { return }
    embedTask = Task(priority: .utility) {
      do {
        repeat {
          try Task.checkCancellation()
          waiting = try await index.embedNext()
        } while waiting > 0
      } catch {
        // Unfinished documents stay marked and resume with the next import or launch.
      }
      waiting = 0
      embedTask = nil
      if smart, !query.isEmpty { refresh() }
    }
  }

  /// See `Reader.prepareRecognition`. macOS keeps the result until it is updated or the app moves.
  func prepareRecognition() {
    let system = ProcessInfo.processInfo.operatingSystemVersionString + " " + Bundle.main.bundlePath
    guard defaults.string(forKey: "recognizer") != system, !preparingRecognition else { return }
    preparingRecognition = true
    Task {
      await Task.detached(priority: .utility) { Reader.prepareRecognition() }.value
      defaults.set(system, forKey: "recognizer")
      preparingRecognition = false
    }
  }

  // MARK: Folders

  private func track(_ urls: [URL], in index: Search) async throws {
    for url in urls where (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
      if Reader.refusal(url) == nil { try await index.track(url.resolvingSymlinksInPath().path) }
    }
    reloadFolders()
  }
  private func reloadFolders(sync: Bool = false) {
    guard let index else { return }
    let changed: ([String]) -> Void = { [weak self] paths in
      MainActor.assumeIsolated {
        self?.changedFolders.formUnion(paths)
        self?.syncChanged()
      }
    }
    Task {
      do {
        folders = try await index.folders()
        let watched = folders.filter(\.watched).map(\.path)
        watcher = Watcher(folders: watched, changed: changed)
        if case .scope(.folder(let path)) = place, !folders.contains(where: { $0.path == path }) { place = .scope(.all) }
        if sync, !watched.isEmpty {
          changedFolders.formUnion(watched)
          syncChanged()
        }
      } catch { self.error = error.localizedDescription }
    }
  }
  private func syncChanged() {
    guard !busy, !clearing else { return }
    // A folder may have been dropped while its change was waiting.
    let paths = changedFolders.intersection(folders.map(\.path)).sorted()
    changedFolders = []
    if !paths.isEmpty { load(.sync(paths)) }
  }
  func diskMounted() { reloadFolders(sync: true) }
  func syncNow(_ paths: [String]? = nil) {
    changedFolders.formUnion(paths ?? folders.map(\.path))
    syncChanged()
  }
  func setWatched(_ path: String, _ watched: Bool) {
    guard let index else { return }
    Task {
      do {
        try await index.setWatched(path, watched)
        if !watched { changedFolders.remove(path) }
        reloadFolders()
        if watched { syncNow([path]) }
      } catch { self.error = error.localizedDescription }
    }
  }
  func untrack(_ path: String) {
    guard let index else { return }
    Task {
      do {
        changedFolders.remove(path)
        try await index.untrack(path)
        reloadFolders()
      } catch { self.error = error.localizedDescription }
    }
  }

  // MARK: Quick search shortcut

  func registerShortcut(_ id: String? = nil) {
    if let id {
      shortcut = id
      defaults.set(id, forKey: "shortcut")
    }
    hotKey = nil
    shortcutIssue = nil
    guard let choice = Shortcut.choices.first(where: { $0.id == shortcut }) else { return }
    hotKey = HotKey(choice) { [weak self] in
      MainActor.assumeIsolated { self?.showQuickSearch() }
    }
    if hotKey == nil { shortcutIssue = "Another app already uses \(choice.id). Choose a different shortcut." }
  }

  // MARK: Feedback

  func tell(_ text: String, undo: Bool = false) {
    let next = Notice(text: text, canUndo: undo, query: query)
    notice = next
    // A removed document is kept only as long as its Undo button is on screen.
    if !undo { removed = nil }
    announce(undo ? text + ". Undo is available." : text)
    noticeTask?.cancel()
    noticeTask = Task {
      try? await Task.sleep(for: .seconds(undo ? 8 : 2.5))
      if !Task.isCancelled, notice == next {
        notice = nil
        if undo { removed = nil }
      }
    }
  }
  private func announce(_ text: String) {
    AccessibilityNotification.Announcement(text).post()
  }
}

struct LinkDraft: Identifiable {
  let id = UUID()
  /// The bookmark opened for editing, or nil for a new one. It is removed if its address changes.
  var original: String?
  /// Another saved bookmark whose title and notes were merged into this draft, so saving may overwrite it.
  var replaces: String?
  var isNew: Bool { original == nil && replaces == nil }
  var address = "", title = "", notes = ""

  init() {}
  init(_ entry: Entry) {
    original = entry.id
    address = entry.url?.absoluteString ?? ""
    title = entry.title
    // Bookmarks store their notes followed by the address.
    notes = entry.text == address ? "" : String(entry.text.dropLast(address.count)).trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
