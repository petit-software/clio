import Foundation

/// One day, as the library's sidebar shows it: the calendar's events, each
/// with the notes Clio took for it, then the day's other notes, then its
/// dictations. Plain values in, plain values out, so it can be tested
/// without a calendar or a folder.
public struct DayAgenda: Equatable, Sendable {

    /// A calendar event, and the notes taken for it if there are any.
    public struct Event: Equatable, Sendable, Identifiable {
        public var event: MeetingEvent
        public var notes: MeetingFile?
        /// The same meeting on other calendars, shown as this one row.
        public var merged: [MeetingEvent] = []
        /// Whether the day has this meeting more than once — merged into
        /// this row or, where the user took them apart, on rows of their
        /// own: what there is to merge or unmerge.
        public var hasTwins = false
        public var id: String { event.id }

        public init(event: MeetingEvent, notes: MeetingFile? = nil,
                    merged: [MeetingEvent] = [], hasTwins: Bool = false) {
            self.event = event
            self.notes = notes
            self.merged = merged
            self.hasTwins = hasTwins
        }

        /// Every calendar's copy, the one shown first.
        public var all: [MeetingEvent] { [event] + merged }
        public var isMerged: Bool { !merged.isEmpty }
        /// The colours of the calendars it is on, each once, in order.
        public var colors: [CalendarColor] {
            var seen = Set<CalendarColor>()
            return all.compactMap(\.calendarColor).filter { seen.insert($0).inserted }
        }
    }

    /// What the user has said about the day's events: whether the same
    /// meeting on two calendars is one row, which ones were taken apart
    /// again, and which are hidden.
    public struct EventOptions: Equatable, Sendable {
        public var merges: Bool
        /// `mergeKey`s of the meetings not to merge.
        public var unmerged: Set<String>
        /// `hideKey`s of the events kept out of the Calendar section.
        public var hidden: Set<String>

        public init(merges: Bool = true, unmerged: Set<String> = [], hidden: Set<String> = []) {
            self.merges = merges
            self.unmerged = unmerged
            self.hidden = hidden
        }
    }

    /// What two copies of one meeting share: its name. They are merged
    /// only when their times agree too, but taking them apart is said of
    /// the name, so a weekly meeting stays apart every week.
    public static func mergeKey(_ event: MeetingEvent) -> String {
        event.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// What a hidden event is remembered by: the server's name for it,
    /// which outlives a sync where the Mac's id does not — less the part
    /// that names one occurrence, so a repeating event hidden once is
    /// hidden each time it comes round. Without one, the Mac's id.
    public static func hideKey(_ event: MeetingEvent) -> String {
        guard let key = event.externalID, !key.isEmpty else { return event.id }
        if let occurrence = key.range(of: "/RID=") { return String(key[..<occurrence.lowerBound]) }
        return key
    }

    public var day: Date
    public var events: [Event]
    /// The events the user hid, in the day's order. They hold no notes:
    /// notes taken for a hidden event are among `otherNotes`.
    public var hidden: [Event] = []
    /// The day's notes that belong to no event on it.
    public var otherNotes: [MeetingFile]
    public var dictations: [TranscriptEntry]

    public var isEmpty: Bool { events.isEmpty && hidden.isEmpty && otherNotes.isEmpty && dictations.isEmpty }

    /// How early notes can start and still be the event's: someone joining
    /// a few minutes before the hour.
    static let earlyStart: TimeInterval = 10 * 60

    public static func make(day: Date,
                            events: [MeetingEvent],
                            files: [MeetingFile],
                            dictations: [TranscriptEntry],
                            options: EventOptions = EventOptions(),
                            calendar: Calendar = .current) -> DayAgenda {
        let todays = files
            .filter { calendar.isDate($0.start, inSameDayAs: day) }
            .sorted { $0.start < $1.start }
        let timed = events
            .filter { !$0.isAllDay && !$0.declinedByMe }
            .sorted { $0.start < $1.start }

        // The same meeting on two calendars — a work account and a
        // personal one it was forwarded to — is one row: same name, same
        // times. The copy with the call's link leads, then the one with
        // more people; its page and its Join are the row's.
        var rows: [Event] = []
        var twins: [String: [Int]] = [:]
        for event in timed {
            let same = "\(mergeKey(event))|\(event.start.timeIntervalSince1970)|\(event.end.timeIntervalSince1970)"
            let merging = options.merges && !options.unmerged.contains(mergeKey(event))
            if merging, let index = twins[same]?.first {
                let lead = rows[index].event
                let better = (event.joinURL != nil && lead.joinURL == nil)
                    || ((event.joinURL != nil) == (lead.joinURL != nil)
                        && event.attendees.count > lead.attendees.count)
                if better {
                    rows[index].merged.insert(lead, at: 0)
                    rows[index].event = event
                } else {
                    rows[index].merged.append(event)
                }
                rows[index].hasTwins = true
            } else {
                twins[same, default: []].append(rows.count)
                rows.append(Event(event: event))
            }
        }
        for indices in twins.values where indices.count > 1 {
            for index in indices { rows[index].hasTwins = true }
        }
        // A row is its lead for everything below; notes that name any of
        // its copies are its notes.
        let shown = rows.map(\.event)
        let copies = Dictionary(uniqueKeysWithValues: rows.map { ($0.event.id, $0.all) })
        func ids(_ event: MeetingEvent) -> [String] { (copies[event.id] ?? [event]).map(\.id) }
        func keys(_ event: MeetingEvent) -> [String] {
            (copies[event.id] ?? [event]).compactMap(\.externalID)
        }

        var unclaimed = todays
        var linked: [String: MeetingFile] = [:]

        /// How far notes began from an event: nothing while it was on.
        func distance(_ file: MeetingFile, _ event: MeetingEvent) -> TimeInterval {
            if file.start < event.start { return event.start.timeIntervalSince(file.start) }
            if file.start > event.end { return file.start.timeIntervalSince(event.end) }
            return 0
        }
        /// Of the notes nobody has yet that pass, the ones begun nearest.
        func nearest(to event: MeetingEvent, where passes: (MeetingFile) -> Bool) -> Int? {
            unclaimed.indices.filter { passes(unclaimed[$0]) }
                .min { distance(unclaimed[$0], event) < distance(unclaimed[$1], event) }
        }

        // 1. Notes that say which event they were taken for, or were given
        // to. An id is shared by a repeating event's occurrences, so of two
        // on one day each takes the notes begun nearest it.
        for event in shown {
            let ids = ids(event)
            if let index = nearest(to: event, where: { $0.eventID.map(ids.contains) ?? false }) {
                linked[event.id] = unclaimed.remove(at: index)
            }
        }
        // 2. The same, by the name the calendar's server gives the event:
        // a sync from scratch hands every event a new id, and notes that
        // carried the old one were under nothing at all.
        for event in shown where linked[event.id] == nil {
            let keys = keys(event)
            guard !keys.isEmpty else { continue }
            if let index = nearest(to: event, where: { $0.eventKey.map(keys.contains) ?? false }) {
                linked[event.id] = unclaimed.remove(at: index)
            }
        }
        // 3. Notes called what an event on the day is called — whenever
        // they began, and whatever event they once named: the nearest pair
        // first, so of two events with one name each gets its own.
        var pairs: [(file: URL, event: MeetingEvent, apart: TimeInterval)] = []
        for event in shown where linked[event.id] == nil {
            for file in unclaimed
            where file.title.localizedCaseInsensitiveCompare(event.title) == .orderedSame {
                pairs.append((file.url, event, distance(file, event)))
            }
        }
        for pair in pairs.sorted(by: { $0.apart < $1.apart }) where linked[pair.event.id] == nil {
            if let index = unclaimed.firstIndex(where: { $0.url == pair.file }) {
                linked[pair.event.id] = unclaimed.remove(at: index)
            }
        }
        // 4. By time alone: notes that began while the event was on, or
        // just before it.
        for event in shown where linked[event.id] == nil {
            let during = unclaimed.firstIndex { file in
                file.start >= event.start.addingTimeInterval(-earlyStart) && file.start < event.end
            }
            if let during { linked[event.id] = unclaimed.remove(at: during) }
        }
        // Hidden events are matched like any other, so their notes are not
        // handed to an event beside them — and then let go of: notes are
        // never out of sight because their event is.
        var items: [Event] = []
        var hidden: [Event] = []
        for var row in rows {
            if row.all.contains(where: { options.hidden.contains(hideKey($0)) }) {
                if let notes = linked[row.event.id] { unclaimed.append(notes) }
                hidden.append(row)
            } else {
                row.notes = linked[row.event.id]
                items.append(row)
            }
        }

        return DayAgenda(
            day: calendar.startOfDay(for: day),
            events: items,
            hidden: hidden,
            otherNotes: unclaimed.sorted { $0.start > $1.start },
            dictations: dictations
                .filter { calendar.isDate($0.date, inSameDayAs: day) }
                .sorted { $0.date > $1.date })
    }

    /// The days around `day`, one step at a time: the day browser's ‹ and ›.
    public static func step(_ day: Date, by days: Int, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: day))
            ?? calendar.startOfDay(for: day)
    }
}
