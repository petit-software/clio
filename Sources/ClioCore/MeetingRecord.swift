import Foundation

/// Which side of the call a line came from. The two streams are recorded
/// separately, so this is known for free: the microphone is the person at
/// this Mac, the system audio is everyone else.
public enum MeetingSpeaker: String, Codable, Sendable {
    case me
    case others

    public var label: String {
        switch self {
        case .me: return "Me"
        case .others: return "Others"
        }
    }
}

/// One transcribed chunk of speech.
public struct MeetingLine: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var speaker: MeetingSpeaker
    /// Seconds from the start of the meeting.
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String
    /// Which of the voices on the call said it, once they have been told
    /// apart: 1, 2, 3… in the order they first spoke. Nil for "Me", and for
    /// "Others" until — or unless — the call's audio has been diarized.
    public var voice: Int?
    /// The line in the pieces it was transcribed in, each with its own
    /// time: there while the meeting is in memory, so that a line two
    /// people spoke in can be divided between them. Not in the file.
    public var pieces: [Piece]?

    public struct Piece: Codable, Sendable, Equatable {
        /// Seconds from the start of the meeting.
        public var start: TimeInterval
        public var end: TimeInterval
        public var text: String

        public init(start: TimeInterval, end: TimeInterval, text: String) {
            self.start = start
            self.end = end
            self.text = text
        }
    }

    public init(id: UUID = UUID(), speaker: MeetingSpeaker,
                start: TimeInterval, end: TimeInterval, text: String,
                voice: Int? = nil, pieces: [Piece]? = nil) {
        self.id = id
        self.speaker = speaker
        self.start = start
        self.end = end
        self.text = text
        self.voice = voice
        self.pieces = pieces
    }

    /// "04:07", or "1:04:07" past the hour.
    public var timestamp: String { Self.timestamp(start) }

    public static func timestamp(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let hours = total / 3600, minutes = total % 3600 / 60, secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%02d:%02d", minutes, secs)
    }
}

/// Who a voice on the call is, as far as anyone has said.
public struct MeetingVoice: Codable, Sendable, Equatable {
    public var name: String
    /// True when the user gave the name; false when a model worked it out.
    /// A name the user gave is never replaced by a guess.
    public var confirmed: Bool

    public init(name: String, confirmed: Bool) {
        self.name = name
        self.confirmed = confirmed
    }
}

public struct MeetingAttendee: Codable, Sendable, Equatable, Hashable {
    public var name: String
    public var declined: Bool
    /// From the calendar, when it had one; what Copy Email copies.
    public var email: String?
    /// Whoever is recording, by the calendar's account. They are "Me" in
    /// the transcript, so theirs is the one name no other voice can have.
    public var isMe: Bool
    /// Said yes to the invitation, by the calendar. False for no answer,
    /// a maybe, and a calendar that does not say.
    public var accepted: Bool

    public init(name: String, declined: Bool = false, email: String? = nil, isMe: Bool = false,
                accepted: Bool = false) {
        self.name = name
        self.declined = declined
        self.email = email
        self.isMe = isMe
        self.accepted = accepted
    }

    /// Field by field, as `Settings` is: a value written before `isMe`
    /// existed still reads.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decode(String.self, forKey: .name)
        declined = (try? values.decode(Bool.self, forKey: .declined)) ?? false
        email = try? values.decode(String.self, forKey: .email)
        isMe = (try? values.decode(Bool.self, forKey: .isMe)) ?? false
        accepted = (try? values.decode(Bool.self, forKey: .accepted)) ?? false
    }

    /// `Ana Ruiz <ana@example.com> (declined)`: how the Markdown has it;
    /// `(me)` after whoever recorded it.
    var markdown: String {
        var text = name
        if let email { text += " <\(email)>" }
        if isMe { text += " (me)" }
        if accepted { text += " (accepted)" }
        if declined { text += " (declined)" }
        return text
    }

    init(markdown: String) {
        var text = markdown.trimmingCharacters(in: .whitespaces)
        declined = text.hasSuffix(" (declined)")
        if declined { text = String(text.dropLast(" (declined)".count)) }
        accepted = text.hasSuffix(" (accepted)")
        if accepted { text = String(text.dropLast(" (accepted)".count)) }
        isMe = text.hasSuffix(" (me)")
        if isMe { text = String(text.dropLast(" (me)".count)) }
        if text.hasSuffix(">"), let open = text.lastIndex(of: "<") {
            email = String(text[text.index(after: open)..<text.index(before: text.endIndex)])
            text = String(text[..<open]).trimmingCharacters(in: .whitespaces)
        }
        name = text
    }
}

extension MeetingRecord {
    /// Whether `event` is the one these notes were taken for: by its id,
    /// or by the server's name for it, which outlives a sync.
    public func isFor(_ event: MeetingEvent) -> Bool {
        if let eventID, eventID == event.id { return true }
        if let eventKey, let key = event.externalID, eventKey == key { return true }
        return false
    }

    /// The invitation as the calendar has it now: people answer after a
    /// meeting has begun, and a file written before answers were kept has
    /// none. Nothing changes when the event has nobody on it.
    public mutating func takeAnswers(from event: MeetingEvent) {
        guard !event.attendees.isEmpty else { return }
        attendees = event.attendees
    }
}

/// Everything about one meeting: what it was, who was there, what was said,
/// and what the user wrote.
public struct MeetingRecord: Sendable, Equatable {
    public var title: String
    public var startDate: Date
    public var endDate: Date?
    public var attendees: [MeetingAttendee] = []
    /// Who was on the call, as the call app's own window showed them
    /// (`CallWindowReader`): names only, whoever records marked. Empty
    /// when nothing was read — then the invitation is all there is.
    public var joined: [MeetingAttendee] = []
    /// Those invited whose names a picture of the call's window showed
    /// (`CallScreenWatcher`), by the invitation's name for them. Beside
    /// `joined`, not in it: a picture shows who is in view, not everyone,
    /// and `joined` is who a voice can be.
    public var seen: [String] = []
    public var notes = ""
    public var summary: String?
    public var joinURL: URL?
    /// The calendar event it was taken for, so the day's calendar can open
    /// its notes. Nil for notes taken without one.
    public var eventID: String?
    /// The same event as the calendar's server names it: `eventID` is lost
    /// when the calendar syncs from scratch, and this is what still finds
    /// the event afterwards.
    public var eventKey: String?
    /// Ordered by start time, whichever stream finished transcribing first.
    public internal(set) var lines: [MeetingLine] = []
    /// The voices on the call that have a name, by number. One without an
    /// entry is "Speaker 2".
    public private(set) var voices: [Int: MeetingVoice] = [:]

    public init(title: String, startDate: Date = Date()) {
        self.title = title
        self.startDate = startDate
    }

    /// Notes for a calendar event, before a word of them is written and
    /// with nothing recorded: the event's name, time, people and link, and
    /// its id, so the day's calendar opens them from the event.
    public static func notes(for event: MeetingEvent) -> MeetingRecord {
        var record = MeetingRecord(title: event.title, startDate: event.start)
        record.endDate = event.end
        record.attendees = event.attendees
        record.joinURL = event.joinURL
        record.link(to: event)
        return record
    }

    /// Makes these the notes of `event`: the day's calendar shows them
    /// under it. Nothing else about them changes.
    public mutating func link(to event: MeetingEvent) {
        eventID = event.id
        eventKey = event.externalID
    }

    /// Notes of no event in particular again.
    public mutating func unlink() {
        eventID = nil
        eventKey = nil
    }

    /// Adds a line in time order, unless it is the other side's words heard
    /// a second time through the microphone.
    ///
    /// On speakers rather than headphones the microphone hears the call as
    /// well as the user, and every line the others say would come back as
    /// "Me". Each stream is transcribed as it arrives, in either order, so
    /// the check runs both ways: a "Me" line that repeats an "Others" line
    /// already here is not added, and an "Others" line removes the "Me"
    /// lines that turn out to have been its echo.
    @discardableResult
    public mutating func add(_ line: MeetingLine) -> Bool {
        let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        var line = line
        line.text = text

        switch line.speaker {
        case .me:
            if lines.contains(where: { $0.speaker == .others && Self.isEcho(line, of: $0) }) {
                return false
            }
        case .others:
            lines.removeAll { $0.speaker == .me && Self.isEcho($0, of: line) }
        }

        let index = lines.firstIndex { $0.start > line.start } ?? lines.endIndex
        lines.insert(line, at: index)
        return true
    }

    /// Whether `mine` is mostly the words of `theirs`, said at about the
    /// same time. Words, not characters: the two transcriptions of one
    /// sentence differ in punctuation and the odd word, never in most words.
    static func isEcho(_ mine: MeetingLine, of theirs: MeetingLine) -> Bool {
        let slack: TimeInterval = 3
        guard mine.start < theirs.end + slack, theirs.start < mine.end + slack else {
            return false
        }
        let myWords = words(mine.text)
        guard myWords.count >= 3 else { return false }
        var theirCounts: [String: Int] = [:]
        for word in words(theirs.text) { theirCounts[word, default: 0] += 1 }
        var shared = 0
        for word in myWords where (theirCounts[word] ?? 0) > 0 {
            theirCounts[word]! -= 1
            shared += 1
        }
        return Double(shared) / Double(myWords.count) >= 0.6
    }

    static func words(_ text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }
            .map(String.init)
    }

    /// The summary as a page of its own: the meeting's name as a heading,
    /// then what the model wrote. Shown and copied this way; the file keeps
    /// the summary alone under its own heading, so a renamed meeting is
    /// never out of step with it. Nil without a summary.
    public var titledSummary: String? {
        guard let summary = summary?.trimmingCharacters(in: .whitespacesAndNewlines),
              !summary.isEmpty else { return nil }
        return "# \(title)\n\n\(summary)"
    }

    /// The transcript as plain lines, for the summary and for copying.
    public var transcriptText: String {
        MeetingMarkdown.paragraphs(lines)
            .map { "[\($0.timestamp)] \(label(for: $0)): \($0.text)" }
            .joined(separator: "\n")
    }

    // MARK: Who said it

    /// What a line is headed with: "Me"; a voice's name, or "Speaker 2"
    /// until it has one; "Others" where voices were never told apart.
    public func label(for line: MeetingLine) -> String {
        guard line.speaker == .others, let voice = line.voice else { return line.speaker.label }
        return voices[voice]?.name ?? Self.placeholder(voice)
    }

    public static func placeholder(_ voice: Int) -> String { "Speaker \(voice)" }

    /// The voices that speak in the transcript, in order.
    public var voiceNumbers: [Int] {
        Array(Set(lines.compactMap(\.voice))).sorted()
    }

    /// Names a voice. An empty name takes the name away again. A guess
    /// (`confirmed` false) never replaces a name the user gave. Returns
    /// whether anything changed.
    @discardableResult
    public mutating func name(voice: Int, as name: String, confirmed: Bool) -> Bool {
        let name = Self.cleanName(name)
        if !confirmed, voices[voice]?.confirmed == true { return false }
        let new = name.isEmpty ? nil : MeetingVoice(name: name, confirmed: confirmed)
        guard voices[voice] != new else { return false }
        let before = voices[voice]?.name ?? Self.placeholder(voice)
        voices[voice] = new
        let after = new?.name ?? Self.placeholder(voice)
        // The summary was written with the name the voice had then; it
        // follows, so it does not go on calling Ana "Speaker 2".
        if before != after, let summary {
            self.summary = Self.replacingName(before, with: after, in: summary)
        }
        return true
    }

    /// `text` with `old` — as a whole name, not as part of a longer word —
    /// written as `new`.
    static func replacingName(_ old: String, with new: String, in text: String) -> String {
        let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: old)
            + "(?![\\p{L}\\p{N}])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        return regex.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text),
            withTemplate: NSRegularExpression.escapedTemplate(for: new))
    }

    /// A name as it can stand in the file: on one line, without the marks
    /// the transcript's own format is made of, and never one of the labels
    /// that mean something else.
    static func cleanName(_ name: String) -> String {
        let cleaned = name.components(separatedBy: .newlines).joined(separator: " ")
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "[", with: "")
            .replacingOccurrences(of: "]", with: "")
            .trimmingCharacters(in: .whitespaces)
        let reserved = ["me", "others"]
        if reserved.contains(cleaned.lowercased()) { return "" }
        if cleaned.lowercased().hasPrefix("speaker "),
           Int(cleaned.dropFirst("speaker ".count)) != nil { return "" }
        return String(cleaned.prefix(60))
    }

    /// Puts each of the others' lines on the voice that spoke most of it.
    /// `assignment` is by line id; a line it leaves out keeps what it had.
    public mutating func assignVoices(_ assignment: [UUID: Int]) {
        for index in lines.indices where lines[index].speaker == .others {
            if let voice = assignment[lines[index].id] { lines[index].voice = voice }
        }
    }
}

/// Reads and writes nothing but the one Markdown file per meeting — the
/// file is the meeting, in a folder the user can open with anything.
public enum MeetingMarkdown {

    /// `~/Documents/Clio Meetings`, unless Settings names another folder.
    public static func folder(customPath: String?) -> URL {
        if let customPath, !customPath.isEmpty {
            return URL(fileURLWithPath: (customPath as NSString).expandingTildeInPath,
                       isDirectory: true)
        }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Clio Meetings", isDirectory: true)
    }

    /// "2026-11-02 14.00 Weekly sync.md". Sorts by date in Finder, and the
    /// time keeps two meetings with one name apart.
    public static func fileName(for record: MeetingRecord) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        let unsafe = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines)
        let title = record.title.components(separatedBy: unsafe).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        let name = "\(formatter.string(from: record.startDate)) \(title.isEmpty ? "Meeting" : title)"
        return String(name.prefix(120)) + ".md"
    }

    public static func render(_ record: MeetingRecord) -> String {
        // The facts a program needs, in front matter — Obsidian and most
        // Markdown tools hide it — so reading the file back never means
        // parsing a date written for a person in their own locale.
        var out: [String] = ["---", "clio: 1", "start: \(iso.string(from: record.startDate))"]
        if let end = record.endDate { out.append("end: \(iso.string(from: end))") }
        if let url = record.joinURL { out.append("link: \(url.absoluteString)") }
        if let event = record.eventID { out.append("event: \(event)") }
        if let key = record.eventKey { out.append("event-key: \(key)") }
        // Who the call's window showed on the call, when it was read.
        if !record.joined.isEmpty {
            out.append("joined: " + record.joined.map {
                $0.name.replacingOccurrences(of: ";", with: ",") + ($0.isMe ? " (me)" : "")
            }.joined(separator: "; "))
        }
        if !record.seen.isEmpty {
            out.append("seen: " + record.seen.map {
                $0.replacingOccurrences(of: ";", with: ",")
            }.joined(separator: "; "))
        }
        // The names of the voices, and who gave them: the transcript shows
        // the name, and this is what says which voice it belongs to and
        // whether a model may still change it.
        for voice in record.voices.keys.sorted() {
            guard let named = record.voices[voice] else { continue }
            out.append("speaker-\(voice)\(named.confirmed ? "" : "-guess"): \(named.name)")
        }
        out += ["---", "", "# \(record.title)", ""]

        let day = DateFormatter()
        day.dateStyle = .medium
        day.timeStyle = .short
        let time = DateFormatter()
        time.timeStyle = .short
        if let end = record.endDate {
            out.append("**Date:** \(day.string(from: record.startDate)) – \(time.string(from: end))  ")
        } else {
            out.append("**Date:** \(day.string(from: record.startDate)) (in progress)  ")
        }
        if !record.attendees.isEmpty {
            out.append("**Attendees:** \(record.attendees.map(\.markdown).joined(separator: ", "))  ")
        }
        if let url = record.joinURL {
            out.append("**Link:** <\(url.absoluteString)>  ")
        }
        out.append("")

        let notes = record.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        out += ["## Notes", "", notes.isEmpty ? "*No notes.*" : notes, ""]

        if let summary = record.summary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !summary.isEmpty {
            out += ["## Summary", "", summary, ""]
        }

        out += ["## Transcript", ""]
        let paragraphs = paragraphs(record.lines)
        if paragraphs.isEmpty {
            out.append("*Nothing transcribed yet.*")
        } else {
            for line in paragraphs {
                out += ["**[\(line.timestamp)] \(record.label(for: line)):** \(line.text)", ""]
            }
        }
        return out.joined(separator: "\n")
    }

    /// Writes the record, atomically, replacing the file it was written to
    /// last time. Returns where it went.
    @discardableResult
    public static func write(_ record: MeetingRecord, to folder: URL,
                             replacing previous: URL? = nil) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = availableURL(in: folder, for: fileName(for: record), keeping: previous)
        try Data(render(record).utf8).write(to: url, options: .atomic)
        // Renamed: the title changed since the last write. Any audio kept
        // for the meeting is named after its file, and follows.
        if let previous, previous.standardizedFileURL != url.standardizedFileURL {
            try? FileManager.default.removeItem(at: previous)
            MeetingAudio.move(from: previous, to: url)
        }
        return url
    }

    nonisolated(unsafe) static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    // MARK: Reading

    /// The meeting a file describes. Reads what `render` writes, and is
    /// forgiving of a file edited by hand: anything it cannot place is left
    /// out rather than failing the whole meeting. Nil only for a file that is
    /// not a meeting at all — no title and no transcript.
    ///
    /// - Parameter fallbackDate: used when the front matter is gone, as for
    ///   a note written by hand — the file's own date.
    public static func parse(_ text: String, fallbackDate: Date = Date()) -> MeetingRecord? {
        var lines = text.components(separatedBy: "\n")
        var front: [String: String] = [:]
        if lines.first == "---", let close = lines.dropFirst().firstIndex(of: "---") {
            for line in lines[1..<close] {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let key = line[..<colon].trimmingCharacters(in: .whitespaces)
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                front[key] = value
            }
            lines.removeSubrange(0...close)
        }

        var title: String?
        var section: String?
        var sections: [String: [String]] = [:]
        var attendees: [MeetingAttendee] = []
        for line in lines {
            if title == nil, line.hasPrefix("# ") {
                title = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                continue
            }
            // Only Clio's own sections. Notes are Markdown and have "## "
            // headings of their own, which belong to the notes.
            if line.hasPrefix("## ") {
                let name = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces).lowercased()
                if sectionNames.contains(name) {
                    section = name
                    continue
                }
            }
            if section == nil, line.hasPrefix("**Attendees:**") {
                attendees = line.dropFirst("**Attendees:**".count)
                    .trimmingCharacters(in: .whitespaces)
                    .components(separatedBy: ", ")
                    .filter { !$0.isEmpty }
                    .map(MeetingAttendee.init(markdown:))
                continue
            }
            if let section { sections[section, default: []].append(line) }
        }

        var voices: [Int: MeetingVoice] = [:]
        for (key, value) in front where key.hasPrefix("speaker-") && !value.isEmpty {
            let rest = key.dropFirst("speaker-".count)
            let guess = rest.hasSuffix("-guess")
            guard let number = Int(guess ? rest.dropLast("-guess".count) : rest) else { continue }
            voices[number] = MeetingVoice(name: value, confirmed: !guess)
        }
        // A name heads a line as "Speaker 2" would; back to its number.
        // Two voices given one name read back as the first of them.
        var numbers: [String: Int] = [:]
        for number in voices.keys.sorted().reversed() {
            numbers[voices[number]!.name.lowercased()] = number
        }

        let transcript = (sections["transcript"] ?? []).compactMap { transcriptLine($0, voices: numbers) }
        guard title != nil || !transcript.isEmpty else { return nil }

        let start = front["start"].flatMap(iso.date(from:)) ?? fallbackDate
        var record = MeetingRecord(title: title ?? "Meeting", startDate: start)
        record.endDate = front["end"].flatMap(iso.date(from:))
        record.joinURL = front["link"].flatMap(URL.init(string:))
        record.eventID = front["event"].flatMap { $0.isEmpty ? nil : $0 }
        record.eventKey = front["event-key"].flatMap { $0.isEmpty ? nil : $0 }
        record.attendees = attendees
        record.joined = (front["joined"] ?? "").components(separatedBy: ";").compactMap { part in
            var name = part.trimmingCharacters(in: .whitespaces)
            let isMe = name.hasSuffix(" (me)")
            if isMe { name = String(name.dropLast(" (me)".count)) }
            return name.isEmpty ? nil : MeetingAttendee(name: name, isMe: isMe)
        }
        record.seen = (front["seen"] ?? "").components(separatedBy: ";")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let notes = block(sections["notes"])
        record.notes = notes == "*No notes.*" ? "" : notes
        let summary = block(sections["summary"])
        record.summary = summary.isEmpty ? nil : summary
        // Straight in, in file order: these were checked for echo when they
        // were first said.
        record.lines = transcript
        for (number, voice) in voices {
            record.name(voice: number, as: voice.name, confirmed: voice.confirmed)
        }
        return record
    }

    static let sectionNames: Set<String> = ["notes", "summary", "transcript"]

    private static func block(_ lines: [String]?) -> String {
        (lines ?? []).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "**[04:07] Others:** text" → a line at 247 s. "Speaker 2", or a
    /// name in `voices` (lowercased, to its number), is that voice.
    static func transcriptLine(_ raw: String, voices: [String: Int] = [:]) -> MeetingLine? {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix("**["), let close = line.range(of: "]"),
              let labelEnd = line.range(of: ":**") else { return nil }
        let stamp = line[line.index(line.startIndex, offsetBy: 3)..<close.lowerBound]
        let label = line[close.upperBound..<labelEnd.lowerBound].trimmingCharacters(in: .whitespaces)
        let text = line[labelEnd.upperBound...].trimmingCharacters(in: .whitespaces)
        let parts = stamp.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty, !text.isEmpty else { return nil }
        let seconds = parts.reduce(0) { $0 * 60 + $1 }
        let lowered = label.lowercased()
        let speaker: MeetingSpeaker = lowered == "me" ? .me : .others
        var voice: Int?
        if speaker == .others {
            if lowered.hasPrefix("speaker "), let number = Int(lowered.dropFirst("speaker ".count)) {
                voice = number
            } else {
                voice = voices[lowered]
            }
        }
        return MeetingLine(speaker: speaker, start: seconds, end: seconds, text: text, voice: voice)
    }

    /// `name` in `folder`, or "name 2", "name 3"… if another meeting has
    /// it. Two meetings with one title in one minute — the same untitled
    /// meeting started twice — would otherwise share a file, the second
    /// writing over the first. `previous` is this meeting's own file, which
    /// it may always write again.
    static func availableURL(in folder: URL, for name: String, keeping previous: URL?) -> URL {
        let stem = (name as NSString).deletingPathExtension
        let own = previous?.standardizedFileURL
        var candidate = folder.appendingPathComponent(name)
        var number = 2
        while candidate.standardizedFileURL != own,
              FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(stem) \(number).md")
            number += 1
        }
        return candidate
    }

    /// Consecutive lines from one side, close together, read as one
    /// paragraph: a person's turn, not the chunk boundaries inside it.
    public static func paragraphs(_ lines: [MeetingLine]) -> [MeetingLine] {
        var result: [MeetingLine] = []
        for line in lines {
            if let last = result.last, last.speaker == line.speaker, last.voice == line.voice,
               line.start - last.end < 8 {
                result[result.count - 1].text += " " + line.text
                result[result.count - 1].end = max(last.end, line.end)
            } else {
                result.append(line)
            }
        }
        return result
    }
}
