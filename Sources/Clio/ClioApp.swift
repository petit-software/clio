import AppKit
import SwiftUI
import ClioCore
import ClioUI

@main
struct ClioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // The menu bar item is AppKit, owned by the delegate — see
        // MenuBarController for why it is not a MenuBarExtra.
        Settings {
            SettingsView(coordinator: delegate.coordinator)
                .onAppear {
                    delegate.coordinator.permissions.refresh()
                    // Calendar access granted in System Settings reaches
                    // the Day View tab only if it is read again.
                    delegate.coordinator.calendar.refresh()
                }
        }
        // File ▸ Import Recording…, in the menu bar Clio has while its
        // window is open — the only place it is offered; a recording
        // dropped on the window does the same.
        .commands {
            CommandGroup(replacing: .newItem) {
                if delegate.coordinator.importStatus != nil {
                    Button("Stop Importing") { delegate.coordinator.cancelImport() }
                } else {
                    Button("Import Recording…") { delegate.coordinator.chooseRecordingToImport() }
                }
            }
        }
    }
}

/// Owns the coordinator, the menu bar item and the intro window.
///
/// The coordinator lives here rather than in `@State` on the App so that
/// `applicationWillTerminate` can shut it down — settings are debounced, and a
/// quit inside the debounce window would otherwise lose the last change.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    // No updater in the overlay tool modes. Starting Sparkle from a bare
    // `swift run` binary puts up its first-launch permission alert, and that
    // alert is modal: it blocks the main actor, and with it every timed step
    // the sequence tool takes.
    let coordinator = AppCoordinator(updates: AppDelegate.isOverlayTool ? nil : UpdateManager())

    private static var isOverlayTool: Bool {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        return env["CLIO_OVERLAY_DUMP"] != nil || env["CLIO_OVERLAY_SHOW"] != nil
            || env["CLIO_INTRO_SHOW"] != nil || env["CLIO_SETTINGS_SHOW"] != nil
            || env["CLIO_MENU_SHOW"] != nil || env["CLIO_MEETING_SHOW"] != nil
            || env["CLIO_OFFER_SHOW"] != nil || env["CLIO_LIBRARY_SHOW"] != nil
            || env["CLIO_MARKDOWN_CHECK"] != nil || env["CLIO_DAY_SHOW"] != nil
        #else
        return false
        #endif
    }
    private var isMenuTool: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["CLIO_MENU_SHOW"] != nil
        #else
        false
        #endif
    }
    private let intro = IntroWindowController()
    private var menuBar: MenuBarController?
    #if DEBUG
    private var overlayPreview: OverlayController?
    #endif

    /// The tools' appearance: CLIO_OVERLAY_DARK forces dark, and
    /// CLIO_OVERLAY_LIGHT light — for a Mac that is itself set to dark.
    private static func applyToolAppearance() {
        let env = ProcessInfo.processInfo.environment
        if env["CLIO_OVERLAY_DARK"] != nil {
            NSApp.appearance = NSAppearance(named: .darkAqua)
        } else if env["CLIO_OVERLAY_LIGHT"] != nil {
            NSApp.appearance = NSAppearance(named: .aqua)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hammer the recorder against the machine's microphones and quit. Not
        // DEBUG-only: it has to run from the signed bundle, which is the
        // only process allowed the microphone, and the bundle is a release
        // build.
        //
        // Each microphone in turn, not just the configured one: a fault that
        // belongs to one device is invisible from another, and a run against
        // the configured microphone alone was once clean on a machine where
        // three inputs out of five could not record.
        if let count = ProcessInfo.processInfo.environment["CLIO_RECORDER_STRESS"].flatMap(Int.init) {
            Task { @MainActor in
                // CLIO_RECORDER_STRESS_ALL=1 adds the microphones that
                // cannot be opened without somebody noticing: Bluetooth
                // headsets, and an iPhone. Ask whoever is wearing them first.
                let everything = ProcessInfo.processInfo
                    .environment["CLIO_RECORDER_STRESS_ALL"] != nil
                let (devices, skipped, failures, timings) =
                    await AudioRecorder.sweep(cycles: count, everything: everything)
                let swept = "\(count) cycles × \(devices.count) inputs"
                    + (skipped.isEmpty ? "" : ", NOT opened: \(skipped.joined(separator: ", "))")
                let outcome = failures.isEmpty
                    ? "[recorder stress] \(swept): no failures\n"
                    : "[recorder stress] \(swept), \(failures.count) failed:\n"
                        + failures.joined(separator: "\n") + "\n"
                let report = timings.map { "[recorder stress] \($0)\n" }.joined() + outcome
                FileHandle.standardError.write(Data(report.utf8))
                exit(failures.isEmpty ? 0 : 1)
            }
            return
        }
        // The distances between the voices Clio has kept, for moving the
        // matcher's thresholds on real data. Reads the store; changes nothing.
        if ProcessInfo.processInfo.environment["CLIO_VOICEPRINT_REPORT"] != nil {
            Task { @MainActor in
                let report = await VoiceMemory().report()
                FileHandle.standardError.write(Data((report + "\n").utf8))
                exit(0)
            }
            return
        }

        // Today's calendar as the call watch reads it: which events it would
        // announce, and why not the others. From the bundle — the calendar
        // permission is the bundle's.
        if ProcessInfo.processInfo.environment["CLIO_CALENDAR_REPORT"] != nil {
            Task { @MainActor in
                let report = MeetingCalendar().report()
                FileHandle.standardError.write(Data((report + "\n").utf8))
                exit(0)
            }
            return
        }

        // Ask whether a tap is allowed to hear: the probe a silent meeting
        // runs, alone. From the bundle — the permission is the bundle's.
        if ProcessInfo.processInfo.environment["CLIO_SYSTEM_AUDIO_PROBE"] != nil {
            Task { @MainActor in
                let started = Date()
                let result = await SystemAudioProbe.run()
                FileHandle.standardError.write(Data(String(
                    format: "[system audio probe] %@ after %.2f s\n",
                    "\(result)", Date().timeIntervalSince(started)).utf8))
                exit(result == .allowed ? 0 : 1)
            }
            return
        }

        // Listen to system audio through the meeting tap and quit. Not
        // DEBUG-only, for the reason the stress is not: the permission is
        // the signed bundle's.
        if let seconds = ProcessInfo.processInfo.environment["CLIO_SYSTEM_AUDIO_TEST"]
            .flatMap(Double.init) {
            let out = ProcessInfo.processInfo.environment["CLIO_SYSTEM_AUDIO_OUT"]
                .map { URL(fileURLWithPath: $0) }
            Task { @MainActor in
                let flip = ProcessInfo.processInfo.environment["CLIO_SYSTEM_AUDIO_FLIP_RATE"] != nil
                let report = await SystemAudioRecorder.check(seconds: seconds, writingTo: out,
                                                             flipRate: flip)
                FileHandle.standardError.write(Data((report + "\n").utf8))
                exit(report.contains("heard sound: yes") ? 0 : 1)
            }
            return
        }
        // A real meeting, recorded and transcribed, then quit.
        if let seconds = ProcessInfo.processInfo.environment["CLIO_MEETING_TEST"]
            .flatMap(Double.init) {
            Task { @MainActor in
                let report = await coordinator.runMeetingCheck(seconds: seconds)
                FileHandle.standardError.write(Data((report + "\n").utf8))
                // As quitting does: a model left loaded aborts at exit.
                await coordinator.unloadSummaryModelsBeforeQuitting(within: 5)
                exit(report.contains("FAILED") ? 1 : 0)
            }
            return
        }
        // Summarize Again on one meeting file, with the model Settings names,
        // then quit. From the bundle, like the meeting test: the summary
        // model is chosen by the settings the signed bundle reads.
        if let path = ProcessInfo.processInfo.environment["CLIO_SUMMARIZE"] {
            Task { @MainActor in
                let report = await coordinator.runSummaryCheck(
                    file: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
                FileHandle.standardError.write(Data((report + "\n").utf8))
                // As quitting does: a model left loaded aborts at exit.
                await coordinator.unloadSummaryModelsBeforeQuitting(within: 5)
                exit(report.contains("FAILED") ? 1 : 0)
            }
            return
        }
        // What a picture of each call window is read as, now; with names
        // in it, comma-separated, which of them were found.
        if let names = ProcessInfo.processInfo.environment["CLIO_CALL_SCREEN"] {
            Task { @MainActor in
                let people = names == "1" ? [] : names.components(separatedBy: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                let report = await CallScreenProbe.run(names: people)
                FileHandle.standardError.write(Data((report + "\n").utf8))
                exit(report.contains("FAILED") ? 1 : 0)
            }
            return
        }
        // What a call's window says, for that many seconds: every element
        // whose text changed, to a file, and who was read as on the call
        // and as speaking. Run during a Zoom call.
        if let seconds = ProcessInfo.processInfo.environment["CLIO_CALL_DUMP"].flatMap(Int.init) {
            let env = ProcessInfo.processInfo.environment
            let file = URL(fileURLWithPath: ((env["CLIO_CALL_DUMP_OUT"] ?? "/tmp/clio-call-dump.txt") as NSString)
                .expandingTildeInPath)
            let enhanced = env["CLIO_CALL_ENHANCED"] != nil
            DispatchQueue.global(qos: .userInitiated).async {
                // CLIO_CALL_APP=meet or slack; Zoom without it.
                let source = env["CLIO_CALL_APP"].flatMap(CallSource.init(rawValue:)) ?? .zoom
                let report = CallWindowProbe.run(seconds: seconds, source: source,
                                                 enhanced: enhanced, to: file)
                FileHandle.standardError.write(Data((report + "\n").utf8))
                exit(report.contains("FAILED") ? 1 : 0)
            }
            return
        }
        // The voices of one meeting file named again from its transcript,
        // and printed; CLIO_NAME_VOICES_WRITE=1 puts them in the file.
        if let path = ProcessInfo.processInfo.environment["CLIO_NAME_VOICES"] {
            Task { @MainActor in
                let report = await coordinator.runVoiceNamingCheck(
                    file: URL(fileURLWithPath: (path as NSString).expandingTildeInPath),
                    write: ProcessInfo.processInfo.environment["CLIO_NAME_VOICES_WRITE"] != nil)
                FileHandle.standardError.write(Data((report + "\n").utf8))
                await coordinator.unloadSummaryModelsBeforeQuitting(within: 5)
                exit(report.contains("FAILED") ? 1 : 0)
            }
            return
        }
        #if DEBUG
        // The meeting window, filled with a meeting that never happened, in
        // the state named: recording, finishing, finished, silent.
        if let which = ProcessInfo.processInfo.environment["CLIO_MEETING_SHOW"] {
            NSApp.setActivationPolicy(.accessory)
            Self.applyToolAppearance()
            coordinator.showSimulatedMeeting(which)
            return
        }
        // Every Markdown editing rule, through a real text view; then quit.
        if ProcessInfo.processInfo.environment["CLIO_MARKDOWN_CHECK"] != nil {
            NSApp.setActivationPolicy(.accessory)
            let results = MarkdownEditorCheck.run()
            exit(results.contains { $0.hasPrefix("FAIL") } ? 1 : 0)
        }
        // The library window on sample meetings; "live" adds a recording.
        if let which = ProcessInfo.processInfo.environment["CLIO_LIBRARY_SHOW"] {
            Self.applyToolAppearance()
            coordinator.showSimulatedLibrary(which)
            return
        }
        // The day view's card on a made-up day, until closed.
        if ProcessInfo.processInfo.environment["CLIO_DAY_SHOW"] != nil {
            NSApp.setActivationPolicy(.accessory)
            Self.applyToolAppearance()
            coordinator.showSimulatedDay()
            // CLIO_DAY_OFFER=calendar|call|countdown: one of the meeting
            // cards a moment later, to see it against the day view.
            if let kind = ProcessInfo.processInfo.environment["CLIO_DAY_OFFER"]
                .flatMap(AppCoordinator.OfferPreview.init) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [coordinator] in
                    coordinator.previewOffer(kind)
                }
            }
            return
        }
        // The card offered when a call starts, top right.
        if ProcessInfo.processInfo.environment["CLIO_OFFER_SHOW"] != nil {
            NSApp.setActivationPolicy(.accessory)
            Self.applyToolAppearance()
            if ProcessInfo.processInfo.environment["CLIO_OFFER_SHOW"] == "click" {
                coordinator.clickSimulatedOffer()
            } else {
                coordinator.showSimulatedOffer()
            }
            return
        }
        // Render the overlay states and quit, without starting the app proper.
        if let directory = ProcessInfo.processInfo.environment["CLIO_OVERLAY_DUMP"] {
            OverlayDump.write(to: URL(fileURLWithPath: directory))
            NSApp.terminate(nil)
            return
        }
        // Shows the panel and stays up, so glass can be judged on screen.
        if let state = ProcessInfo.processInfo.environment["CLIO_OVERLAY_SHOW"] {
            overlayPreview = OverlayDump.show(state: state)
            return
        }
        // The intro card on screen, alone. Previews show its layout; the
        // window's own corners and shadow can only be judged here. The
        // coordinator is real but not started, so the permission rows show
        // this Mac's actual state and a download actually downloads.
        if let which = ProcessInfo.processInfo.environment["CLIO_INTRO_SHOW"] {
            NSApp.setActivationPolicy(.accessory)
            Self.applyToolAppearance()
            // `downloading` and `waiting` are the setup step mid-download,
            // on a simulated coordinator: this Mac has a model already.
            if which == "downloading" || which == "waiting" {
                intro.showSimulated(which) { NSApp.terminate(nil) }
                return
            }
            intro.show(coordinator: coordinator,
                       startingAt: which == "setup" ? .setup : .welcome) {
                NSApp.terminate(nil)
            }
            return
        }
        // The Settings window, alone.
        if ProcessInfo.processInfo.environment["CLIO_SETTINGS_SHOW"] != nil {
            NSApp.setActivationPolicy(.accessory)
            Self.applyToolAppearance()
            // Through the Settings scene, as the menu opens it. A beat after launch, since the scene is not in the responder
            // chain until SwiftUI has finished setting up.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MenuBarController.openSettings()
            }
            return
        }
        #endif

        // Belt and braces: Info.plist carries LSUIElement, but a `swift run`
        // build has no bundle and would otherwise show a Dock icon.
        NSApp.setActivationPolicy(.accessory)

        coordinator.start()

        #if DEBUG
        // Before the menu exists: it reads the app's appearance once, when
        // it is built — see MenuBarController.
        if ProcessInfo.processInfo.environment["CLIO_MENU_SHOW"] != nil,
           ProcessInfo.processInfo.environment["CLIO_OVERLAY_DARK"] != nil {
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        #endif

        menuBar = MenuBarController(coordinator: coordinator) { [weak self] in self?.showSetup() }
        #if DEBUG
        // One of the Developer section's previews, without the click:
        // dictation, nothing, error, call, calendar, countdown, welcome, setup, day.
        if let which = ProcessInfo.processInfo.environment["CLIO_PREVIEW"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self else { return }
                switch which {
                case "dictation": self.coordinator.previewDictation()
                case "nothing": self.coordinator.previewNothingHeard()
                case "error": self.coordinator.previewDictationError()
                case "welcome": self.coordinator.showIntro?(.welcome)
                case "setup": self.coordinator.showIntro?(.setup)
                case "day": self.coordinator.showDay()
                default:
                    if let kind = AppCoordinator.OfferPreview(rawValue: which) {
                        self.coordinator.previewOffer(kind)
                    }
                }
            }
        }
        #endif
        // For Settings ▸ Developer: the card at either step, without
        // starting the model download a first launch would.
        coordinator.showIntro = { [weak self] step in
            guard let self else { return }
            self.intro.show(coordinator: self.coordinator, startingAt: step, startsDownload: false)
        }

        #if DEBUG
        // The status menu, opened, so it can be looked at without a mouse.
        if ProcessInfo.processInfo.environment["CLIO_MENU_SHOW"] != nil {
            // Retried for a few seconds: a window coming up at the same
            // moment can dismiss a menu that has just opened.
            func tryToOpen(attempt: Int) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    guard let self else { return }
                    menuBar?.open()
                    if attempt < 6, menuBar?.isOpen != true {
                        tryToOpen(attempt: attempt + 1)
                    }
                }
            }
            tryToOpen(attempt: 1)
        }
        #endif

        // Anything missing that the app cannot work without, and the intro
        // comes up. Skipping it is allowed, so this can happen more than once.
        //
        // Not in the menu tool. The card would activate the app, and the
        // menu is to be seen the way a user sees it: opened over someone
        // else's window, with Clio inactive — which is the state its
        // controls draw in.
        if !coordinator.permissions.allGranted || coordinator.activeModel == nil,
           !isMenuTool {
            intro.show(coordinator: coordinator)
        }
    }

    /// Quitting during a meeting finishes its transcript first — a few
    /// seconds, at most ten — rather than dropping the last thing said.
    /// And a summary model that has been used is freed before the process
    /// exits: left loaded, llama.cpp aborts on the way out.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard coordinator.isMeetingActive || coordinator.hasSummaryModelsLoaded else {
            return .terminateNow
        }
        Task { @MainActor in
            await coordinator.finishMeetingBeforeQuitting(within: 10)
            await coordinator.unloadSummaryModelsBeforeQuitting(within: 5)
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// A `clio://` link: a meeting, a search, or taking notes.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { coordinator.open(url) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.shutDown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// From the menu bar's "Finish Setup…": straight to the setup step,
    /// since whoever is asking has already seen the welcome.
    func showSetup() {
        intro.show(coordinator: coordinator, startingAt: .setup)
    }
}
