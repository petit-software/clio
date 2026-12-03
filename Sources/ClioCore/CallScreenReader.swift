import AppKit
import CoreGraphics
import ScreenCaptureKit
import Vision

/// Pictures of a call's window, read for their text.
///
/// Needs Screen Recording, which nothing else in Clio does — system audio
/// is a process tap so as not to — and so this is off until Settings ▸
/// Meetings turns it on. A picture is held in memory for as long as it
/// takes to read and is never written anywhere.
public enum CallScreenReader {

    /// Whether Clio may take a picture of another app's window.
    public static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks for Screen Recording: the system's prompt the first time, and
    /// after that nothing — it is granted in System Settings.
    @discardableResult
    public static func requestAccess() -> Bool { CGRequestScreenCaptureAccess() }

    public static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// A window that was read: its title, and its text a line each.
    public struct Reading: Sendable {
        public var title: String
        public var lines: [String]
    }

    /// The longer side of a picture, in pixels, at most: names on a
    /// gallery of tiles are still read at this, and a 6K display's window
    /// is not read at its full size.
    static let longestSide: CGFloat = 2_560

    /// The call windows of the app with that process, on screen now, each
    /// read for its text. Empty when it has none that is a call
    /// (`CallScreen.isCall`), or without the permission.
    public static func read(pid: pid_t, app: CallScreen.App) async -> [Reading] {
        guard isAllowed,
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        else { return [] }
        let windows = content.windows.filter {
            $0.owningApplication?.processID == pid && $0.windowLayer == 0
                && $0.frame.width >= 320 && $0.frame.height >= 200
                && CallScreen.isCall(title: $0.title ?? "", in: app)
        }
        var readings: [Reading] = []
        // Two at most: the call, and the call's second window where it has
        // one. Largest first.
        for window in windows.sorted(by: { $0.frame.width * $0.frame.height > $1.frame.width * $1.frame.height }).prefix(2) {
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let scale = CGFloat(filter.pointPixelScale)
            var width = window.frame.width * scale
            var height = window.frame.height * scale
            let over = max(width, height) / longestSide
            if over > 1 {
                width /= over
                height /= over
            }
            let configuration = SCStreamConfiguration()
            configuration.width = Int(width)
            configuration.height = Int(height)
            configuration.showsCursor = false
            guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter,
                                                                          configuration: configuration)
            else { continue }
            readings.append(Reading(title: window.title ?? "", lines: text(in: image)))
        }
        return readings
    }

    /// The text in a picture, a line of it each, as Vision reads it. No
    /// language correction: these are names.
    static func text(in image: CGImage) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil else { return [] }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }
}

/// Looks at the call for as long as a meeting records: whenever Zoom,
/// Slack or a browser comes to the front, a moment after it has, and then
/// every half minute while it stays there — people join late. Each look
/// is a picture of the app's call window, read for the names of those
/// invited (`CallScreen.seen`).
public final class CallScreenWatcher: @unchecked Sendable {
    /// From an app coming to the front to the picture: its window is
    /// still arriving before that.
    public static let settle: TimeInterval = 1.5
    /// Between pictures while the same app stays in front.
    public static let interval: TimeInterval = 30

    private let attendees: [MeetingAttendee]
    private let lock = NSLock()
    private var found: [String] = []       // under `lock`
    private var taken = 0                  // under `lock`
    private var task: Task<Void, Never>?

    public init(attendees: [MeetingAttendee]) {
        self.attendees = attendees.filter { $0.personName != nil }
    }

    public func start() {
        guard task == nil, !attendees.isEmpty else { return }
        task = Task.detached(priority: .utility) { [weak self] in
            var front: pid_t?
            var due = Date.distantFuture
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, CallScreenReader.isAllowed else { continue }
                // Everyone invited has been seen: nothing left to find.
                if self.seen.count == self.attendees.count { return }
                let app = await MainActor.run { () -> (pid: pid_t, kind: CallScreen.App)? in
                    guard let app = NSWorkspace.shared.frontmostApplication,
                          let kind = CallScreen.app(bundleID: app.bundleIdentifier ?? "") else { return nil }
                    return (app.processIdentifier, kind)
                }
                guard let app else {
                    front = nil
                    continue
                }
                let now = Date()
                if front != app.pid {
                    front = app.pid
                    due = now.addingTimeInterval(Self.settle)
                }
                guard now >= due else { continue }
                due = now.addingTimeInterval(Self.interval)
                let readings = await CallScreenReader.read(pid: app.pid, app: app.kind)
                guard !readings.isEmpty else { continue }
                self.add(CallScreen.seen(in: readings.flatMap(\.lines), among: self.attendees))
            }
        }
    }

    private func add(_ names: [String]) {
        lock.withLock {
            taken += 1
            for name in names where !found.contains(name) { found.append(name) }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
    }

    /// Those invited who have been seen so far.
    public var seen: [String] { lock.withLock { found } }

    /// How many pictures found a call window: for the report.
    public var pictures: Int { lock.withLock { taken } }
}

/// The instrument: what a picture of the call's window is read as, now.
///
///     open -n -W --env CLIO_CALL_SCREEN=1 --stderr /tmp/screen.txt /Applications/Clio.app; cat /tmp/screen.txt
///
/// Every running Zoom, Slack and browser, in front or not: the titles of
/// its windows and whether each is taken for a call, and for those that
/// are, every line of text read. Through `open`, because run from a shell
/// the Screen Recording permission asked about is the terminal's.
public enum CallScreenProbe {
    @MainActor
    public static func run(names: [String] = []) async -> String {
        guard CallScreenReader.isAllowed else {
            CallScreenReader.requestAccess()
            return "[screen] FAILED: Clio has no Screen Recording permission "
                + "(System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording)"
        }
        var out: [String] = []
        let attendees = names.map { MeetingAttendee(name: $0) }
        let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        for app in NSWorkspace.shared.runningApplications {
            guard let kind = CallScreen.app(bundleID: app.bundleIdentifier ?? "") else { continue }
            out.append("[screen] \(app.bundleIdentifier ?? "?") (\(kind.rawValue))")
            for window in content?.windows ?? []
            where window.owningApplication?.processID == app.processIdentifier && window.windowLayer == 0 {
                let title = window.title ?? ""
                out.append("[screen]   window \"\(title)\" \(Int(window.frame.width))×\(Int(window.frame.height))"
                           + " → \(CallScreen.isCall(title: title, in: kind) ? "a call" : "not a call")")
            }
            let began = Date()
            for reading in await CallScreenReader.read(pid: app.processIdentifier, app: kind) {
                out.append("[screen]   read \"\(reading.title)\": \(reading.lines.count) lines in "
                           + String(format: "%.2f s", Date().timeIntervalSince(began)))
                out += reading.lines.map { "[screen]     \($0)" }
                if !attendees.isEmpty {
                    out.append("[screen]   seen: "
                               + CallScreen.seen(in: reading.lines, among: attendees).joined(separator: "; "))
                }
            }
        }
        return out.isEmpty ? "[screen] no Zoom, Slack or browser is running" : out.joined(separator: "\n")
    }
}
