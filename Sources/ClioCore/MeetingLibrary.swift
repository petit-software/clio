import Foundation
import Observation

/// One meeting in the folder, as much as the sidebar needs.
public struct MeetingFile: Identifiable, Sendable, Equatable {
    public var id: URL { url }
    public var url: URL
    public var title: String
    public var start: Date
    public var end: Date?
    public var attendees: [MeetingAttendee]
    /// The calendar event it was taken for, if any.
    public var eventID: String?
    /// The event again, by the name that survives a calendar sync.
    public var eventKey: String? = nil
    /// A line to show under the title: the summary's first point, else the
    /// notes', else the first thing said.
    public var preview: String
    /// Whether there is a summary in it: its row has Clio's mark then.
    public var hasSummary = false
    /// Everything in the file, lowercased, for search.
    var searchText: String
}

/// Every meeting in the notes folder.
///
/// The folder is the library: no index, no database. Each Markdown file is
/// read back with `MeetingMarkdown.parse`, and the folder is watched, so a
/// file renamed, edited or deleted in Finder or another editor shows up here
/// as it is. Edits made here are written back to the file.
@MainActor
@Observable
public final class MeetingLibrary {
    public private(set) var folder: URL
    /// Newest first.
    public private(set) var files: [MeetingFile] = []
    public private(set) var hasLoaded = false

    private var watcher: DispatchSourceFileSystemObject?
    private var pendingReload: Task<Void, Never>?
    /// What each file held when it was last read, by its modification date.
    /// A live meeting rewrites its own file after every line, and the
    /// watcher fires for each: without this, every one of them re-read and
    /// re-parsed the whole folder.
    private var cache: ScanCache = [:]

    typealias ScanCache = [URL: (modified: Date, file: MeetingFile?)]

    public init(folder: URL) {
        self.folder = folder
        reload()
        watch()
    }

    /// Points the library at another folder — Settings changed it.
    public func setFolder(_ folder: URL) {
        guard folder.standardizedFileURL != self.folder.standardizedFileURL else { return }
        self.folder = folder
        watcher?.cancel()
        watcher = nil
        files = []
        cache = [:]
        reload()
        watch()
    }

    /// Reads the folder again, off the main actor.
    public func reload() {
        let folder = folder, cache = cache
        Task { @MainActor in
            let result: (files: [MeetingFile], cache: ScanCache) =
                await Task.detached(priority: .userInitiated) {
                    Self.scan(folder, cache: cache)
                }.value
            let (scanned, updated) = result
            guard folder == self.folder else { return }
            files = scanned
            self.cache = updated
            hasLoaded = true
        }
    }

    /// The files whose title, people, notes, summary or transcript contain
    /// every word of `query`.
    public func search(_ query: String) -> [MeetingFile] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return files }
        return files.filter { file in words.allSatisfy { file.searchText.contains($0) } }
    }

    /// The whole meeting in a file, read now.
    public func record(at url: URL) -> MeetingRecord? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return MeetingMarkdown.parse(text, fallbackDate: Self.fileDate(url))
    }

    /// Writes an edited meeting back. Returns the file's URL, which moves
    /// when the title changes.
    @discardableResult
    public func save(_ record: MeetingRecord, at url: URL) throws -> URL {
        let written = try MeetingMarkdown.write(record, to: url.deletingLastPathComponent(),
                                                replacing: url)
        scheduleReload()
        return written
    }

    /// To the Trash, not gone: Finder can put it back — and so can
    /// `restore`, given what this returns: the Markdown and any kept audio,
    /// each with where in the Trash it went.
    @discardableResult
    public func trash(_ url: URL) throws -> [TrashedFile] {
        var trashed: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
        var moved = MeetingAudio.trash(for: url)
        if let trashed = trashed as URL? {
            moved.insert(TrashedFile(original: url, trashed: trashed), at: 0)
        }
        files.removeAll { $0.url == url }
        scheduleReload()
        return moved
    }

    /// Out of the Trash again, to where each file was. A file that has
    /// since been taken out of the Trash, or whose place something else
    /// has taken, is left where it is: nothing is overwritten.
    public func restore(_ trashed: [TrashedFile]) {
        for file in trashed
        where !FileManager.default.fileExists(atPath: file.original.path) {
            try? FileManager.default.moveItem(at: file.trashed, to: file.original)
        }
        reload()
    }

    // MARK: Grouping

    public struct Group: Identifiable, Equatable, Sendable {
        public var id: String { title }
        public var title: String
        public var files: [MeetingFile]
    }

    /// Today, Yesterday, then a group per month — newest first throughout.
    public nonisolated static func groups(_ files: [MeetingFile], now: Date = Date(),
                                          calendar: Calendar = .current) -> [Group] {
        let month = DateFormatter()
        month.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        var groups: [Group] = []
        for file in files.sorted(by: { $0.start > $1.start }) {
            let title: String
            if calendar.isDate(file.start, inSameDayAs: now) {
                title = "Today"
            } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
                      calendar.isDate(file.start, inSameDayAs: yesterday) {
                title = "Yesterday"
            } else {
                title = month.string(from: file.start)
            }
            if groups.last?.title == title {
                groups[groups.count - 1].files.append(file)
            } else {
                groups.append(Group(title: title, files: [file]))
            }
        }
        return groups
    }

    // MARK: Reading the folder

    nonisolated static func scan(_ folder: URL) -> [MeetingFile] {
        scan(folder, cache: [:]).files
    }

    /// Reads only what changed since `cache` was made: a file whose
    /// modification date is the one remembered is not opened again.
    nonisolated static func scan(_ folder: URL, cache: ScanCache)
        -> (files: [MeetingFile], cache: ScanCache) {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles])) ?? []
        var updated: ScanCache = [:]
        var files: [MeetingFile] = []
        for url in urls where url.pathExtension.lowercased() == "md" {
            let modified = fileDate(url)
            let file: MeetingFile?
            if let known = cache[url], known.modified == modified {
                file = known.file
            } else {
                file = self.file(at: url)
            }
            updated[url] = (modified, file)
            if let file { files.append(file) }
        }
        return (files.sorted { $0.start > $1.start }, updated)
    }

    nonisolated static func file(at url: URL) -> MeetingFile? {
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              let record = MeetingMarkdown.parse(text, fallbackDate: fileDate(url))
        else { return nil }
        return MeetingFile(url: url, title: record.title, start: record.startDate,
                           end: record.endDate, attendees: record.attendees,
                           eventID: record.eventID, eventKey: record.eventKey,
                           preview: preview(of: record),
                           hasSummary: !(record.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                           searchText: text.lowercased())
    }

    nonisolated static func preview(of record: MeetingRecord) -> String {
        func firstLine(_ text: String?) -> String? {
            text?.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty && !$0.hasPrefix("#") }
                .map { line in
                    var line = line
                    for mark in ["- [ ] ", "- [x] ", "- ", "* ", "• "] where line.hasPrefix(mark) {
                        line = String(line.dropFirst(mark.count))
                    }
                    return line
                }
        }
        return firstLine(record.summary) ?? firstLine(MarkdownSyntax.withoutTimeMarks(record.notes))
            ?? record.lines.first?.text ?? ""
    }

    nonisolated static func fileDate(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate ?? Date()
    }

    // MARK: Watching

    /// Anything added, removed or replaced in the folder — Clio's own
    /// atomic writes included — reloads it, a moment later.
    private func watch() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .delete, .rename, .extend],
            queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }

    private func scheduleReload() {
        pendingReload?.cancel()
        pendingReload = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.reload()
        }
    }
}
