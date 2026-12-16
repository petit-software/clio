import Foundation

/// Who a call app's window says is on the call, and who it marks as
/// speaking — read through the Accessibility API by `CallWindowReader`,
/// made sense of here, where it can be tested without a call.
///
/// The calendar says who was invited; it cannot say who came, or which
/// voice is whose. The call app shows both. docs/call-names-plan.md has
/// the reasoning and what other tools found.

/// One element of another app's window, as much of it as is read.
public struct CallWindowNode: Sendable, Equatable, Codable {
    public var role: String
    public var title: String
    public var description: String
    public var value: String
    public var depth: Int
    /// Under an outline — Zoom's participants panel is one.
    public var inOutline: Bool
    /// A web page's element: the classes its markup gives it, which the
    /// accessibility tree of a browser carries, and where it is on screen
    /// (x, y, width, height). Empty outside a web page.
    public var classes: [String]
    public var frame: [Double]

    public init(role: String = "", title: String = "", description: String = "",
                value: String = "", depth: Int = 0, inOutline: Bool = false,
                classes: [String] = [], frame: [Double] = []) {
        self.role = role
        self.title = title
        self.description = description
        self.value = value
        self.depth = depth
        self.inOutline = inOutline
        self.classes = classes
        self.frame = frame
    }

    var rect: CGRect? {
        frame.count == 4 ? CGRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3]) : nil
    }

    /// Everything a person could read off it.
    var texts: [String] { [description, title, value].filter { !$0.isEmpty } }
}

/// One look at the call's window.
public struct CallScan: Sendable, Equatable {
    public struct Participant: Sendable, Equatable {
        public var name: String
        public var isMe = false
        /// Nil when the window did not say.
        public var muted: Bool?
    }

    public var participants: [Participant] = []
    /// Those marked as speaking, by name.
    public var speaking: [String] = []

    public var isEmpty: Bool { participants.isEmpty && speaking.isEmpty }
}

/// What Zoom's desktop app writes on its window, in English.
///
/// Not seen by Clio on a call yet: these are the strings three other tools
/// report independently (Nutola, Ayrvo, cora) for the tiles, and one
/// (transcribeer) for the participants panel. `CLIO_CALL_DUMP` is how they
/// are checked against the Zoom installed here.
public enum ZoomWindowText {

    /// A video tile: "Gui Lima, Computer audio unmuted, Video on, active
    /// speaker" — the last part only while that person talks. Nil for
    /// anything that is not a tile.
    public static func tile(_ text: String) -> (name: String, muted: Bool?, speaking: Bool)? {
        let parts = text.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.firstIndex(where: isState), first > 0 else { return nil }
        // A name may have a comma in it ("Ruiz, Ana"); the states never
        // come before it.
        let name = clean(parts[..<first].joined(separator: ", "))
        guard isName(name) else { return nil }
        let states = parts[first...].map { $0.lowercased() }
        // "active speaker" alone is no tile: a tile says its audio or video.
        guard states.contains(where: { $0.contains("audio") || $0.hasPrefix("video o") }) else { return nil }
        var muted: Bool?
        if states.contains(where: { $0.contains("audio unmuted") }) { muted = false }
        else if states.contains(where: { $0.contains("audio muted") }) { muted = true }
        return (name, muted, states.contains("active speaker"))
    }

    private static func isState(_ part: String) -> Bool {
        let lower = part.lowercased()
        return lower.contains("audio muted") || lower.contains("audio unmuted")
            || lower == "video on" || lower == "video off" || lower == "active speaker"
            || lower == "no audio" || lower.hasPrefix("audio not connected")
            // Seen on a real call (3 Dec 2026), on someone still joining:
            // "Jessica Thornhill, No audio connected".
            || lower == "no audio connected"
    }

    /// The tags Zoom puts in brackets after a name in the participants
    /// panel. A bracket holding anything else is part of the name:
    /// "Dr. Smith (PhD)".
    private static let tags: Set<String> = ["me", "host", "co-host", "cohost", "guest", "speaking",
                                            "you", "external", "unverified"]

    /// A row of the participants panel: "Alice Smith (Host, me)".
    public static func row(_ text: String) -> (name: String, isMe: Bool)? {
        var name = text.trimmingCharacters(in: .whitespaces)
        var isMe = false
        // A row may say its state as a tile does — "Jessica Thornhill, No
        // audio connected" was read as a second person of that whole name.
        let parts = name.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if let first = parts.firstIndex(where: isState), first > 0 {
            name = parts[..<first].joined(separator: ", ")
        }
        while name.hasSuffix(")"), let open = name.lastIndex(of: "(") {
            let inside = name[name.index(after: open)..<name.index(before: name.endIndex)]
            // "Claire (she/her) (Host)", in either order.
            let plain = SpeakerRoster.withoutPronouns(name)
            if plain != name { name = plain; continue }
            let found = inside.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            guard !found.isEmpty, found.allSatisfy(tags.contains) else { break }
            if found.contains("me") || found.contains("you") { isMe = true }
            name = name[..<open].trimmingCharacters(in: .whitespaces)
        }
        name = clean(name)
        guard isName(name) else { return nil }
        return (name, isMe)
    }

    /// What the window's nodes say, put together: every tile, and — when
    /// the participants panel is open — its rows, which are the only place
    /// "me" is said.
    public static func scan(_ nodes: [CallWindowNode]) -> CallScan {
        var scan = CallScan()
        func add(_ name: String, isMe: Bool, muted: Bool?) {
            if let index = scan.participants.firstIndex(where: { same($0.name, name) }) {
                if isMe { scan.participants[index].isMe = true }
                if let muted { scan.participants[index].muted = muted }
            } else {
                scan.participants.append(.init(name: name, isMe: isMe, muted: muted))
            }
        }
        for node in nodes {
            var wasTile = false
            for text in node.texts {
                guard let tile = tile(text) else { continue }
                wasTile = true
                add(tile.name, isMe: false, muted: tile.muted)
                if tile.speaking, !scan.speaking.contains(where: { same($0, tile.name) }) {
                    scan.speaking.append(tile.name)
                }
            }
            // A row of the panel: static text under the outline, and
            // nothing a tile would say.
            if !wasTile, node.inOutline, node.role == "AXStaticText",
               let text = [node.value, node.title].first(where: { !$0.isEmpty }),
               let row = row(text) {
                add(row.name, isMe: row.isMe, muted: nil)
            }
        }
        return scan
    }

    /// Whether two spellings are one participant.
    static func same(_ a: String, _ b: String) -> Bool {
        SpeakerRoster.tokens(a) == SpeakerRoster.tokens(b)
    }

    private static func clean(_ name: String) -> String {
        MeetingRecord.cleanName(SpeakerRoster.withoutPronouns(name.trimmingCharacters(in: .whitespaces)))
    }

    /// Something a person is called, not a control: has a letter, is short,
    /// and is none of the words Zoom's own buttons and panels carry.
    static func isName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 60, name.contains(where: \.isLetter) else { return false }
        // Something said, not someone: a chat message under the same
        // outline came back as a participant called "ok, ready!".
        guard !name.contains(where: { "!?".contains($0) }) else { return false }
        let lower = name.lowercased()
        let controls = ["participants", "mute", "unmute", "video", "share", "chat", "reactions",
                        "record", "leave", "end", "invite", "more", "search", "waiting room",
                        "raise hand", "meeting", "audio", "apps", "whiteboards", "notes"]
        if controls.contains(lower) { return false }
        return !lower.hasPrefix("reply to") && !lower.contains("profile button")
            && !lower.hasPrefix("more options")
    }
}

/// Where a call is read from, and how.
///
/// Zoom's desktop app writes who speaks in words (`ZoomWindowText`). A
/// call that is a web page — Google Meet in a browser, a Slack huddle in
/// Slack, which is one — writes it nowhere: the page puts a class on the
/// speaker's tile, and the accessibility tree of a browser carries the
/// page's classes (`WebCallText`).
public enum CallSource: String, Sendable, CaseIterable {
    case zoom, meet, slack

    /// The apps it runs in.
    public var bundleIDs: [String] {
        switch self {
        case .zoom: ["us.zoom.xos"]
        case .meet: ["com.google.Chrome", "company.thebrowser.Browser", "com.microsoft.edgemac",
                     "com.brave.Browser", "com.vivaldi.Vivaldi", "com.apple.Safari"]
        case .slack: ["com.tinyspeck.slackmacgap"]
        }
    }

    /// For a page in a browser: what its address has in it. Nil where the
    /// whole app is the call's (Slack), or nothing is a page (Zoom).
    public var address: String? { self == .meet ? "meet.google.com" : nil }

    public var isWeb: Bool { self != .zoom }

    /// The classes a page puts on the tile of whoever is speaking, and on
    /// every participant's tile.
    ///
    /// Not seen by Clio: Meet's are what two other tools report (thread,
    /// wisprnote), Slack's what one does. Meet's are artefacts of Google's
    /// build and will change, so each can be replaced without a release:
    ///
    ///     defaults write com.bartbak.clio CallWindow.meet.speaking -array kssMZb
    ///     defaults write com.bartbak.clio CallWindow.meet.tile -array oZRSLe
    public var selectors: WebCallText.Selectors {
        let builtIn: WebCallText.Selectors
        switch self {
        case .zoom: builtIn = .init(speaking: [], tile: [])
        case .meet: builtIn = .init(speaking: ["kssMZb"], tile: ["oZRSLe"])
        case .slack: builtIn = .init(speaking: ["p-huddle_peer_tile__overlay--active_speaker"],
                                     tile: ["p-huddle_peer_tile"])
        }
        let defaults = UserDefaults.standard
        return .init(
            speaking: defaults.stringArray(forKey: "CallWindow.\(rawValue).speaking").map(Set.init) ?? builtIn.speaking,
            tile: defaults.stringArray(forKey: "CallWindow.\(rawValue).tile").map(Set.init) ?? builtIn.tile)
    }
}

/// A call that is a web page, read by the classes its markup carries.
public enum WebCallText {
    public struct Selectors: Sendable, Equatable {
        public var speaking: Set<String>
        public var tile: Set<String>

        public init(speaking: Set<String>, tile: Set<String>) {
            self.speaking = speaking
            self.tile = tile
        }
    }

    /// Who is on the page's call, and who its markup marks as speaking.
    ///
    /// A participant is a tile — an element with one of the tile classes —
    /// and their name the text inside it nearest its bottom-left corner,
    /// where Meet puts it. Someone is speaking when an element with one of
    /// the speaking classes sits in their tile. With no tile found — the
    /// class has changed — a speaking mark is still given to the name
    /// nearest its bottom-left corner, as thread does it; nobody is then
    /// known but those who speak.
    public static func scan(_ nodes: [CallWindowNode], _ selectors: Selectors) -> CallScan {
        var scan = CallScan()
        let labels: [(name: String, rect: CGRect)] = nodes.compactMap { node in
            guard node.role == "AXStaticText", let rect = node.rect,
                  let text = [node.value, node.title].first(where: { !$0.isEmpty }),
                  let name = name(text) else { return nil }
            return (name, rect)
        }
        func corner(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.minX, y: rect.maxY) }
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
        func nearest(to point: CGPoint, within rect: CGRect?) -> String? {
            labels.filter { rect == nil || rect!.insetBy(dx: -2, dy: -2).contains($0.rect) }
                .min { distance(corner($0.rect), point) < distance(corner($1.rect), point) }?.name
        }

        let tiles = nodes.compactMap { node -> CGRect? in
            guard !selectors.tile.isDisjoint(with: node.classes), let rect = node.rect,
                  rect.width > 40, rect.height > 40 else { return nil }
            return rect
        }
        var named: [(rect: CGRect, name: String)] = []
        for tile in tiles {
            guard let name = nearest(to: corner(tile), within: tile) else { continue }
            named.append((tile, name))
            if !scan.participants.contains(where: { ZoomWindowText.same($0.name, name) }) {
                scan.participants.append(.init(name: name))
            }
        }
        for node in nodes where !selectors.speaking.isDisjoint(with: node.classes) {
            guard let mark = node.rect else { continue }
            let centre = CGPoint(x: mark.midX, y: mark.midY)
            let name = named.first(where: { $0.rect.insetBy(dx: -2, dy: -2).contains(centre) })?.name
                ?? (tiles.isEmpty ? nearest(to: corner(mark), within: nil) : nil)
            guard let name else { continue }
            if !scan.participants.contains(where: { ZoomWindowText.same($0.name, name) }) {
                scan.participants.append(.init(name: name))
            }
            if !scan.speaking.contains(where: { ZoomWindowText.same($0, name) }) { scan.speaking.append(name) }
        }
        return scan
    }

    /// A participant's label on a page: a name, without what the page
    /// adds to it. Nothing with a digit-only or control-like text.
    static func name(_ text: String) -> String? {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" (You)", " (you)", " (Presenting)", " (Host)"] where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        name = SpeakerRoster.withoutPronouns(name)
        guard name.count >= 1, name.count <= 50, !name.contains("\n"),
              ZoomWindowText.isName(name) else { return nil }
        // A sentence is a caption or a notice, not who someone is.
        guard name.split(separator: " ").count <= 4, !name.hasSuffix("."), !name.contains(":") else { return nil }
        let lower = name.lowercased()
        let controls = ["you", "captions", "present now", "leave call", "turn on captions", "raise hand",
                        "people", "activities", "host controls", "meeting details", "huddle", "invite"]
        return controls.contains(lower) ? nil : MeetingRecord.cleanName(name)
    }
}

/// What was read of a call, from its start to its end: who was on it, and
/// when each was marked as speaking, on the meeting's clock.
public struct CallObservation: Sendable, Equatable {
    public struct Span: Sendable, Equatable {
        public var name: String
        public var start: TimeInterval
        public var end: TimeInterval
    }

    /// Everyone seen on the call, whoever records among them marked.
    public var joined: [MeetingAttendee] = []
    public var spoke: [Span] = []

    public init(joined: [MeetingAttendee] = [], spoke: [Span] = []) {
        self.joined = joined
        self.spoke = spoke
    }

    /// Who the call marked as speaking through a line from `start` to
    /// `end`, for naming it as it arrives: whoever covers most of what any
    /// name covers of it — six tenths, as for a voice — and at least a
    /// second and a half, or half the line where it is shorter than three
    /// seconds. Never whoever records.
    public func speaker(from start: TimeInterval, to end: TimeInterval) -> String? {
        let me = Set(joined.filter(\.isMe).map { SpeakerRoster.tokens($0.name) })
        var covered: [String: TimeInterval] = [:]
        var spelling: [String: String] = [:]
        for span in spoke {
            let tokens = SpeakerRoster.tokens(span.name)
            guard !tokens.isEmpty, !me.contains(tokens) else { continue }
            let overlap = min(end, span.end) - max(start, span.start)
            guard overlap > 0 else { continue }
            let key = tokens.sorted().joined(separator: " ")
            spelling[key] = spelling[key] ?? span.name
            covered[key, default: 0] += overlap
        }
        let total = covered.values.reduce(0, +)
        guard let best = covered.max(by: { $0.value < $1.value }),
              best.value >= min(1.5, (end - start) / 2), best.value >= total * Self.leastShare else { return nil }
        return spelling[best.key]
    }

    /// The least of a voice's speech a name has to cover, in seconds, and
    /// the least share of what any name covers of it.
    static let leastSeconds: TimeInterval = 5
    static let leastShare = 0.6

    /// The voices the call itself names: each voice's lines are laid over
    /// when each person was marked as speaking, and a voice whose lines
    /// one name covers — five seconds at least, and six tenths of what any
    /// name covers — is that person. Whoever records is never one: their
    /// own tile lights while they talk. A name two voices would take goes
    /// to the one it covers more of; the other is left for the rules after.
    public func names(for lines: [MeetingLine]) -> [Int: String] {
        let me = Set(joined.filter(\.isMe).map { SpeakerRoster.tokens($0.name) })
        var covered: [Int: [String: TimeInterval]] = [:]
        var spelling: [String: String] = [:]
        for line in lines where line.speaker == .others {
            guard let voice = line.voice else { continue }
            for span in spoke {
                let tokens = SpeakerRoster.tokens(span.name)
                guard !tokens.isEmpty, !me.contains(tokens) else { continue }
                let overlap = min(line.end, span.end) - max(line.start, span.start)
                guard overlap > 0 else { continue }
                let key = tokens.sorted().joined(separator: " ")
                spelling[key] = spelling[key] ?? span.name
                covered[voice, default: [:]][key, default: 0] += overlap
            }
        }
        var claims: [String: (voice: Int, seconds: TimeInterval)] = [:]
        for (voice, byName) in covered {
            let total = byName.values.reduce(0, +)
            guard let best = byName.max(by: { $0.value < $1.value }),
                  best.value >= Self.leastSeconds, best.value >= total * Self.leastShare else { continue }
            if let held = claims[best.key], held.seconds >= best.value { continue }
            claims[best.key] = (voice, best.value)
        }
        var names: [Int: String] = [:]
        for (key, claim) in claims { names[claim.voice] = spelling[key] }
        return names
    }
}

/// The looks at a call's window, gathered into one observation.
public struct CallLog: Sendable {
    /// How long a speaking mark is taken to last past the look that saw it:
    /// the time to the next look, and a little.
    public var hold: TimeInterval

    private var joined: [MeetingAttendee] = []
    private var open: [String: Int] = [:]      // a name's words → its span still running
    private var spans: [CallObservation.Span] = []
    /// How many looks found the call's window, and how many of those found
    /// somebody marked as speaking: for the report.
    public private(set) var looks = 0
    public private(set) var looksWithSpeaker = 0

    /// `me` are names whoever records may go by — the invitation's, the
    /// Mac account's — for a window that does not mark them itself.
    public init(hold: TimeInterval = 0.6, me: [String] = []) {
        self.hold = hold
        self.meHints = me.map(SpeakerRoster.tokens).filter { !$0.isEmpty }
    }

    private var meHints: [Set<String>]

    /// A look at the window, `time` seconds into the meeting. A look that
    /// found nothing — the window minimized, or on another Space — changes
    /// nothing: nobody left because the window was put away.
    public mutating func add(_ scan: CallScan, at time: TimeInterval) {
        guard !scan.isEmpty else { return }
        looks += 1
        for participant in scan.participants {
            let tokens = SpeakerRoster.tokens(participant.name)
            let isMe = participant.isMe || meHints.contains { $0.isSubset(of: tokens) || tokens.isSubset(of: $0) }
            if let index = joined.firstIndex(where: { SpeakerRoster.tokens($0.name) == tokens }) {
                if isMe { joined[index].isMe = true }
            } else {
                joined.append(MeetingAttendee(name: participant.name, isMe: isMe))
            }
        }
        if !scan.speaking.isEmpty { looksWithSpeaker += 1 }
        for name in scan.speaking {
            let key = SpeakerRoster.tokens(name).sorted().joined(separator: " ")
            if let index = open[key], time <= spans[index].end {
                spans[index].end = time + hold
            } else {
                open[key] = spans.count
                spans.append(.init(name: name, start: time, end: time + hold))
            }
        }
    }

    public var observation: CallObservation {
        CallObservation(joined: joined, spoke: spans)
    }
}
