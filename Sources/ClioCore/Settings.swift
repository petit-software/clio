import Foundation

/// One typed struct, one JSON file.
///
/// The spec (§6) is explicit about this: Handy lists "settings have become
/// bloated and messy" as tech debt, so there are no scattered UserDefaults
/// keys here. `schemaVersion` is what lets us migrate later without guessing.
public struct Settings: Codable, Equatable, Sendable {
    public var schemaVersion: Int = 1

    // General
    public var hotkey: Hotkey = .defaultHotkey
    /// A second chord that does the same thing. Exists because `fn` is the
    /// natural dictation key on an Apple keyboard and does not exist on
    /// anyone else's: one shortcut for each, both live at once.
    public var secondaryHotkey: Hotkey? = nil
    public var hotkeyMode: HotkeyMode = .pushToTalk
    public var launchAtLogin: Bool = false
    public var showMenuBarIcon: Bool = true

    // Model
    public var activeModelID: String? = nil
    public var keepModelInMemory: Bool = true

    // Audio
    /// `nil` means "system default input".
    public var inputDeviceUID: String? = nil
    public var voiceActivityDetection: Bool = true
    public var vadSensitivity: Double = 0.5
    /// Ten minutes, matching the maximum the Settings stepper offers.
    ///
    /// The recorder preallocates a buffer for this whole duration, so it is
    /// also 36 MB held while recording and a 3.3 ms allocation at hotkey-down
    /// — measured, and invisible beside the 180 ms push-to-talk hold. Being
    /// cut off mid-thought costs more than the memory does.
    public var maxRecordingSeconds: Double = 600

    // Transcription
    /// `nil` means auto-detect.
    public var language: String? = nil
    public var translateToEnglish: Bool = false
    public var customVocabulary: [String] = []
    public var wordReplacements: [WordReplacement] = []

    // Output
    public var outputAction: OutputAction = .pasteAutomatically
    public var injectionMethod: InjectionMethod = .paste
    public var trimTrailingPunctuation: Bool = false
    public var capitalizeFirstLetter: Bool = true
    /// Leave the transcript on the clipboard after pasting it.
    ///
    /// Off by default because pasting borrows the clipboard and puts back what
    /// was there — silently replacing whatever the user had copied is not a
    /// side effect a dictation app should have without being asked.
    public var keepTranscriptOnClipboard: Bool = false

    // Feedback
    public var overlayPosition: OverlayPosition = .bottomCenter
    // The pill's surface — opacity, clear glass, tint, hairline — is not a
    // setting: see PillSurface and PillStyle. Files written while it was
    // still carry pillOpacity, pillClearGlass and pillStyle, which decoding
    // skips like any key it does not know.
    /// How big the pill is drawn. Every dimension in it is a fraction of one
    /// height, so this scales the whole thing — dot, meter, text, ✕ — at once.
    public var pillSize: PillSize = .regular
    public var playSoundOnStart: Bool = true
    public var playSoundOnStop: Bool = true
    public var playSoundOnCancel: Bool = true

    // History
    /// Off by default: dictated text is whatever the user happened to say, so
    /// keeping a log of it on disk is opt-in.
    public var keepHistoryOnDisk: Bool = false

    // Meetings
    /// Where meeting notes are written. Nil is `~/Documents/Clio Meetings`.
    public var meetingsFolderPath: String? = nil
    /// Write a summary when a meeting ends, where there is a model to do it.
    public var meetingSummaries: Bool = true
    /// Which model writes it: the id of an installed language model, or nil
    /// for Apple Intelligence — the model built into macOS 26, which needs
    /// no download and is what everyone starts on.
    public var summaryModelID: String? = nil
    /// What the model is told when it writes a summary, in the user's
    /// words. Empty means Clio's own (`MeetingSummarizer.finalInstructions`),
    /// so a better default in a later version reaches everyone who never
    /// changed it.
    public var summaryPrompt: String = ""
    /// The same for the chat about a meeting: empty means Clio's own
    /// (`MeetingChat.instructions`). Who is asking is said after it either way.
    public var chatPrompt: String = ""
    /// What a summary is set in on its page: the system's font, as the
    /// notes are, or Timeless Text.
    public var summaryFont: SummaryFont = .system
    /// Whether a meeting's audio is kept beside its notes once it is over,
    /// and for how long. Off: it is deleted the moment the meeting ends.
    public var meetingAudio: MeetingAudioRetention = .off
    /// Keep the voices of meetings, to recognise them in later ones. Off,
    /// nothing is kept and nothing kept is consulted.
    public var rememberVoices: Bool = true
    /// Answer other apps on this Mac that ask about the meetings, over
    /// the Model Context Protocol. Off until asked for: it is the one way
    /// anything Clio wrote is read by something that is not Clio.
    public var mcpServer: Bool = false
    public var mcpPort: Int = Int(MCPServer.defaultPort)
    /// Offer to take notes when a call starts during a calendar event.
    public var meetingDetection: Bool = true
    /// Show a meeting that is on two calendars — same name, same times —
    /// once in the library's day. On until turned off.
    public var mergesSameEvents: Bool = true
    /// The meetings taken apart again by hand: `DayAgenda.mergeKey`s.
    public var unmergedEvents: [String] = []
    /// The events kept out of the day's Calendar section, under Hidden:
    /// `DayAgenda.hideKey`s.
    public var hiddenEvents: [String] = []
    /// Read who is on a call, and who is speaking, from the call app's own
    /// window, for the names in the transcript. Zoom's desktop app.
    public var readsCallWindow: Bool = true
    /// Take a picture of the call's window when Zoom, Slack or a browser
    /// comes to the front while a meeting records, and read it for the
    /// names of those invited: who was on the call, for the summary's
    /// Participants. Off until asked for: it needs Screen Recording.
    public var readsCallScreen: Bool = false

    // Day View — the card with the day's events: see DayView.swift.
    /// How long the card stays up, in seconds. Zero: until it is closed.
    public var dayViewSeconds: Double = 4.5
    public var dayViewPosition: DayPanelPosition = .center
    public var dayViewCountdown: DayCountdownStyle = .ring
    public var dayViewLayout: DayLayout = .timeline
    /// Show the day at launch and whenever the Mac wakes. Off until asked
    /// for: a card nobody chose, on every wake, is not what an update to a
    /// dictation app should bring.
    public var dayViewOnWake: Bool = false
    /// Show the day shortly before each meeting starts.
    public var dayViewBeforeMeetings: Bool = false
    /// How many minutes before.
    public var dayViewReminderMinutes: Int = 1

    public init() {}

    /// Every chord that starts a dictation, primary first.
    public var hotkeys: [Hotkey] {
        [hotkey] + (secondaryHotkey.map { [$0] } ?? [])
    }

    /// "⌃; or fn" — for the menu bar and onboarding.
    public var hotkeyDisplayString: String {
        hotkeys.map(\.displayString).joined(separator: " or ")
    }

    /// Decoded field by field, falling back to the default for anything absent
    /// or unreadable.
    ///
    /// Swift's synthesized decoder throws `keyNotFound` for a missing key even
    /// when the property has a default value — the defaults above are used by
    /// `init()` and ignored by decoding. So every field added to this struct
    /// made every existing settings file undecodable, and `SettingsStore` did
    /// the sane thing with a file it could not read: set it aside and start
    /// from defaults. The user lost their shortcut, their model and their
    /// microphone, and the only trace was a `settings.json.corrupt` nobody
    /// looks at. This is not hypothetical; it happened twice during
    /// development, and `schemaVersion` exists precisely so it should not have.
    ///
    /// `try?` rather than `decodeIfPresent` alone, so a value of the wrong
    /// shape — an enum case written by a newer version, say — costs that one
    /// setting rather than all of them.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Settings()

        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? container.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        func readOptional<T: Decodable>(_ key: CodingKeys, _ type: T.Type) -> T? {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? nil
        }

        schemaVersion = read(.schemaVersion, defaults.schemaVersion)

        hotkey = read(.hotkey, defaults.hotkey)
        secondaryHotkey = readOptional(.secondaryHotkey, Hotkey.self)
        hotkeyMode = read(.hotkeyMode, defaults.hotkeyMode)
        launchAtLogin = read(.launchAtLogin, defaults.launchAtLogin)
        showMenuBarIcon = read(.showMenuBarIcon, defaults.showMenuBarIcon)

        activeModelID = readOptional(.activeModelID, String.self)
        keepModelInMemory = read(.keepModelInMemory, defaults.keepModelInMemory)

        inputDeviceUID = readOptional(.inputDeviceUID, String.self)
        // The picker once listed the private device CoreAudio makes for a
        // process that follows the system default, and it could be chosen.
        // It is named after a pid and gone when that process is, so a stored
        // one means what it stood for: the system default.
        if let uid = inputDeviceUID, AudioDevices.isProcessDefaultAggregate(uid: uid) {
            inputDeviceUID = nil
        }
        voiceActivityDetection = read(.voiceActivityDetection,
                                      defaults.voiceActivityDetection)
        vadSensitivity = read(.vadSensitivity, defaults.vadSensitivity)
        maxRecordingSeconds = read(.maxRecordingSeconds, defaults.maxRecordingSeconds)

        language = readOptional(.language, String.self)
        translateToEnglish = read(.translateToEnglish, defaults.translateToEnglish)
        customVocabulary = read(.customVocabulary, defaults.customVocabulary)
        wordReplacements = read(.wordReplacements, defaults.wordReplacements)

        outputAction = read(.outputAction, defaults.outputAction)
        injectionMethod = read(.injectionMethod, defaults.injectionMethod)
        trimTrailingPunctuation = read(.trimTrailingPunctuation,
                                       defaults.trimTrailingPunctuation)
        capitalizeFirstLetter = read(.capitalizeFirstLetter,
                                     defaults.capitalizeFirstLetter)

        overlayPosition = read(.overlayPosition, defaults.overlayPosition)
        pillSize = read(.pillSize, defaults.pillSize)
        playSoundOnStart = read(.playSoundOnStart, defaults.playSoundOnStart)
        playSoundOnStop = read(.playSoundOnStop, defaults.playSoundOnStop)
        playSoundOnCancel = read(.playSoundOnCancel, defaults.playSoundOnCancel)

        keepTranscriptOnClipboard = read(.keepTranscriptOnClipboard,
                                         defaults.keepTranscriptOnClipboard)
        keepHistoryOnDisk = read(.keepHistoryOnDisk, defaults.keepHistoryOnDisk)

        meetingsFolderPath = readOptional(.meetingsFolderPath, String.self)
        meetingSummaries = read(.meetingSummaries, defaults.meetingSummaries)
        summaryPrompt = read(.summaryPrompt, defaults.summaryPrompt)
        chatPrompt = read(.chatPrompt, defaults.chatPrompt)
        summaryFont = read(.summaryFont, defaults.summaryFont)
        rememberVoices = read(.rememberVoices, defaults.rememberVoices)
        meetingAudio = read(.meetingAudio, defaults.meetingAudio)
        mcpServer = read(.mcpServer, defaults.mcpServer)
        mcpPort = read(.mcpPort, defaults.mcpPort)
        summaryModelID = readOptional(.summaryModelID, String.self)
        meetingDetection = read(.meetingDetection, defaults.meetingDetection)
        mergesSameEvents = read(.mergesSameEvents, defaults.mergesSameEvents)
        unmergedEvents = read(.unmergedEvents, defaults.unmergedEvents)
        hiddenEvents = read(.hiddenEvents, defaults.hiddenEvents)
        readsCallWindow = read(.readsCallWindow, defaults.readsCallWindow)
        readsCallScreen = read(.readsCallScreen, defaults.readsCallScreen)

        dayViewSeconds = read(.dayViewSeconds, defaults.dayViewSeconds)
        dayViewPosition = read(.dayViewPosition, defaults.dayViewPosition)
        dayViewCountdown = read(.dayViewCountdown, defaults.dayViewCountdown)
        dayViewLayout = read(.dayViewLayout, defaults.dayViewLayout)
        dayViewOnWake = read(.dayViewOnWake, defaults.dayViewOnWake)
        dayViewBeforeMeetings = read(.dayViewBeforeMeetings, defaults.dayViewBeforeMeetings)
        let minutes = read(.dayViewReminderMinutes, defaults.dayViewReminderMinutes)
        dayViewReminderMinutes = Settings.dayViewReminderChoices.contains(minutes)
            ? minutes : defaults.dayViewReminderMinutes
    }
}

public struct WordReplacement: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var find: String
    public var replace: String

    public init(id: UUID = UUID(), find: String = "", replace: String = "") {
        self.id = id
        self.find = find
        self.replace = replace
    }
}

/// The font a summary is shown in.
public enum SummaryFont: String, Codable, Sendable, CaseIterable {
    /// San Francisco, as everything else in the window.
    case system
    /// Timeless Text, a serif that ships in the app — New York, the
    /// system's, in a build made without it.
    case timeless

    public var label: String {
        switch self {
        case .system: return "San Francisco"
        case .timeless: return "Timeless Text"
        }
    }
}

public enum OutputAction: String, Codable, Sendable, CaseIterable {
    case pasteAutomatically
    case copyOnly

    public var label: String {
        switch self {
        case .pasteAutomatically: return "Paste automatically"
        case .copyOnly: return "Copy to clipboard only"
        }
    }
}

public enum InjectionMethod: String, Codable, Sendable, CaseIterable {
    case paste
    case typeCharacters

    public var label: String {
        switch self {
        case .paste: return "Paste (⌘V)"
        case .typeCharacters: return "Type characters"
        }
    }
}

/// How big the pill is drawn, as a multiple of the design's size.
public enum PillSize: String, Codable, Sendable, CaseIterable {
    case regular
    case large
    case extraLarge

    /// What the design's height is multiplied by.
    public var scale: Double {
        switch self {
        case .regular: return 1
        case .large: return 1.25
        case .extraLarge: return 1.5
        }
    }

    public var label: String {
        switch self {
        case .regular: return "Default"
        case .large: return "1.25×"
        case .extraLarge: return "1.5×"
        }
    }
}

public enum OverlayPosition: String, Codable, Sendable, CaseIterable {
    // Declaration order is what the Settings picker shows, so it reads across
    // the screen rather than in the order the cases happened to be added.
    case none
    case topLeft
    case topCenter
    case topRight
    case bottomLeft
    case bottomCenter
    case bottomRight
    case nearCursor

    public var label: String {
        switch self {
        case .none: return "Hidden"
        case .topLeft: return "Top left"
        case .topCenter: return "Top center"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomCenter: return "Bottom center"
        case .bottomRight: return "Bottom right"
        case .nearCursor: return "Near cursor"
        }
    }
}
