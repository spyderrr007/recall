import AppKit
import SwiftUI

private let ink = Color(red: 0.25, green: 0.30, blue: 0.76)
private let categories = ["All", "Pinned", "Notes", "Code", "PDFs", "Images", "Links"]
private func symbol(_ kind: String) -> String {
  [
    "All": "square.grid.2x2", "Pinned": "pin", "Notes": "doc.text",
    "Code": "chevron.left.forwardslash.chevron.right", "PDFs": "doc.richtext", "Images": "photo",
    "Links": "link",
  ][kind] ?? "doc"
}
private func kindColor(_ kind: String) -> Color {
  ["Notes": .blue, "Code": .indigo, "PDFs": .red, "Images": .orange, "Links": .teal][kind] ?? ink
}
private struct Badge: View {
  let kind: String
  var body: some View {
    Image(systemName: symbol(kind)).font(.system(size: 14, weight: .medium)).foregroundStyle(
      kindColor(kind)
    )
    .frame(width: 31, height: 31).background(
      kindColor(kind).opacity(0.105), in: RoundedRectangle(cornerRadius: 8))
  }
}
struct LibraryView: View {
  @ObservedObject var store: Library
  @FocusState var focused: Bool
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Image(systemName: "square.stack.3d.up.fill").foregroundStyle(ink).font(.title2)
        Text("Recall").font(.system(size: 19, weight: .bold, design: .rounded))
        Spacer()
        if store.busy { ProgressView().controlSize(.small) }
        Button {
          store.showLink = true
        } label: {
          Label("Save link", systemImage: "link.badge.plus")
        }
        .disabled(store.busy)
        Button {
          store.choose()
        } label: {
          Label("Add files", systemImage: "plus")
        }
        .buttonStyle(.borderedProminent).tint(ink).disabled(store.busy)
        Menu {
          Button("Refresh indexed files") { store.load(.refresh) }.disabled(
            store.busy || store.results.total == 0)
          Button("Load examples") { store.add(Entry.samples) }.disabled(store.busy)
          Divider()
          Button("Clear local index…", role: .destructive) { store.showClear = true }.disabled(
            store.busy || store.results.total == 0)
        } label: {
          Image(systemName: "ellipsis.circle")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Manage local index")
      }.padding(.leading, 86).padding(.trailing, 22).frame(height: 50).background(.bar)
      Divider()
      VStack(alignment: .leading, spacing: 14) {
        HStack(spacing: 12) {
          Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.title3)
          TextField("Search your notes, code, PDFs and screenshots", text: $store.query)
            .font(.system(size: 17)).textFieldStyle(.plain).focused($focused)
            .onSubmit { store.openSource() }
            .onKeyPress(.downArrow) {
              store.move(1)
              return .handled
            }
            .onKeyPress(.upArrow) {
              store.move(-1)
              return .handled
            }
            .onKeyPress(.escape) {
              store.query = ""
              return .handled
            }
          if !store.query.isEmpty {
            Button {
              store.query = ""
              focused = true
            } label: {
              Image(systemName: "xmark.circle.fill")
            }.buttonStyle(.plain)
          }
          Button("⌘ K") { focused = true }.keyboardShortcut("k").buttonStyle(.plain)
            .foregroundStyle(.secondary).padding(5).background(
              .quaternary, in: RoundedRectangle(cornerRadius: 5))
        }.padding(.horizontal, 15).frame(height: 49)
          .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
          .overlay(
            RoundedRectangle(cornerRadius: 12).stroke(
              focused ? ink.opacity(0.58) : Color.secondary.opacity(0.25)))
        HStack(spacing: 5) {
          ForEach(categories, id: \.self) { kind in
            Button {
              store.group = kind
            } label: {
              HStack(spacing: 5) {
                Image(systemName: symbol(kind))
                Text(kind)
              }
              .font(.system(size: 12, weight: .medium)).padding(.horizontal, 9).frame(height: 26)
              .foregroundStyle(store.group == kind ? Color.white : Color.secondary)
              .background(store.group == kind ? ink : Color.clear, in: Capsule()).contentShape(
                Rectangle())
            }.buttonStyle(.plain)
          }
          Spacer()
          Toggle("Smart search", isOn: $store.smart).toggleStyle(.switch).controlSize(.small).tint(
            ink
          )
          .disabled(!store.results.smart).help(
            store.results.smart
              ? "Include related English passages using the on-device language model."
              : "The English model is unavailable. Keyword search is active.")
        }
      }.padding(.horizontal, 22).padding(.vertical, 17)
      Divider()
      if store.results.total == 0 {
        welcome
      } else if store.results.hits.isEmpty {
        VStack(spacing: 14) {
          Image(systemName: "text.magnifyingglass").font(.system(size: 36)).foregroundStyle(
            .secondary)
          Text("No matches here").font(.title2.bold())
          Text("Try a shorter phrase or search all categories.").foregroundStyle(.secondary)
          Button("Show everything") {
            store.query = ""
            store.group = "All"
            focused = true
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        HStack(spacing: 0) {
          results.frame(minWidth: 320, idealWidth: 385, maxWidth: 435)
          Divider()
          Preview(store: store).frame(minWidth: 435, maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      Divider()
      HStack(spacing: 10) {
        Image(systemName: "internaldrive").foregroundStyle(.secondary)
        Text("On this Mac  ·  \(store.results.total) indexed")
        Spacer()
        Text(store.message).lineLimit(1)
        if store.report != nil {
          Button("Import details") { store.showReport = true }.buttonStyle(.link)
        }
        if store.busy, store.task != nil { Button("Stop") { store.task?.cancel() } }
      }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 20).frame(height: 30)
        .background(.bar)
    }.background(Color(nsColor: .windowBackgroundColor))
      .onAppear { focused = true }
      .sheet(isPresented: $store.showLink) { LinkSheet(store: store) }
      .sheet(isPresented: $store.showReport) {
        if let report = store.report {
          ImportDetails(report: report) {
            store.showReport = false
            store.load(.retry(report))
          }
        }
      }
      .alert(
        "Recall",
        isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })
      ) {
        Button("OK") { store.error = nil }
      } message: {
        Text(store.error ?? "")
      }
      .alert("Clear the local index?", isPresented: $store.showClear) {
        Button("Cancel", role: .cancel) {}
        Button("Clear index", role: .destructive) { store.forget(nil) }
      } message: {
        Text(
          "This removes all saved links, pins and indexed text from Recall. Your original files stay in place."
        )
      }
  }
  private var welcome: some View {
    VStack(spacing: 16) {
      Image(systemName: "square.stack.3d.up.fill").font(.system(size: 44)).foregroundStyle(ink)
      Text("Find it again.").font(.system(size: 30, weight: .bold, design: .rounded))
      Text(
        "Add a folder of notes, a PDF or a screenshot.\nRecall keeps a searchable copy of the text on this Mac."
      )
      .multilineTextAlignment(.center).lineSpacing(4).font(.body).foregroundStyle(.secondary)
      HStack(spacing: 12) {
        Button("Try six examples") { store.add(Entry.samples) }
        Button("Choose files or a folder…") { store.choose() }.buttonStyle(.borderedProminent).tint(
          ink)
      }.controlSize(.large).disabled(store.busy).padding(.top, 5)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }
  private var results: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text(store.query.isEmpty ? "LIBRARY" : "MATCHES").font(.system(size: 11, weight: .semibold))
          .tracking(1.1)
        Spacer()
        Text(String(store.results.hits.count)).monospacedDigit()
      }.foregroundStyle(.secondary).padding(.horizontal, 21).frame(height: 40)
      ScrollViewReader { reader in
        ScrollView {
          LazyVStack(spacing: 4) {
            ForEach(store.results.hits) { item in
              Button {
                store.select(item.id)
              } label: {
                HStack(alignment: .top, spacing: 10) {
                  Badge(kind: item.kind)
                  VStack(alignment: .leading, spacing: 5) {
                    HStack {
                      Text(item.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        .truncationMode(.middle)
                      Spacer()
                      if item.pinned {
                        Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary)
                      }
                    }
                    Text(item.snippet).font(.system(size: 12)).foregroundStyle(.secondary)
                      .lineLimit(2).multilineTextAlignment(.leading).lineSpacing(2)
                    HStack {
                      Text(item.id.hasPrefix("example:") ? "Example" : item.kind)
                      if item.concept {
                        Label("Related", systemImage: "sparkles").foregroundStyle(.indigo)
                      }
                      Spacer()
                      Text(item.date, style: .date)
                    }.font(.caption).foregroundStyle(.secondary)
                  }
                }.padding(12).background(
                  store.selected == item.id ? ink.opacity(0.12) : Color.clear,
                  in: RoundedRectangle(cornerRadius: 11)
                ).contentShape(Rectangle())
              }.buttonStyle(.plain).id(item.id)
            }
          }.padding(.horizontal, 9).padding(.bottom, 12)
        }.onChange(of: store.selected) { _, id in if let id { reader.scrollTo(id) } }
      }
    }
  }
}

private struct ImportDetails: View {
  let report: ImportReport
  let retry: () -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Import details").font(.title2.bold())
      Text(report.summary).foregroundStyle(.secondary)
      List {
        if !report.failed.isEmpty {
          Section("Failed") {
            ForEach(report.failed.keys.sorted(by: { $0.path < $1.path }), id: \.self) { url in
              row(url, reason: report.failed[url])
            }
          }
        }
        if !report.skipped.isEmpty {
          Section("Skipped") {
            ForEach(report.skipped.keys.sorted(by: { $0.path < $1.path }), id: \.self) { url in
              row(url, reason: report.skipped[url])
            }
          }
        }
        if !report.indexed.isEmpty {
          Section("Indexed") {
            ForEach(report.indexed, id: \.self) { url in row(url) }
          }
        }
      }.listStyle(.inset)
      HStack {
        if !report.failed.isEmpty {
          Button("Retry failed (\(report.failed.count))", action: retry)
        }
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }.padding(22).frame(width: 570, height: 440)
      .onExitCommand { dismiss() }
  }

  private func row(_ url: URL, reason: String? = nil) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(url.lastPathComponent).fontWeight(.medium)
      Text(url.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary)
        .lineLimit(1).truncationMode(.middle).help(url.path)
      if let reason { Text(reason).fixedSize(horizontal: false, vertical: true) }
    }.padding(.vertical, 5).textSelection(.enabled)
  }
}

private struct Preview: View {
  @ObservedObject var store: Library
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      if let item = store.current {
        HStack(spacing: 10) {
          Badge(kind: item.kind)
          Text(item.kind).fontWeight(.medium)
          Text("·").foregroundStyle(.tertiary)
          Text(item.location).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
          Spacer()
          let pinned = store.results.hits.first { $0.id == item.id }?.pinned == true
          Button {
            store.pin(item.id)
          } label: {
            Image(systemName: pinned ? "pin.fill" : "pin")
          }.help(pinned ? "Unpin" : "Pin")
          Button {
            store.copy()
          } label: {
            Image(systemName: "doc.on.doc")
          }.help("Copy indexed text")
        }.buttonStyle(.borderless)
        Text(item.title).font(.system(size: 23, weight: .semibold)).lineLimit(2).textSelection(
          .enabled)
        if let match = store.results.hits.first(where: { $0.id == item.id }), !store.query.isEmpty {
          Text(match.snippet).font(.callout).lineLimit(4).foregroundStyle(.primary).padding(12)
            .frame(maxWidth: .infinity, alignment: .leading).background(
              ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 9)
            ).textSelection(.enabled)
        }
        Divider()
        ScrollView {
          Text(verbatim: item.text).font(
            item.kind == "Code" ? .system(size: 13, design: .monospaced) : .system(size: 15)
          )
          .lineSpacing(6).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }.id(item.id)
        Divider()
        HStack {
          Button("Remove from Recall") { store.forget(item.id) }.buttonStyle(.borderless)
            .foregroundStyle(.secondary).disabled(store.busy)
          Spacer()
          if !item.isSample {
            Button {
              store.openSource()
            } label: {
              Label(item.isLink ? "Open link" : "Show in Finder", systemImage: "arrow.up.right")
            }.help(item.url?.absoluteString ?? "")
          }
        }
      }
    }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(Color(nsColor: .textBackgroundColor))
  }
}

private final class LinkDraft: ObservableObject {
  @Published var address = ""
  @Published var title = ""
  @Published var notes = ""
  @Published var issue = ""
}
private struct LinkSheet: View {
  @ObservedObject var store: Library
  @StateObject private var draft = LinkDraft()
  @Environment(\.dismiss) var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Save a link").font(.title2.bold())
      Text("Search the title, URL and your notes. Recall won’t fetch the page.").foregroundStyle(
        .secondary)
      TextField("https://…", text: $draft.address)
      TextField("Title", text: $draft.title)
      TextField("What do you want to remember?", text: $draft.notes, axis: .vertical).lineLimit(
        3...6)
      if !draft.issue.isEmpty { Text(draft.issue).foregroundStyle(.red) }
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Save link") {
          do {
            store.add([try Entry.bookmark(draft.address, title: draft.title, notes: draft.notes)])
            dismiss()
          } catch { draft.issue = error.localizedDescription }
        }.keyboardShortcut(.defaultAction)
      }
    }.padding(25).frame(width: 450).textFieldStyle(.roundedBorder)
  }
}
