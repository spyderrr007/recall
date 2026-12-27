import AppKit
import SwiftUI

@main
struct RecallApp: App {
  @NSApplicationDelegateAdaptor private var delegate: AppDelegate
  private let library = Library.shared

  var body: some Scene {
    Window("Recall", id: "recall") {
      LibraryView(store: library).frame(minWidth: 940, minHeight: 560).tint(ink)
    }
    .defaultSize(width: 1180, height: 740)
    .windowStyle(.hiddenTitleBar)
    .commands { RecallCommands(store: library) }

    Settings { SettingsView(store: library).tint(ink) }
  }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private lazy var quickPanel = QuickPanel(store: .shared)
  private var menuBarItem: NSStatusItem?

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
    let library = Library.shared
    library.showQuickSearch = { [weak self] in self?.quickPanel.toggle() }
    library.registerShortcut()
    library.prepareRecognition()
    addMenuBarItem(library)
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { _ in
      MainActor.assumeIsolated { library.diskMounted() }
    }
  }
  // SwiftUI's MenuBarExtra redraws its icon for every display whenever any window updates. That took a third
  // of the main thread while browsing results, so this is a plain status item.
  private func addMenuBarItem(_ library: Library) {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = NSImage(systemSymbolName: "square.stack.3d.up.fill", accessibilityDescription: "Recall")
    let menu = NSMenu()
    menu.addItem(withTitle: "Quick Search", action: #selector(quickSearch), keyEquivalent: "").target = self
    menu.addItem(withTitle: "Open Recall", action: #selector(openWindow), keyEquivalent: "").target = self
    menu.addItem(.separator())
    menu.addItem(withTitle: "Sync Folders Now", action: #selector(syncFolders), keyEquivalent: "").target = self
    menu.addItem(.separator())
    menu.addItem(withTitle: "Quit Recall", action: #selector(NSApplication.terminate), keyEquivalent: "")
    item.menu = menu
    menuBarItem = item
    item.isVisible = library.menuBar
    library.menuBarChanged = { item.isVisible = $0 }
  }
  @objc private func quickSearch() { Library.shared.showQuickSearch() }
  @objc private func openWindow() { Library.shared.showWindow() }
  @objc private func syncFolders() { Library.shared.syncNow() }

  // Quick search and folder sync keep working after the window closes.
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard Library.shared.importing else { return .terminateNow }
    let alert = NSAlert()
    alert.messageText = "Recall is still indexing files"
    alert.informativeText = "Files that are done stay in your library. Add the rest again later to finish."
    alert.addButton(withTitle: "Keep Indexing")
    alert.addButton(withTitle: "Quit Anyway")
    return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
  }
}

struct RecallCommands: Commands {
  let store: Library

  var body: some Commands {
    SidebarCommands()
    CommandGroup(replacing: .newItem) {
      Button("Add Files or Folder…") { store.choose() }.keyboardShortcut("o").disabled(store.importing)
      Button("Save a Link…") { store.newLink() }.keyboardShortcut("l")
      Divider()
      Button("Sync Folders Now") { store.syncNow() }.keyboardShortcut("r").disabled(store.busy || store.folders.isEmpty)
      Button("Check All Indexed Files") { store.load(.refresh) }.disabled(store.busy || store.results.total == 0)
    }
    CommandGroup(after: .textEditing) {
      Button("Search Library") { store.focusSearch() }.keyboardShortcut("k")
      Button("Find") { store.focusSearch() }.keyboardShortcut("f")
      Button("Next Match") { store.stepMatch(1) }.keyboardShortcut("g").disabled(store.matchCount == 0)
      Button("Previous Match") { store.stepMatch(-1) }.keyboardShortcut("g", modifiers: [.command, .shift])
        .disabled(store.matchCount == 0)
    }
    CommandGroup(before: .sidebar) {
      Button("Ask Your Library") { store.place = .ask }.keyboardShortcut("j")
      Button("All Items") { store.place = .scope(.all) }.keyboardShortcut("1")
      Button("Pinned") { store.place = .scope(.pinned) }.keyboardShortcut("2")
      ForEach(Array(kinds.enumerated()), id: \.element) { i, kind in
        Button(kind) { store.place = .scope(.kind(kind)) }.keyboardShortcut(KeyEquivalent(Character("\(i + 3)")))
      }
      Divider()
    }
    CommandMenu("Item") {
      // Ask shows no selected document, so there is nothing to act on.
      ItemActions(store: store, hit: store.place == .ask ? nil : store.selectedHit, shortcuts: true)
     }
  }
}

/// Everything a user can do with one document, for the menu bar, context menus and the preview.
struct ItemActions: View {
  let store: Library
  let hit: Hit?
  var shortcuts = false

  var body: some View {
    let id = hit?.id
    let link = id?.hasPrefix("link:") == true
    let sample = id?.hasPrefix("example:") == true
    Group {
      if link {
        Button("Open Link") { store.show(id) }.keyboardShortcut(shortcuts ? KeyboardShortcut(.return) : nil)
        Button("Edit Link…") { if let id { store.editLink(id) } }
      } else {
        Button("Open") { store.openOriginal(id) }.keyboardShortcut(shortcuts ? KeyboardShortcut(.return) : nil)
          .disabled(sample)
        Button("Show in Finder") { store.show(id) }
          .keyboardShortcut(shortcuts ? KeyboardShortcut("r", modifiers: [.command, .shift]) : nil).disabled(sample)
        Button("Quick Look") { store.preview(id) }.keyboardShortcut(shortcuts ? KeyboardShortcut("y") : nil)
          .disabled(sample)
      }
      Divider()
      Button(hit?.pinned == true ? "Unpin" : "Pin") { store.togglePin(id) }
        .keyboardShortcut(shortcuts ? KeyboardShortcut("d") : nil)
      Button("Copy Text") { store.copyText(id) }
        .keyboardShortcut(shortcuts ? KeyboardShortcut("c", modifiers: [.command, .shift]) : nil)
      Divider()
      Button("Remove from Recall", role: .destructive) { store.forget(id) }
    }.disabled(hit == nil)
  }
}
