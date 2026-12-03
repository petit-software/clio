import Foundation

/// Who is on a call, read off a picture of its window.
///
/// The call's window is read through Accessibility too (`CallWindow`), and
/// that reading finds names the invitation never had — and things that
/// are not names. This one asks a smaller question and can answer it
/// whatever the app is: of the people invited, whose name is on screen?
/// A picture of the window is read for its text (`CallScreenReader`), and
/// the text is searched for each of them. Nobody is ever found who was
/// not invited, so nothing on screen can become a participant by being
/// misread.
public enum CallScreen {

    /// The apps a call is looked for in.
    public enum App: String, Sendable, CaseIterable {
        case zoom, slack, browser
    }

    static let browsers = ["com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser",
                           "company.thebrowser.dia", "com.brave.Browser", "com.microsoft.edgemac",
                           "com.vivaldi.Vivaldi", "org.mozilla.firefox", "com.operasoftware.Opera",
                           "app.zen-browser.zen", "com.kagi.kagimacOS", "ai.perplexity.comet",
                           "com.openai.atlas"]

    /// Which of them an app is, by its bundle identifier. Nil for any other.
    public static func app(bundleID: String) -> App? {
        if bundleID == "us.zoom.xos" { return .zoom }
        if bundleID == "com.tinyspeck.slackmacgap" { return .slack }
        // Prefixes: Chrome's channels are com.google.Chrome.beta and so on.
        return browsers.contains { bundleID == $0 || bundleID.hasPrefix($0 + ".") } ? .browser : nil
    }

    /// Whether a window of that app, by its title, is a call and worth a
    /// picture. Not every window is: Slack's own lists everyone the user
    /// writes to down its side, Zoom's has its chats, and a browser may be
    /// showing the calendar event with every guest on it — all of them
    /// people invited, none of them thereby on the call.
    public static func isCall(title: String, in app: App) -> Bool {
        let words = SpeakerRoster.tokens(title)
        switch app {
        case .zoom: return !words.isDisjoint(with: ["meeting", "webinar"])
        case .slack: return words.contains("huddle")
        case .browser: return !words.isDisjoint(with: ["meet", "zoom", "huddle", "teams", "webex", "whereby"])
        }
    }

    /// The longest line of text a name is looked for in, in words: a tile
    /// or a row is a name and a little more, and a paragraph that happens
    /// to mention someone is not them on the call.
    static let longestLine = 8

    /// Those of `attendees` whose name is in one of `lines` — the text of
    /// a picture, a line of it each — by the invitation's name for them,
    /// in the invitation's order. Every word of a name has to be in the
    /// one line. A name of one word — "Pedraum", from an address, whose
    /// tile says "Pedraum Pardehpoosh" — has to be in a line of three
    /// words at most, and be three letters at least: "G" is on every
    /// screen.
    public static func seen(in lines: [String], among attendees: [MeetingAttendee]) -> [String] {
        let texts = lines.map(SpeakerRoster.tokens).filter { !$0.isEmpty && $0.count <= longestLine }
        var found: [String] = []
        var taken: [Set<String>] = []
        for attendee in attendees {
            guard let name = attendee.personName else { continue }
            let words = SpeakerRoster.tokens(name)
            guard !words.isEmpty, !taken.contains(words) else { continue }
            let shown: Bool
            if words.count == 1 {
                shown = (words.first?.count ?? 0) >= 3
                    && texts.contains { $0.count <= 3 && words.isSubset(of: $0) }
            } else {
                shown = texts.contains { words.isSubset(of: $0) }
            }
            if shown {
                found.append(name)
                taken.append(words)
            }
        }
        return found
    }
}
