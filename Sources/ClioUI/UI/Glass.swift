import SwiftUI
import ClioCore

// Liquid Glass, where macOS has it (26 and later), and the nearest thing
// before it: the pill, the cards and the windows all ask for glass through
// these, so the fallback is decided once.

extension View {
    /// A button on glass. Prominent buttons are filled with `tint` — the
    /// accent if none — and are the one thing on a surface to press.
    @ViewBuilder
    func glassButton(prominent: Bool = false, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent).tint(tint)
            } else {
                buttonStyle(.glass).tint(tint)
            }
        } else if prominent {
            buttonStyle(.borderedProminent).tint(tint)
        } else {
            buttonStyle(.bordered).tint(tint)
        }
    }

    /// Interactive glass in a circle, for something that is not a Button
    /// but should look like a large glass one.
    @ViewBuilder
    func glassDisc() -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular.interactive(), in: Circle())
        } else {
            background(.regularMaterial, in: Circle())
        }
    }

    /// A flat disc, for a control along a document's foot: no glass, the
    /// fill the playback control beside it has.
    func barDisc() -> some View {
        background(BarFill.colour, in: Circle())
    }

    /// The same in a capsule, the height of the discs beside it.
    func barCapsule() -> some View {
        padding(.horizontal, 14)
            .frame(height: 35)
            .background(BarFill.colour, in: Capsule())
    }

    /// The same in a capsule.
    @ViewBuilder
    func glassCapsule() -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular.interactive(), in: Capsule())
        } else {
            background(.regularMaterial, in: Capsule())
        }
    }

    /// A capsule along a foot — the pane pull-down, the day control — the
    /// height of the discs beside it, so every control on either foot is one
    /// size: 35 points, 14 in from each end, on interactive glass.
    func footCapsule() -> some View {
        padding(.horizontal, 14)
            .frame(height: 35)
            .glassCapsule()
    }

    /// Glass behind this view, in `shape`; a material before macOS 26.
    @ViewBuilder
    func glassSurface<S: Shape>(_ shape: S, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(tint.map { Glass.regular.tint($0) } ?? .regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .background(tint.map { $0.opacity(0.12) } ?? .clear, in: shape)
        }
    }
}

extension View {
    /// Content scrolling under the toolbar fades into it rather than being
    /// cut off at a line — the soft edge macOS 26 draws. Nothing before it.
    /// Settings has it; a document has `nativeTopEdge`.
    @ViewBuilder
    func softTopEdge() -> some View {
        if #available(macOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }

    /// The toolbar's own edge: as content scrolls under it, macOS 26 draws
    /// the translucent band every other app's toolbar has. The library's
    /// documents had the soft fade for a while, and it read as a page
    /// without a toolbar.
    @ViewBuilder
    func nativeTopEdge() -> some View {
        if #available(macOS 26.0, *) {
            scrollEdgeEffectStyle(.automatic, for: .top)
        } else {
            self
        }
    }
}

/// Pieces of glass close together, so they blend and morph as one — what
/// `GlassEffectContainer` is for. Nothing before macOS 26.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// What the controls along a document's foot stand on — the pane
/// pull-down, playback, Copy, the ⋯: one flat fill for all of them, and no
/// glass.
enum BarFill {
    static let colour = Color.primary.opacity(0.08)
}

/// The ink of Copy and the ⋯ along a document's foot: the text's own —
/// black on a light window, white on a dark one. They were the chevrons'
/// grey, and read as switched off.
enum BarInk {
    static let colour = Color(nsColor: .textColor)
}

/// A request to pick one of a day's calendar events, in the palette.
struct EventPick {
    /// The day whose events are offered.
    let day: Date
    /// What is being given to the event, for the field's prompt.
    let title: String
    let choose: (MeetingEvent) -> Void
}

/// The ink of the two glyphs in the window's toolbar, the sidebar button
/// and search: #333 — and, where the window is dark and #333 would be
/// lost, the same distance from white.
enum ToolbarInk {
    static let colour = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.8, alpha: 1)
            : NSColor(srgbRed: 0x33 / 255, green: 0x33 / 255, blue: 0x33 / 255, alpha: 1)
    })
}

/// Search, top right of the window, on every page. A flexible space
/// pushes it there: on macOS a placement alone puts it at the leading
/// edge, beside the title. A document's ⋯ is along its foot, beside Copy.
///
/// With a `chat`, the bubble that opens it is beside search, on its left —
/// a saved meeting with a transcript, and nowhere else. One item for the
/// two, so they sit as far apart as the foot's discs do.
struct SearchToolbarItem: ToolbarContent {
    var chat: ChatToggle?

    var body: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarSpacer(.flexible)
            // On bare toolbar, like the title: no glass capsule of its own.
            ToolbarItem(placement: .automatic) { buttons }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .automatic) { buttons }
        }
    }

    private var buttons: some View {
        HStack(spacing: Self.spacing) {
            if let chat { ChatButton(toggle: chat) }
            SearchButton()
        }
        .padding(.trailing, Self.inset)
    }

    /// Added to the 4 points a toolbar leaves at its end, so search is as
    /// far from the window's right edge as from its top: 8.5, measured.
    static let inset: CGFloat = 4.5

    static let spacing: CGFloat = 8
}

extension EnvironmentValues {
    /// Opens the library window's search palette; nil where there is none.
    @Entry var openSearch: (() -> Void)? = nil
    /// Opens the palette on a day's calendar events, to pick one.
    @Entry var pickEvent: ((EventPick) -> Void)? = nil
    /// Copies text and says so in the window's toast: what, then what to
    /// call it ("Summary" → "Summary copied"). Nil outside the library
    /// window, where a copy is only a copy.
    @Entry var copyWithToast: ((String, String) -> Void)? = nil
}

/// The magnifier that opens the search palette, a glass disc the size of
/// the ⋯ beside it, in the chevrons' grey.
struct SearchButton: View {
    @Environment(\.openSearch) private var openSearch

    var body: some View {
        if let openSearch {
            Button(action: openSearch) {
                Glyph(icon: .search, size: 20)
                    .foregroundStyle(ToolbarInk.colour)
                    .frame(width: 35, height: 35)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassDisc()
            .help("Search (⌘F)")
            .accessibilityLabel("Search")
        }
    }
}

/// What scrolls under a bar fades into the surface before it reaches the
/// controls: into the window's own colour and nothing else, so with
/// nothing under it the fade is not there to be seen. Solid at `edge`.
/// The sidebar's head and foot and a page's top and foot share it, so
/// they match.
///
/// It was a blur under the colour — a material masked with the same
/// gradient. A material is never clear: over an empty white page it drew a
/// grey band (#F8F8F8 on #FFFFFF) between the page and the controls, a
/// fade with nothing fading in it.
struct EdgeFade: View {
    var edge: VerticalEdge

    var body: some View {
        let from: UnitPoint = edge == .bottom ? .top : .bottom
        let to: UnitPoint = edge == .bottom ? .bottom : .top
        let surface = Color(nsColor: .windowBackgroundColor)
        // Solid by 45% of the way: under a foot that is where its controls
        // begin, and with no blur to help, anything fainter than solid
        // behind a control is a row read through a button.
        LinearGradient(stops: [.init(color: surface.opacity(0), location: 0),
                               .init(color: surface, location: 0.45)],
                       startPoint: from, endPoint: to)
            .allowsHitTesting(false)
    }
}

extension View {
    /// The fade under a page's toolbar. The title bar is transparent — its
    /// own backdrop is a hard-edged band nothing can soften — so this is
    /// what keeps the title readable over the text passing under it.
    ///
    /// It is there only once the page has scrolled, coming in over the
    /// first points of it: with the page at its top there is nothing under
    /// the title, and the fade lay over the page's first lines instead.
    /// Put on the page's scroll view; it brings the page's thin scroll bar
    /// with it, since both follow the same scroll view.
    func pageTopFade() -> some View { modifier(PageTopFade()) }
}

private struct PageTopFade: ViewModifier {
    @State private var scrolled: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                EdgeFade(edge: .top)
                    .frame(height: 96)
                    .ignoresSafeArea(edges: .top)
                    .opacity(scrolled)
            }
            .thinScrollers { scrolled = $0 }
    }
}

/// The chevron that says a control opens or steps — the pane pull-down,
/// the participants, the day — one grey and one weight wherever it is. A
/// fraction of the ink, as the pill's microphone chevron is, so it follows
/// the appearance.
struct Chevron: View {
    var icon: LibraryIcon = .chevronDown
    /// The chevron's long side, in points: across for the pull-downs, up
    /// for the day's arrows.
    var size: CGFloat = 10
    /// The grey, unless something is said by it: the day's arrows are the
    /// ink itself under the pointer.
    var colour: Color = Chevron.colour

    static let colour = Color.primary.opacity(0.38)

    var body: some View {
        Glyph(icon: icon, size: size, cropped: true)
            .foregroundStyle(colour)
    }
}

/// A day arrow: the chevron in a box as tall as the date's line, the grey
/// every chevron is until the pointer is over it, then the ink — black in
/// light, white in the dark — and a touch smaller while it is held down.
struct DayArrowButtonStyle: ButtonStyle {
    let icon: LibraryIcon

    func makeBody(configuration: Configuration) -> some View {
        Arrow(icon: icon, isPressed: configuration.isPressed)
    }

    private struct Arrow: View {
        let icon: LibraryIcon
        let isPressed: Bool
        @State private var isHovered = false

        var body: some View {
            Chevron(icon: icon, colour: isHovered ? Color.primary : Chevron.colour)
                .scaleEffect(isPressed ? 0.9 : 1)
                .frame(width: 22, height: 24)
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .animation(.easeOut(duration: 0.1), value: isPressed)
        }
    }
}

/// Refresh, at the sidebar's foot: the circling arrow in the chevrons'
/// grey, the ink under the pointer, a touch smaller while held — a day
/// arrow's manners — and one turn when pressed, since nothing else on
/// screen need change to show it was heard.
struct RefreshButton: View {
    let action: () -> Void
    @State private var turns = 0.0

    var body: some View {
        Button("Refresh") {
            withAnimation(.easeInOut(duration: 0.6)) { turns += 1 }
            action()
        }
        .buttonStyle(Style(turns: turns))
        .accessibilityLabel("Refresh")
    }

    private struct Style: ButtonStyle {
        let turns: Double

        func makeBody(configuration: Configuration) -> some View {
            Mark(turns: turns, isPressed: configuration.isPressed)
        }
    }

    private struct Mark: View {
        let turns: Double
        let isPressed: Bool
        @State private var isHovered = false

        var body: some View {
            Glyph(icon: .refresh, size: 18)
                .foregroundStyle(isHovered ? Color.primary : Chevron.colour)
                .rotationEffect(.degrees(turns * 360))
                .scaleEffect(isPressed ? 0.9 : 1)
                // As tall as Take Notes beside it.
                .frame(width: 35, height: 35)
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .animation(.easeOut(duration: 0.1), value: isPressed)
        }
    }
}

/// Which of a meeting's panes is showing, as a pull-down on glass: the
/// name and one chevron, not the popup's pair. Glass drawn around a plain
/// menu, as the ⋯ is, since a Menu ignores the glass button style.
struct PaneMenu: View {
    let panes: [MeetingView.Pane]
    @Binding var pane: MeetingView.Pane

    var body: some View {
        Menu {
            Picker("Show", selection: $pane) {
                ForEach(panes) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Text(pane.rawValue)
                    .font(.system(size: 13, weight: .medium))
                Chevron()
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .frame(height: 35)
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.horizontal, -14)
        .barCapsule()
    }
}

/// Who was invited, under the chevron beside the title: each one copies
/// their address, and all of them together.
struct AttendeesMenu: View {
    let attendees: [MeetingAttendee]
    /// Who the call's own window showed on the call: listed first, under
    /// a heading, with those invited under one of their own.
    var joined: [MeetingAttendee] = []
    /// The window's copy-and-say-so, handed in by whoever shows the menu:
    /// a menu's content is built when it opens, somewhere the window's
    /// environment was not seen to reach.
    var copyWithToast: ((String, String) -> Void)?

    private var emails: [String] { attendees.compactMap(\.email) }

    private func copy(_ text: String, as what: String) {
        if let copyWithToast { copyWithToast(text, what) } else { TextInjector.copy(text) }
    }

    var body: some View {
        if !joined.isEmpty {
            Section("On the call") {
                ForEach(Array(joined.enumerated()), id: \.offset) { _, person in
                    Text(person.isMe ? "\(person.name) (you)" : person.name)
                }
            }
            if !attendees.isEmpty {
                Section("Invited") { invited }
            }
        } else {
            invited
        }
    }

    @ViewBuilder
    private var invited: some View {
        if attendees.isEmpty {
            Text("No one else invited")
        } else {
            ForEach(Array(attendees.enumerated()), id: \.offset) { _, person in
                if let email = person.email {
                    Button(person.declined ? "\(person.name) (declined)" : person.name) {
                        copy(email, as: "\(person.name)’s email")
                    }
                } else {
                    Text(person.declined ? "\(person.name) (declined)" : person.name)
                }
            }
            if emails.count > 1 {
                Divider()
                Button("Copy All Emails") {
                    copy(emails.joined(separator: ", "), as: "\(emails.count) emails")
                }
            }
        }
    }
}

/// The ⋯ of a meeting or a dictation, along its foot beside Copy:
/// everything Copy does not.
struct MoreMenu<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        // A Menu on macOS ignores `buttonStyle(.glass)` and draws the
        // stock grey menu button; so the glass is drawn around a
        // borderless one, sized to the disc a large glass Button gets.
        Menu {
            content
        } label: {
            // The text's own ink, as Copy beside it.
            Glyph(icon: .ellipsis, size: 20)
                .foregroundStyle(BarInk.colour)
                .frame(width: 35, height: 35)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .barDisc()
        .help("More")
        .accessibilityLabel("More")
    }
}

/// The onboarding card's ink, for the library's main buttons: black on
/// light, white on dark, the label in the opposite. Glass on macOS 26.
private struct InkButton: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.controlActiveState) private var activeState

    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        // In a window that is not active, macOS draws prominent glass
        // without its tint: an inverted label would be white on pale glass.
        // There the label takes the text's own colour instead.
        let inactive = activeState == .inactive
        content
            .foregroundStyle(inactive ? Color.primary : (dark ? Color.black : Color.white))
            .glassButton(prominent: true, tint: dark ? .white : .black)
    }
}

extension View {
    func inkButton() -> some View { modifier(InkButton()) }
}

/// Copy, as a disc the size of the ⋯, its glyph in the text's ink. Drawn
/// around a plain button, as the ⋯ is: the glass button style recolours
/// its label, and left this one a grey of its own.
///
/// Pressed, the copy glyph shrinks and fades out as a filled check in a
/// circle grows and fades in where it was — in the lime of Take Notes, the
/// colour the window's buttons that do something have — and a moment later
/// the two change back the same way. The button is where the eye already
/// is, so it is the button that says it worked.
struct CopyButton: View {
    let help: String
    let action: () -> Void

    @State private var confirmed: Bool = {
        #if DEBUG
        // CLIO_COPY_SHOW: the button as it is just after a press.
        ProcessInfo.processInfo.environment["CLIO_COPY_SHOW"] != nil
        #else
        false
        #endif
    }()
    @State private var revert: Task<Void, Never>?

    var body: some View {
        Button {
            action()
            confirmed = true
            revert?.cancel()
            revert = Task {
                try? await Task.sleep(for: .seconds(1.6))
                guard !Task.isCancelled else { return }
                confirmed = false
            }
        } label: {
            ZStack {
                Glyph(icon: .copy, size: 20)
                    .foregroundStyle(BarInk.colour)
                    .opacity(confirmed ? 0 : 1)
                    .scaleEffect(confirmed ? 0.5 : 1)
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 17, weight: .medium))
                    // Two colours: the disc lime, the check on it black, as
                    // the label on Take Notes is.
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.black, ActivityRing.lime)
                    .opacity(confirmed ? 1 : 0)
                    .scaleEffect(confirmed ? 1 : 0.5)
            }
            .frame(width: 35, height: 35)
            .contentShape(Circle())
            // One spring for both ways: the one going shrinks and fades as
            // the one coming grows and appears.
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: confirmed)
        }
        .buttonStyle(.plain)
        .barDisc()
        .help(help)
        .accessibilityLabel(confirmed ? "Copied" : help)
    }
}

/// The library window's toast: an icon for what was done, what it was, and
/// one way out — Undo where it can be taken back, ✕ where it cannot.
struct LibraryToastView: View {
    /// From the window's top edge, so it sits on the toolbar's centre line.
    static let top: CGFloat = 9
    /// From the window's right edge: clear of the search button.
    static let trailing: CGFloat = 49 + SearchToolbarItem.inset

    let toast: LibraryToast
    let close: () -> Void
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.symbol)
                .font(.system(size: 16))
                .foregroundStyle(BarInk.colour)
            Text(toast.message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(BarInk.colour)
                .lineLimit(1)
                .truncationMode(.middle)
            if toast.canUndo {
                Button(action: undo) {
                    Text("Undo")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BarInk.colour)
                        .padding(.horizontal, 10)
                        .frame(height: 23)
                        .background(Color.primary.opacity(0.1), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.leading, 2)
                .help("Put it back")
            } else {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 23, height: 23)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 2)
                .help("Close")
                .accessibilityLabel("Close")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 35)
        // The window's own colour under the glass: it sits over the
        // document's name and date, which glass alone lets through.
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.9), in: Capsule())
        .glassSurface(Capsule())
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        // As wide as what it says, up to this; a long title gives way in
        // its middle.
        .frame(maxWidth: 380, alignment: .trailing)
        .accessibilityElement(children: .contain)
    }
}

/// A document's controls, along its foot on glass: what it shows on the
/// left, what to do with it on the right, and — for a meeting being
/// recorded — the recorder in the middle. There is no toolbar; this is
/// where the toolbar's things went.
struct DocumentBar<Leading: View, Center: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var center: Center
    @ViewBuilder var trailing: Trailing

    var body: some View {
        GlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                leading
                Spacer(minLength: 0)
                trailing
            }
            .controlSize(.large)
        }
        // The middle is laid over the bar, centred on the page, and not in
        // the glass group: inside it, the recorder's own surface and
        // everything on it were blended into the group's glass and washed
        // out to nearly nothing.
        .overlay { center }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 14)
        // What scrolls under the bar fades into the page before it reaches
        // the controls — the sidebar's foot, across the split.
        .background {
            EdgeFade(edge: .bottom)
                .padding(.top, -28)
        }
    }
}

extension DocumentBar where Center == EmptyView {
    init(@ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.init(leading: leading, center: { EmptyView() }, trailing: trailing)
    }
}
