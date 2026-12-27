import SwiftUI

struct ImportDetails: View {
  let store: Library
  let report: ImportReport
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Import Details").font(.title2.bold())
      Text(report.summary).foregroundStyle(.secondary)
      List {
        section("Failed", report.failed)
        section("Missing from disk", report.missing) { _ in "Its indexed text is still in Recall." }
        section("Not reached", report.remaining) { _ in nil }
        section("Partly indexed", report.partial)
        section("Skipped", report.skipped)
        section("Indexed", report.indexed.filter { report.partial[$0] == nil }) { _ in nil }
      }.listStyle(.inset)
      HStack {
        if report.canRetry {
          Button(report.remaining.isEmpty ? "Retry Failed (\(report.failed.count))" : "Continue (\(report.failed.count + report.remaining.count))") {
            store.load(.retry(report))
          }.disabled(store.importing)
        }
        if !report.missing.isEmpty {
          Button("Remove Missing (\(report.missing.count))") {
            store.removeMissing(report.missing)
            dismiss()
          }.help("Remove their indexed text from Recall")
        }
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }
    .padding(22).frame(width: 580, height: 460).onExitCommand { dismiss() }
  }

  private func section(_ title: String, _ items: [URL: String]) -> some View {
    section(title, items.keys.sorted { $0.path < $1.path }) { items[$0] }
  }
  @ViewBuilder private func section(_ title: String, _ files: [URL], _ reason: @escaping (URL) -> String?) -> some View {
    if !files.isEmpty {
      Section("\(title) (\(files.count))") {
        ForEach(files, id: \.self) { url in
          VStack(alignment: .leading, spacing: 3) {
            Text(url.lastPathComponent).fontWeight(.medium)
            Text(url.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary)
              .lineLimit(1).truncationMode(.middle).help(url.path)
            if let reason = reason(url) { Text(reason).fixedSize(horizontal: false, vertical: true) }
          }.padding(.vertical, 4).textSelection(.enabled)
        }
      }
    }
  }
}

struct LinkSheet: View {
  let store: Library
  @State var draft: LinkDraft
  @State private var issue = ""
  @State private var saving = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(draft.isNew ? "Save a Link" : "Edit Link").font(.title2.bold())
      Text("Search finds the title, address and your notes. Recall does not fetch the page.").foregroundStyle(.secondary)
      TextField("https://…", text: $draft.address)
      TextField("Title", text: $draft.title)
      TextField("What do you want to remember?", text: $draft.notes, axis: .vertical).lineLimit(3...6)
      if !issue.isEmpty {
        Label(issue, systemImage: "info.circle").foregroundStyle(ink).transition(.opacity.combined(with: .move(edge: .top)))
      }
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(draft.isNew ? "Save Link" : "Update Link") { save() }
          .keyboardShortcut(.defaultAction).disabled(saving)
      }
    }
    .padding(25).frame(width: 460).textFieldStyle(.roundedBorder).animation(Motion.gentle, value: issue)
  }
  private func save() {
    saving = true
    Task {
      if let merged = await store.merged(draft) {
        draft = merged
        issue = "You already saved this address. Its notes are included above."
      } else {
        do {
          try await store.saveLink(draft)
          dismiss()
        } catch { issue = error.localizedDescription }
      }
      saving = false
    }
  }
}
