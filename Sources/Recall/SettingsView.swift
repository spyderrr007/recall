import SwiftUI

struct SettingsView: View {
  @Bindable var store: Library

  var body: some View {
    TabView {
      Form {
        Section {
          Picker("Quick search shortcut", selection: Binding(get: { store.shortcut }, set: { store.registerShortcut($0) })) {
            ForEach(Shortcut.choices) { Text($0.id).tag($0.id) }
            Text("Off").tag(Shortcut.off)
          }
          if let issue = store.shortcutIssue { Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
          Toggle("Show Recall in the menu bar", isOn: $store.menuBar)
        } footer: {
          Text("The shortcut works in every app while Recall is open, even with its window closed.").foregroundStyle(.secondary)
        }
        Section {
          Toggle("Smart search", isOn: $store.smart).disabled(!store.results.smart)
        } footer: {
          Text(
            store.results.smart
              ? "Also finds related English passages with Apple’s on-device language model."
              : "Apple’s English language model is unavailable on this Mac. Keyword search is active."
          ).foregroundStyle(.secondary)
        }
      }.formStyle(.grouped).tabItem { Label("General", systemImage: "gearshape") }

      Form {
        Section {
          if store.folders.isEmpty { Text("Folders you add to Recall appear here.").foregroundStyle(.secondary) }
          ForEach(store.folders) { folder in
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                Text(folder.name)
                Text(folder.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
              }
              Spacer()
              Toggle("Keep in sync", isOn: Binding(get: { folder.watched }, set: { store.setWatched(folder.path, $0) }))
                .toggleStyle(.switch).controlSize(.small)
              Button { store.untrack(folder.path) } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless).help("Stop tracking this folder. Its indexed files stay.")
                .accessibilityLabel("Stop tracking \(folder.name)")
            }
          }
        } footer: {
          Text(
            "A synced folder is checked when Recall opens and whenever its files change. New and changed files are indexed. Text from deleted files stays until you remove it."
          ).foregroundStyle(.secondary)
        }
      }.formStyle(.grouped).tabItem { Label("Folders", systemImage: "folder") }

      Form {
        Section {
          LabeledContent("Index") { Button("Show in Finder") { store.showIndex() } }
          LabeledContent("Indexed items", value: store.results.total.formatted())
          Button("Clear Local Index…", role: .destructive) {
            store.showWindow()
            store.showClear = true
          }.disabled(store.busy || store.phase != .ready)
        } footer: {
          Text(
            "Recall stores extracted text, paths, links and notes in one database on this Mac. It is not encrypted by Recall and may be part of your backups."
          ).foregroundStyle(.secondary)
        }
      }.formStyle(.grouped).tabItem { Label("Privacy", systemImage: "lock") }
    }.frame(width: 520, height: 360)
  }
}
