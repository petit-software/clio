import SwiftUI
import ClioCore

/// The bubble beside search, on a saved meeting that has a transcript:
/// opens and closes the chat about it.
struct ChatToggle {
    let isOn: Bool
    let action: () -> Void
}

/// The bubble itself: a glass disc the size of search beside it.
struct ChatButton: View {
    let toggle: ChatToggle

    var body: some View {
        Button(action: toggle.action) {
            Glyph(icon: .chat, size: 20)
                .foregroundStyle(ToolbarInk.colour)
                .frame(width: 35, height: 35)
                // Open, it is held down: the fill the foot's controls have.
                .background(toggle.isOn ? BarFill.colour : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassDisc()
        .help(toggle.isOn ? "Close the chat" : "Ask about this meeting")
        .accessibilityLabel("Ask about this meeting")
    }
}

/// A chat about one saved meeting: what was asked and answered, and a field
/// to ask more, in a panel down the page's right side. The model is the
/// one that writes summaries; it is given the meeting with every question.
///
/// Kept by the coordinator, so it is still there when the page is come
/// back to — until Clio quits; nothing of it is written to the file.
struct MeetingChatPanel: View {
    let coordinator: AppCoordinator
    /// The meeting's start: what its chat is kept under.
    let meeting: Date
    /// Asks a question; the page saves what is pending first.
    let ask: (String) -> Void
    let close: () -> Void

    @State private var draft = ""
    @FocusState private var fieldFocused: Bool
    /// Whether the conversation runs on past the head, and past the field.
    @State private var hiddenAbove = false
    @State private var hiddenBelow = false
    @State private var viewport: CGFloat = 0
    @State private var content: CGRect = .zero
    @Environment(\.copyWithToast) private var copyWithToast

    /// How wide the panel is: the page beside it gives the room up.
    static let dockedWidth: CGFloat = 320
    /// How far the docked panel stands in from the window's edges, and the
    /// corner that leaves it: the window's own, less the inset.
    static let dockedInset: CGFloat = 8
    static let dockedRadius: CGFloat = 18
    private static let end = "chat.end"
    private static let scroll = "chat.scroll"

    /// What to ask, offered while nothing has been.
    static let suggestions = ["What was decided?", "What do I need to do?",
                              "Write the summary as a short email"]

    private var chat: MeetingChatState { coordinator.chat(for: meeting) }

    var body: some View {
        let chat = chat
        VStack(spacing: 0) {
            header(chat)
            // A line under the head only while something has scrolled up
            // under it, and one over the field only while there is more
            // below: with nothing passing them they were two rules
            // around an empty panel.
            Divider().opacity(!chat.turns.isEmpty && hiddenAbove ? 1 : 0)
            if chat.turns.isEmpty {
                empty
                // A sidebar is as tall as the page, whatever is in it.
                Spacer(minLength: 0)
            } else {
                conversation(chat)
            }
            Divider().opacity(!chat.turns.isEmpty && hiddenBelow ? 1 : 0)
            field(chat)
        }
        .modifier(Surface())
        .onAppear { fieldFocused = true }
        .onKeyPress(.escape) { close(); return .handled }
        .accessibilityElement(children: .contain)
    }

    /// What the chat is drawn on: a panel as tall as the window,
    /// `dockedInset` in from its top, right and bottom, its corners drawn
    /// about the window's own.
    private struct Surface: ViewModifier {
        func body(content: Content) -> some View {
            // The corners beside the window's own are tighter than the
            // two that face the page.
            let shape = UnevenRoundedRectangle(
                topLeadingRadius: MeetingChatPanel.dockedRadius,
                bottomLeadingRadius: MeetingChatPanel.dockedRadius,
                bottomTrailingRadius: MeetingChatPanel.dockedRadius - 4,
                topTrailingRadius: MeetingChatPanel.dockedRadius - 4,
                style: .continuous)
            content
                .frame(width: MeetingChatPanel.dockedWidth)
                .frame(maxHeight: .infinity)
                // The window's own colour, a shade off it, and no
                // shadow. The text's colour is the window's in light
                // and darker than it in the dark, where the panel sat
                // in the window like a hole; and a shadow 8 points
                // from the window's edge is cut off by it, heavier
                // below the panel than beside it.
                .background(Color.primary.opacity(0.04), in: shape)
                .background(Color(nsColor: .windowBackgroundColor), in: shape)
                .clipShape(shape)
                .padding(.vertical, MeetingChatPanel.dockedInset)
                .padding(.trailing, MeetingChatPanel.dockedInset)
        }
    }

    private func header(_ chat: MeetingChatState) -> some View {
        HStack(spacing: 8) {
            Text("Ask about this meeting")
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
            if !chat.turns.isEmpty {
                Button("Clear") { coordinator.clearChat(meeting) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .help("Forget this conversation")
            }
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 23, height: 23)
                    .background(Color.primary.opacity(0.08), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Close the chat")
            .accessibilityLabel("Close the chat")
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(height: 48)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 8) {
            if coordinator.canSummarize {
                Text("Answered on this Mac, from the transcript, the notes and the summary.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 2)
                ForEach(Self.suggestions, id: \.self) { suggestion in
                    Button { ask(suggestion) } label: {
                        Text(suggestion)
                            .font(.system(size: 13))
                            .foregroundStyle(BarInk.colour)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(BarFill.colour, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Text("No model can answer. Choose one in Settings ▸ Model.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    private func conversation(_ chat: MeetingChatState) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(chat.turns) { turn in
                        switch turn.role {
                        case .user: question(turn.text)
                        case .model: answer(turn.text)
                        }
                    }
                    if chat.isAnswering {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Reading the meeting…")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    } else if let problem = chat.problem {
                        Text(problem)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Color.clear.frame(height: 1).id(Self.end)
                }
                .padding(16)
                .thinScrollers()
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.scroll)) } action: {
                    content = $0
                    edges()
                }
            }
            .coordinateSpace(.named(Self.scroll))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                viewport = $0
                edges()
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: chat) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.end, anchor: .bottom) }
            }
        }
    }

    /// Which ends of the conversation are out of sight, from where it is
    /// in the scroll view now.
    private func edges() {
        let above = content.minY < -1
        let below = content.maxY > viewport + 1
        if above != hiddenAbove { hiddenAbove = above }
        if below != hiddenBelow { hiddenBelow = below }
    }

    /// What was asked: on the right, in a bubble.
    private func question(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(BarInk.colour)
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(BarFill.colour, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 40)
    }

    /// What the model said: on the page itself, with Copy under it — a
    /// rewording is asked for to be pasted somewhere.
    private func answer(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Self.rendered(text))
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundStyle(BarInk.colour)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                if let copyWithToast { copyWithToast(text, "Answer") } else { TextInjector.copy(text) }
            } label: {
                HStack(spacing: 4) {
                    Glyph(icon: .copy, size: 13)
                    Text("Copy").font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Copy this answer")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// An answer's Markdown, as far as a line of text shows it: bold,
    /// italic, code and links; list marks as bullets; headings as bold
    /// lines. The line breaks are the answer's own.
    static func rendered(_ text: String) -> AttributedString {
        let lines = text.components(separatedBy: "\n").map { line -> String in
            let indent = line.prefix { $0 == " " || $0 == "\t" }
            var rest = line.dropFirst(indent.count)
            if rest.hasPrefix("#") {
                rest = rest.drop { $0 == "#" }.drop { $0 == " " }
                return rest.isEmpty ? "" : "**\(rest)**"
            }
            for (mark, bullet) in [("- [ ] ", "☐ "), ("- [x] ", "☑ "), ("- ", "• "), ("* ", "• ")]
            where rest.hasPrefix(mark) {
                return indent + bullet + rest.dropFirst(mark.count)
            }
            return line
        }
        let source = lines.joined(separator: "\n")
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)
    }

    private func field(_ chat: MeetingChatState) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask a question, or for a rewording", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(1...5)
                .focused($fieldFocused)
                .onSubmit(send)
                .padding(.vertical, 4)
            if chat.isAnswering {
                Button { coordinator.stopAnswering(meeting) } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(BarInk.colour)
                }
                .buttonStyle(.plain)
                .help("Stop")
                .accessibilityLabel("Stop")
            } else {
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(canSend ? BarInk.colour : Color.primary.opacity(0.2))
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .help("Ask")
                .accessibilityLabel("Ask")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !chat.isAnswering && coordinator.canSummarize
    }

    private func send() {
        guard canSend else { return }
        ask(draft)
        draft = ""
    }
}
