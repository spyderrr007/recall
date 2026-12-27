import AppKit
import QuickLookThumbnailing
import SwiftUI

let ink = Color(nsColor: NSColor(name: nil) { appearance in
  appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    ? NSColor(red: 0.62, green: 0.64, blue: 1, alpha: 1)
    : NSColor(red: 0.26, green: 0.29, blue: 0.76, alpha: 1)
})
let kinds = ["Notes", "Code", "PDFs", "Images", "Links"]

func symbol(_ kind: String) -> String {
  [
    "Notes": "doc.text", "Code": "chevron.left.forwardslash.chevron.right", "PDFs": "doc.richtext",
    "Images": "photo", "Links": "link",
  ][kind] ?? "doc"
}
func hue(_ kind: String) -> Color {
  ["Notes": .blue, "Code": .purple, "PDFs": .red, "Images": .orange, "Links": .teal][kind] ?? ink
}

/// The app's three movements. All of them vanish when Reduce Motion is on.
enum Motion {
  static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
  /// Selection and other direct responses to input.
  static var quick: Animation? { reduced ? nil : .snappy(duration: 0.22) }
  /// Content arriving or leaving.
  static var gentle: Animation? { reduced ? nil : .smooth(duration: 0.32) }
  /// Moments worth noticing: the welcome screen, a drop target, a message.
  static var lively: Animation? { reduced ? nil : .spring(response: 0.42, dampingFraction: 0.72) }
}

struct Badge: View {
  let kind: String
  var size: CGFloat = 34
  var body: some View {
    Image(systemName: symbol(kind)).font(.system(size: size * 0.44, weight: .medium))
      .foregroundStyle(hue(kind)).frame(width: size, height: size)
      .background(hue(kind).opacity(0.12), in: RoundedRectangle(cornerRadius: size * 0.26))
      .accessibilityHidden(true)
  }
}

/// A picture of the file itself for images and PDFs, and its kind's symbol for everything else.
struct Thumbnail: View {
  let id: String
  let kind: String
  /// The file's date, so a changed file gets a new picture.
  let date: Date
  var size: CGFloat = 34
  @State private var image: NSImage?
  private static let cache = NSCache<NSString, NSImage>()

  var body: some View {
    ZStack {
      if let image {
        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
          .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.2))
          .overlay(RoundedRectangle(cornerRadius: size * 0.2).stroke(.primary.opacity(0.12)))
          .transition(.opacity)
      } else {
        Badge(kind: kind, size: size)
      }
    }
    .accessibilityHidden(true)
    .task(id: key) { await load() }
  }
  private var key: String { "\(date.timeIntervalSince1970) \(Int(size)) \(id)" }
  private func load() async {
    image = Self.cache.object(forKey: key as NSString)
    guard image == nil, kind == "Images" || kind == "PDFs", let url = Entry.url(for: id), url.isFileURL else { return }
    let request = QLThumbnailGenerator.Request(
      fileAt: url, size: CGSize(width: size * 1.6, height: size * 1.6), scale: 2, representationTypes: .thumbnail)
    guard let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage,
      !Task.isCancelled
    else { return }
    Self.cache.setObject(made, forKey: key as NSString)
    withAnimation(Motion.gentle) { image = made }
  }
}

/// Marks search terms inside a line of text.
func highlighted(_ value: String, _ terms: [String]) -> Text {
  guard !terms.isEmpty else { return Text(verbatim: value) }
  var text = AttributedString(value)
  for match in Results.highlights(in: value, terms: terms) {
    if let range = Range(match, in: text) {
      text[range].backgroundColor = Color.yellow.opacity(0.38)
      text[range].foregroundColor = Color.primary
    }
  }
  return Text(text)
}

/// True while an input method is composing, for example Japanese. Arrow keys and Escape belong to it then.
@MainActor private var isComposing: Bool {
  NSApp.windows.contains { ($0.firstResponder as? NSTextView)?.hasMarkedText() == true }
}
extension View {
  /// Moves through results with the arrow keys and clears with Escape while the text field keeps focus.
  func searchKeys(move: @escaping @MainActor (Int) -> Void, clear: @escaping @MainActor () -> Void) -> some View {
    func key(_ action: () -> Void) -> KeyPress.Result {
      if isComposing { return .ignored }
      action()
      return .handled
    }
    return onKeyPress(.downArrow) { key { move(1) } }
      .onKeyPress(.upArrow) { key { move(-1) } }
      .onKeyPress(.escape) { key(clear) }
  }
  /// A focused text field accepts dropped files itself and types their paths. This lets the window index them.
  func leavesFileDropsToWindow(_ focused: Bool) -> some View {
    onChange(of: focused, initial: true) {
      DispatchQueue.main.async {
        for case let editor as NSTextView in NSApp.windows.map(\.firstResponder) where editor.isFieldEditor {
          editor.unregisterDraggedTypes()
        }
      }
    }
  }
}

struct Keycap: View {
  let text: String
  init(_ text: String) { self.text = text }
  var body: some View {
    Text(text).font(.caption.weight(.medium)).foregroundStyle(.secondary)
      .padding(.vertical, 2).padding(.horizontal, 5)
      .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
  }
}

struct EmptyState<Actions: View>: View {
  let symbol: String, title: String, detail: String
  @ViewBuilder var actions: Actions
  @State private var shown = Motion.reduced
  var body: some View {
    VStack(spacing: 12) {
      Image(systemName: symbol).font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
        .scaleEffect(shown ? 1 : 0.8)
      Text(title).font(.title2.bold())
      Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
      HStack { actions }.padding(.top, 4)
    }
    .opacity(shown ? 1 : 0).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    .onAppear { withAnimation(Motion.lively) { shown = true } }
  }
}
