import SwiftUI

struct AskView: View {
  let store: Library
  @Bindable var conversation: Conversation
  let inset: Bool
  @FocusState private var focused: Bool

  var body: some View {
    VStack(spacing: 0) {
      HeaderBar(inset: inset) {
        Label("Ask Your Library", systemImage: "sparkles").font(.headline)
        Spacer()
        if !conversation.exchanges.isEmpty {
          Button("Clear") { conversation.clear() }.help("Remove these questions and answers")
        }
      }
      Divider()
      if conversation.exchanges.isEmpty {
        EmptyState(
          symbol: "sparkles", title: "Ask about your documents",
          detail: Assistant.issue
            ?? "Answers come from Apple’s on-device model and cite the documents they use. Nothing leaves this Mac."
        ) {}
      } else {
        ScrollViewReader { reader in
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
              ForEach(conversation.exchanges) { exchange in
                ExchangeView(store: store, exchange: exchange).id(exchange.id)
                  .transition(.opacity.combined(with: .offset(y: Motion.reduced ? 0 : 14)))
              }
            }.padding(22).frame(maxWidth: 760).frame(maxWidth: .infinity)
          }
          // Keeps the question and the best source in view, and leaves the reader alone while an answer grows.
          .onChange(of: conversation.exchanges.last.map { "\($0.id) \($0.sources.count)" }) {
            guard let last = conversation.exchanges.last else { return }
            withAnimation(Motion.gentle) { reader.scrollTo(last.id, anchor: .top) }
          }
        }
        .animation(Motion.gentle, value: conversation.exchanges.map(\.id))
      }
      HStack(spacing: 10) {
        TextField("Ask a question about your documents", text: $conversation.draft, axis: .vertical)
          .lineLimit(1...4).textFieldStyle(.plain).font(.system(size: 15)).focused($focused)
          .onSubmit { conversation.ask(store.index) }
        if conversation.busy {
          Button { conversation.stop() } label: { Image(systemName: "stop.circle.fill").font(.title2) }
            .buttonStyle(.plain).foregroundStyle(ink).accessibilityLabel("Stop").help("Stop")
        } else {
          Button { conversation.ask(store.index) } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
            .buttonStyle(.plain).foregroundStyle(ink).accessibilityLabel("Ask").help("Ask (Return)").keyboardShortcut(.return)
            .disabled(conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
      .padding(.horizontal, 14).padding(.vertical, 11)
      .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(focused ? ink.opacity(0.7) : .secondary.opacity(0.25)))
      .animation(Motion.quick, value: focused)
      .frame(maxWidth: 760).padding(.horizontal, 22).padding(.vertical, 14)
    }
    .onAppear { focused = true }
    .leavesFileDropsToWindow(focused)
  }
}

private struct ExchangeView: View {
  let store: Library
  let exchange: Exchange

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(exchange.question).font(.body.weight(.medium)).textSelection(.enabled)
        .padding(.horizontal, 14).padding(.vertical, 9).background(ink.opacity(0.13), in: RoundedRectangle(cornerRadius: 13))
        .frame(maxWidth: .infinity, alignment: .trailing)
      if !exchange.answer.isEmpty {
        Text(Assistant.cited(exchange.answer, sources: exchange.sources))
          .lineSpacing(4).textSelection(.enabled)
          .environment(\.openURL, OpenURLAction { url in
            if url.scheme == Assistant.linkScheme, let number = Int(url.absoluteString.split(separator: ":").last ?? ""),
              let source = exchange.sources.first(where: { $0.number == number })
            { store.reveal(source.document) }
            return .handled
          })
          .contentTransition(.opacity).animation(Motion.gentle, value: exchange.answer)
      } else if exchange.stage != .done {
        Thinking(text: exchange.stage == .searching ? "Searching your library" : "Reading \(exchange.sources.count) passages")
      }
      if let issue = exchange.issue {
        Label(issue, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
      }
      if !exchange.sources.isEmpty {
        VStack(alignment: .leading, spacing: 7) {
          Text(exchange.answer.isEmpty ? "Matching passages" : "Sources").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
          ForEach(exchange.sources) { source in SourceCard(store: store, source: source) }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading).animation(Motion.gentle, value: exchange.stage)
  }
}

private struct Thinking: View {
  let text: String
  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "sparkles").foregroundStyle(ink).symbolEffect(.pulse, options: .repeating, isActive: !Motion.reduced)
      Text(text).foregroundStyle(.secondary)
    }
  }
}

private struct SourceCard: View {
  let store: Library
  let source: Source
  @State private var shown = Motion.reduced
  @State private var hovering = false

  var body: some View {
    Button { store.reveal(source.document) } label: {
      HStack(alignment: .top, spacing: 10) {
        Text("\(source.number)").font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(ink)
          .frame(width: 20, height: 20).background(ink.opacity(0.13), in: Circle())
        VStack(alignment: .leading, spacing: 3) {
          Label(source.title, systemImage: symbol(source.kind)).font(.callout.weight(.semibold)).lineLimit(1)
          Text(source.excerpt.split(whereSeparator: \.isWhitespace).joined(separator: " "))
            .font(.callout).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.leading)
        }
        Spacer(minLength: 0)
      }
      .padding(11)
      .background(.primary.opacity(hovering ? 0.07 : 0.035), in: RoundedRectangle(cornerRadius: 11))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain).onHover { hovering = $0 }.help("Show in Recall")
    .opacity(shown ? 1 : 0).offset(y: shown ? 0 : 10)
    .onAppear { withAnimation(Motion.gentle?.delay(Double(source.number) * 0.05)) { shown = true } }
  }
}
