import AppKit
import SwiftUI

@main
struct RecallApp: App {
  @StateObject private var library = Library()
  var body: some Scene {
    Window("Recall", id: "recall") {
      LibraryView(store: library)
        .frame(minWidth: 880, minHeight: 552)
        .onAppear {
          NSApp.setActivationPolicy(.regular)
          NSApp.activate(ignoringOtherApps: true)
        }
    }
    .defaultSize(width: 1070, height: 688)
    .windowStyle(.hiddenTitleBar)
    .commands {
      CommandGroup(replacing: .newItem) {
        Button("Add files or folder…") { library.choose() }.keyboardShortcut("o").disabled(
          library.busy)
        Button("Save a link…") { library.showLink = true }.keyboardShortcut("l").disabled(
          library.busy)
      }
    }
  }
}

@MainActor
final class Library: ObservableObject {
  @Published var results = Results()
  @Published var selected: String?
  @Published var current: Entry?
  @Published var busy = false
  @Published var report: ImportReport?
  @Published var showReport = false
  @Published var showLink = false
  @Published var showClear = false
  @Published var message = "Ready"
  @Published var query = "" { didSet { refresh() } }
  @Published var group = "All" { didSet { refresh() } }
  @Published var smart = true { didSet { refresh() } }
  @Published var error: String?
  private var index: Search?
  private var searchTask: Task<Void, Never>?
  var task: Task<Void, Never>?
  init() {
    do {
      let fm = FileManager.default
      let folder = try fm.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
      ).appendingPathComponent("RecallLocal", isDirectory: true)
      try fm.createDirectory(
        at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let file = folder.appendingPathComponent("index.sqlite")
      index = try Search(path: file.path)
      try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
      refresh()
    } catch { self.error = error.localizedDescription }
  }
  func refresh(prefer: String? = nil) {
    guard let index else { return }
    searchTask?.cancel()
    searchTask = Task {
      do {
        try await Task.sleep(for: .milliseconds(115))
        let hits = try await index.find(query, filter: group, smart: smart)
        try Task.checkCancellation()
        results = hits
        let id = prefer ?? selected
        select(hits.hits.first { $0.id == id }?.id ?? hits.hits.first?.id)
      } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
  }
  func select(_ id: String?) {
    selected = id
    guard let id, let index else {
      current = nil
      return
    }
    if current?.id != id { current = nil }
    Task {
      do {
        let item = try await index.get(id)
        if selected == id { current = item }
      } catch { self.error = error.localizedDescription }
    }
  }
  func move(_ step: Int) {
    let hits = results.hits
    guard let at = hits.firstIndex(where: { $0.id == selected }) else { return }
    select(hits[min(max(0, at + step), hits.count - 1)].id)
  }
  func choose() {
    guard !busy else { return }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = true
    panel.allowsMultipleSelection = true
    panel.prompt = "Index locally"
    panel.message =
      "Choose up to 500 files or a small folder. Recall stores extracted text on this Mac until you remove it. Avoid folders containing sensitive data."
    if panel.runModal() == .OK { load(.selection(panel.urls)) }
  }
  func load(_ source: ImportSource) {
    guard let index, !busy else { return }
    busy = true
    report = nil
    message = "Reading files…"
    task = Task {
      defer {
        busy = false
        task = nil
        refresh()
      }
      do {
        let result = try await index.importFiles(source) { current, total in
          self.message = "Indexing \(current) of \(total)"
        }
        report = result
        message = result.summary
        if !result.indexed.isEmpty {
          query = ""
          group = "All"
        }
      } catch is CancellationError { message = "Stopped" } catch {
        self.error = error.localizedDescription
        message = "Import stopped"
      }
    }
  }
  func add(_ entries: [Entry]) {
    guard let index, !busy else { return }
    busy = true
    Task {
      defer {
        busy = false
        refresh(prefer: entries.first?.id)
      }
      do {
        for entry in entries { try await index.put(entry) }
        report = nil
        query = ""
        group = "All"
        message = "Saved locally"
      } catch { self.error = error.localizedDescription }
    }
  }
  func pin(_ id: String) {
    Task {
      do {
        try await index?.toggle(id)
        refresh()
      } catch { self.error = error.localizedDescription }
    }
  }
  func forget(_ id: String?) {
    guard !busy else { return }
    Task {
      do {
        if let id {
          try await index?.remove(id)
        } else {
          try await index?.clear()
          group = "All"
          query = ""
        }
        current = nil
        report = nil
        message = "Removed from Recall"
        refresh()
      } catch { self.error = error.localizedDescription }
    }
  }
  func openSource() {
    guard let url = current?.url else { return }
    if url.isFileURL {
      if !FileManager.default.fileExists(atPath: url.path) {
        error = "The original file is unavailable. The indexed copy is still here."
        return
      }
      NSWorkspace.shared.activateFileViewerSelecting([url])
    } else {
      NSWorkspace.shared.open(url)
    }
  }
  func copy() {
    guard let current else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(current.text, forType: .string)
    message = "Copied to clipboard"
  }
}
