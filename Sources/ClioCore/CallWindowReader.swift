import AppKit
import ApplicationServices

/// Reads a call app's window through the Accessibility API: the text of
/// its elements, and nothing else. Never clicks, never changes anything in
/// the other app, and reads nothing unless Clio already has the
/// Accessibility permission dictation asks for — it never asks.
public enum CallWindowReader {

    /// One look at a source: the first of its apps that is running and
    /// has a call to read. Blocking: off the main thread.
    public static func scan(_ source: CallSource, enhanced: Bool = false) -> CallScan {
        for bundleID in source.bundleIDs {
            guard let pid = process(bundleID: bundleID) else { continue }
            let found = source.isWeb
                ? WebCallText.scan(webNodes(pid: pid, address: source.address, enhanced: enhanced),
                                   source.selectors)
                : ZoomWindowText.scan(nodes(pid: pid, enhanced: enhanced))
            if !found.isEmpty { return found }
        }
        return CallScan()
    }

    /// The elements of the web pages in an app's windows — those whose
    /// address has `address` in it, or all of them — with their classes
    /// and where they are.
    ///
    /// A Chromium browser builds its accessibility tree only for something
    /// that asks for one. `AXManualAccessibility` is how an app asks
    /// without posing as a screen reader; `enhanced` sets
    /// `AXEnhancedUserInterface` too, which every tool read for this sets
    /// and which is known to change how windows animate and resize — so
    /// only when asked for. Which of the two Chrome needs is not known
    /// here: `CLIO_CALL_DUMP` is how to find out.
    public static func webNodes(pid: pid_t, address: String?, enhanced: Bool = false) -> [CallWindowNode] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if enhanced {
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        var windows = elements(app, kAXWindowsAttribute)
        if let focused = element(app, kAXFocusedWindowAttribute),
           !windows.contains(where: { CFEqual($0, focused) }) {
            windows.append(focused)
        }
        // The pages: web areas near the top of each window.
        let began = Date()
        var pages: [AXUIElement] = []
        var queue: [(AXUIElement, Int)] = windows.map { ($0, 0) }
        var next = 0
        while next < queue.count, next < 600, Date().timeIntervalSince(began) < 0.2 {
            let (item, depth) = queue[next]
            next += 1
            if string(item, kAXRoleAttribute) == "AXWebArea" {
                if let address {
                    var value: CFTypeRef?
                    AXUIElementCopyAttributeValue(item, "AXURL" as CFString, &value)
                    let url = (value as? URL)?.absoluteString ?? (value as? String) ?? ""
                    guard url.contains(address) || string(item, kAXTitleAttribute).lowercased().contains("meet") else { continue }
                }
                pages.append(item)
                continue
            }
            guard depth < 12 else { continue }
            for child in elements(item, kAXChildrenAttribute) { queue.append((child, depth + 1)) }
        }

        var found: [CallWindowNode] = []
        var walk: [(AXUIElement, Int)] = pages.map { ($0, 0) }
        next = 0
        while next < walk.count, next < webMaxNodes, Date().timeIntervalSince(began) < webDeadline {
            let (item, depth) = walk[next]
            next += 1
            let role = string(item, kAXRoleAttribute)
            var value: CFTypeRef?
            let classes = AXUIElementCopyAttributeValue(item, "AXDOMClassList" as CFString, &value) == .success
                ? (value as? [String]) ?? [] : []
            let text = role == "AXStaticText" ? string(item, kAXValueAttribute) : ""
            // Only what a scan can use: something with classes, or a text.
            if !classes.isEmpty || !text.isEmpty {
                found.append(CallWindowNode(role: role, title: text.isEmpty ? string(item, kAXTitleAttribute) : "",
                                            value: text, depth: depth, classes: classes, frame: frame(of: item)))
            }
            guard depth < 40 else { continue }
            for child in elements(item, kAXChildrenAttribute) { walk.append((child, depth + 1)) }
        }
        return found
    }

    /// A page of a call is tens of thousands of elements; a look reads the
    /// first of them, breadth first, for at most this long.
    static let webMaxNodes = 8_000
    static let webDeadline: TimeInterval = 0.8

    private static func frame(of item: AXUIElement) -> [Double] {
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size,
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return [] }
        var point = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return [] }
        return [point.x, point.y, extent.width, extent.height]
    }

    public static var isAllowed: Bool { AXIsProcessTrusted() }

    /// The running app with that bundle identifier.
    public static func process(bundleID: String) -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first?.processIdentifier
    }

    /// The most elements read in one look, how deep, and for how long.
    /// Every attribute is a round trip to the other app, which is busy
    /// with video: an unbounded walk of a large call takes seconds.
    static let maxNodes = 2_500
    static let maxDepth = 14
    static let deadline: TimeInterval = 0.35

    /// Every element of the app's windows that says anything, breadth
    /// first. Blocking: call it off the main thread.
    ///
    /// The windows, and the focused window beside them: on another Space
    /// the list of windows comes back empty while the focused one still
    /// answers (Nutola found this). `enhanced` sets
    /// `AXEnhancedUserInterface` on the app first — another tool needed it
    /// before Zoom showed who speaks; it changes how the other app behaves,
    /// so it is off unless asked for.
    public static func nodes(pid: pid_t, enhanced: Bool = false) -> [CallWindowNode] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        if enhanced {
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        var roots = elements(app, kAXWindowsAttribute)
        if let focused = element(app, kAXFocusedWindowAttribute),
           !roots.contains(where: { CFEqual($0, focused) }) {
            roots.append(focused)
        }

        let began = Date()
        var found: [CallWindowNode] = []
        var queue: [(AXUIElement, Int, Bool)] = roots.map { ($0, 0, false) }
        var read = 0
        var next = 0
        while next < queue.count, read < maxNodes, Date().timeIntervalSince(began) < deadline {
            let (item, depth, inOutline) = queue[next]
            next += 1
            read += 1
            let role = string(item, kAXRoleAttribute)
            let node = CallWindowNode(role: role,
                                      title: string(item, kAXTitleAttribute),
                                      description: string(item, kAXDescriptionAttribute),
                                      value: string(item, kAXValueAttribute),
                                      depth: depth, inOutline: inOutline)
            if !node.texts.isEmpty { found.append(node) }
            guard depth < maxDepth else { continue }
            let under = inOutline || role == (kAXOutlineRole as String)
            for child in elements(item, kAXChildrenAttribute) { queue.append((child, depth + 1, under)) }
        }
        return found
    }

    private static func string(_ item: AXUIElement, _ attribute: String) -> String {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, attribute as CFString, &value) == .success,
              let text = value as? String else { return "" }
        // A page's whole text can sit in one value; nothing read here is long.
        return text.count > 300 ? "" : text
    }

    private static func elements(_ item: AXUIElement, _ attribute: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, attribute as CFString, &value) == .success,
              let list = value as? [AXUIElement] else { return [] }
        return list
    }

    private static func element(_ item: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}

/// Watches a call's window for as long as a meeting records: a look every
/// 400 ms, on a queue of its own, gathered into a `CallLog`.
public final class CallWindowWatcher: @unchecked Sendable {
    /// Between looks. Nutola's number: quick enough for a two-second turn,
    /// slow enough for an hour of them.
    public static let interval: TimeInterval = 0.4

    private let clock: @Sendable () -> TimeInterval
    /// The source the call was last found in, and when a page was last
    /// looked for: a browser with no call in it is asked rarely.
    private var live: CallSource?
    private var lastWebLook: [CallSource: Date] = [:]
    private var lastFound = Date.distantPast
    private let queue = DispatchQueue(label: "clio.call-window", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var log: CallLog          // on `queue`

    /// `clock` is seconds into the meeting, as its lines are timed.
    public init(me: [String], clock: @escaping @Sendable () -> TimeInterval) {
        self.clock = clock
        // A page is looked at once a second: a mark holds that long.
        self.log = CallLog(hold: 1.2, me: me)
    }

    public func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1, repeating: Self.interval, leeway: .milliseconds(100))
            timer.setEventHandler { [weak self] in self?.look() }
            timer.resume()
            self.timer = timer
        }
    }

    /// A look: at the source the call was found in before, else at each
    /// in turn. A page costs more to read than Zoom's window, so one is
    /// read once a second while it is the call, and looked for every five
    /// while it is not.
    private func look() {
        guard CallWindowReader.isAllowed else { return }
        let now = Date()
        for source in live.map({ [$0] }) ?? CallSource.allCases {
            if source.isWeb {
                guard now.timeIntervalSince(lastWebLook[source] ?? .distantPast) >= (live == source ? 1 : 5)
                else { continue }
                lastWebLook[source] = now
            }
            let scan = CallWindowReader.scan(source)
            guard !scan.isEmpty else { continue }
            live = source
            lastFound = now
            log.add(scan, at: clock())
            return
        }
        // Nothing where the call was: perhaps only put away — or over, and
        // another begun elsewhere. Look everywhere again in a while.
        if live != nil, now.timeIntervalSince(lastFound) > 20 { live = nil }
    }

    public func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
        }
    }

    /// What has been seen so far.
    public var observation: CallObservation { queue.sync { log.observation } }

    /// For the report: looks that found the window, and those that found
    /// somebody marked as speaking.
    public var counts: (looks: Int, withSpeaker: Int) {
        queue.sync { (log.looks, log.looksWithSpeaker) }
    }
}

/// The instrument before the feature: what a call's window really says.
///
///     open -n -W --env CLIO_CALL_DUMP=120 --stderr /tmp/call.txt /Applications/Clio.app; cat /tmp/call.txt
///
/// Looks once a second for that many seconds and writes every element
/// whose text is new since the look before, with the time — so a couple
/// of minutes of a call, with people taking turns, is a record of what the
/// window said about who spoke and when. That record is what
/// `ZoomWindowText` has to be checked against; nothing published says how
/// Zoom shapes its tree, and the strings in it are other tools' reports.
public enum CallWindowProbe {
    public static func run(seconds: Int, source: CallSource = .zoom,
                           enhanced: Bool = false, to file: URL) -> String {
        guard CallWindowReader.isAllowed else {
            return "[call] FAILED: Clio has no Accessibility permission (System Settings ▸ Privacy & Security ▸ Accessibility)"
        }
        guard let bundleID = source.bundleIDs.first(where: { CallWindowReader.process(bundleID: $0) != nil }),
              let pid = CallWindowReader.process(bundleID: bundleID) else {
            return "[call] FAILED: none of \(source.bundleIDs.joined(separator: ", ")) is running"
        }
        var out: [String] = ["# \(source.rawValue) in \(bundleID), \(seconds) s, enhanced: \(enhanced)"]
        var before = Set<String>()
        var log = CallLog(hold: 1.5)
        var mostNodes = 0
        let began = Date()
        for second in 0..<max(1, seconds) {
            let nodes = source.isWeb
                ? CallWindowReader.webNodes(pid: pid, address: source.address, enhanced: enhanced && second == 0)
                : CallWindowReader.nodes(pid: pid, enhanced: enhanced && second == 0)
            mostNodes = max(mostNodes, nodes.count)
            let scan = source.isWeb ? WebCallText.scan(nodes, source.selectors) : ZoomWindowText.scan(nodes)
            log.add(scan, at: Date().timeIntervalSince(began))
            var now = Set<String>()
            for node in nodes {
                let line = "\(String(repeating: " ", count: min(node.depth, 12)))\(node.role)"
                    + (node.inOutline ? " [outline]" : "")
                    + (node.title.isEmpty ? "" : " title=\"\(node.title)\"")
                    + (node.description.isEmpty ? "" : " desc=\"\(node.description)\"")
                    + (node.value.isEmpty ? "" : " value=\"\(node.value)\"")
                    + (node.classes.isEmpty ? "" : " class=\"\(node.classes.joined(separator: " "))\"")
                    // To the nearest ten points: a tile that breathes by a
                    // pixel is not a change worth a line.
                    + (node.frame.count == 4
                       ? " at=\(node.frame.map { String(Int(($0 / 10).rounded()) * 10) }.joined(separator: ","))" : "")
                now.insert(line)
                if !before.contains(line) { out.append("[\(second)s] + \(line)") }
            }
            for line in before.subtracting(now).sorted() { out.append("[\(second)s] - \(line)") }
            if !scan.speaking.isEmpty { out.append("[\(second)s] SPEAKING: \(scan.speaking.joined(separator: ", "))") }
            before = now
            Thread.sleep(forTimeInterval: 1)
        }
        let seen = log.observation
        var report = [
            "[call] \(source.rawValue) in \(bundleID): up to \(mostNodes) elements read in a look",
            "[call] on the call: " + (seen.joined.isEmpty ? "nobody read" : seen.joined.map {
                $0.name + ($0.isMe ? " (me)" : "") }.joined(separator: ", ")),
            "[call] marked speaking in \(log.looksWithSpeaker) of \(log.looks) looks: "
                + (seen.spoke.isEmpty ? "nobody" : Array(Set(seen.spoke.map(\.name))).sorted().joined(separator: ", ")),
        ]
        do {
            try out.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
            report.append("[call] \(out.count) lines written to \(file.path)")
        } catch {
            report.append("[call] FAILED to write \(file.path): \(error.localizedDescription)")
        }
        return report.joined(separator: "\n")
    }
}
