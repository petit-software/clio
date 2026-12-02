import SwiftUI
import ClioCore

/// A document's name and date, where the window's title would be: the
/// name edited in place; under it the date and, as a dropdown of its own,
/// who was invited. Drawn by hand because the window's own title cannot
/// take a menu when it is bridged from a hosting view — `toolbarTitleMenu`
/// showed nothing.
struct DocumentTitle: View {
    @Binding var title: String
    var isEditable = true
    let subtitle: String
    /// Nil leaves the chevron out — a dictation has no one invited.
    var attendees: [MeetingAttendee]?
    /// Who the call's own window showed on the call, where it was read.
    var joined: [MeetingAttendee] = []
    /// The room there is for it, where the page knows: past it the name and
    /// the date are cut short with an ellipsis. Nil, it takes what it needs.
    var maxWidth: CGFloat?

    var body: some View {
        CappedWidth(limit: maxWidth.map { max(60, $0 - 12) }) { lines }
            .padding(.leading, 12)
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 1) {
            // Ink, whatever the toolbar would make of it.
            Group {
                if isEditable {
                    TextField("Meeting", text: $title)
                        .textFieldStyle(.plain)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Text(title)
                        .lineLimit(1)
                }
            }
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Color.primary)
            DocumentSubtitle(subtitle: subtitle, attendees: attendees, joined: joined)
                .font(.system(size: 11))
        }
    }
}

/// Its content at the width it asks for, whatever the toolbar offers — the
/// toolbar offers too little, and clipped the date — but never wider than
/// `limit`: a document's name ran on over the chat beside the page, and
/// would have under the toolbar's buttons in a narrow window.
private struct CappedWidth: Layout {
    var limit: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let ideal = content.sizeThatFits(.unspecified)
        let width = min(ideal.width, limit ?? .infinity)
        let fitted = content.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: width, height: fitted.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
                       cache: inout ()) {
        subviews.first?.place(at: bounds.origin,
                              proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

/// The line under a document's name: when, and — as a dropdown of its own —
/// who was invited. In the toolbar under the title, and on an event's page
/// above its button. Secondary, at whatever size it is given.
struct DocumentSubtitle: View {
    /// Nil where there is only who was invited to show.
    let subtitle: String?
    /// Nil leaves the chevron out — a dictation has no one invited.
    var attendees: [MeetingAttendee]?
    /// Who was on the call, where its window was read: then the line
    /// counts them, and the menu lists them over those invited.
    var joined: [MeetingAttendee] = []
    var chevronSize: CGFloat = 8
    @Environment(\.copyWithToast) private var copyWithToast

    var body: some View {
        #if DEBUG
        // For CLIO_TOAST_SHOW: this line is in the toolbar, a long way from
        // where the window's environment is set — say whether it arrived.
        let _ = ProcessInfo.processInfo.environment["CLIO_TOAST_SHOW"].map { _ in
            FileHandle.standardError.write(Data(
                "[toast] participants menu can toast: \(copyWithToast != nil)\n".utf8))
        }
        #endif
        HStack(spacing: 5) {
            if let subtitle {
                Text(subtitle)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if let attendees, !attendees.isEmpty || !joined.isEmpty {
                if subtitle != nil { Text("·") }
                Menu {
                    AttendeesMenu(attendees: attendees, joined: joined, copyWithToast: copyWithToast)
                } label: {
                    HStack(spacing: 3) {
                        Text(!joined.isEmpty ? "\(joined.count) on the call"
                             : attendees.count == 1 ? "1 participant" : "\(attendees.count) participants")
                        Chevron(size: chevronSize)
                    }
                    .contentShape(Rectangle())
                }
                // The plain button under a button-style menu keeps the
                // label as written; borderless redrew it larger, with a
                // chevron of its own in front.
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(joined.isEmpty ? "Who was invited; click a name to copy their email"
                                     : "Who was on the call, and who was invited; click an invited name to copy their email")
                .accessibilityLabel("Participants")
            }
        }
        .foregroundStyle(.secondary)
    }
}

/// The title's place in the toolbar: leading, and on bare toolbar — macOS 26
/// would otherwise put the name on a glass capsule of its own.
struct TitleItem<Content: View>: ToolbarContent {
    @ViewBuilder var content: Content

    var body: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .navigation) { content }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .navigation) { content }
        }
    }
}
