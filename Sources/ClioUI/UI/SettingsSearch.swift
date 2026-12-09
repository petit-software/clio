import SwiftUI

/// What Settings' search finds: an option by the name it has on its pane,
/// and by a few words somebody might type for it instead.
///
/// Written out by hand, pane by pane. The names are the labels in
/// `SettingsView` and `DayViewSettings`, and nothing checks one against the
/// other: an option added or renamed there has to be added or renamed here,
/// or search will not find it — or will find what is no longer there.
struct SettingsOption: Identifiable, Equatable {
    let pane: SettingsPane
    let name: String
    /// Other words for it, never shown.
    var words = ""

    var id: String { pane.rawValue + "/" + name }

    /// The options that answer `query`, best first: every word typed has to
    /// begin a word of the option's name, its other words or its pane's
    /// name. An option whose own name is matched comes before one found by
    /// its other words or its pane; within that, the order of the panes.
    @MainActor
    static func matching(_ query: String) -> [SettingsOption] {
        let typed = fold(query).split(separator: " ")
        guard !typed.isEmpty else { return [] }
        let shown = Set(SettingsPane.groups.joined())
        func begins(_ text: String, _ word: Substring) -> Bool {
            fold(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .contains { $0.hasPrefix(word) }
        }
        var byName: [SettingsOption] = []
        var byWords: [SettingsOption] = []
        for option in all where shown.contains(option.pane) {
            if typed.allSatisfy({ begins(option.name, $0) }) {
                byName.append(option)
            } else if typed.allSatisfy({
                begins(option.name, $0) || begins(option.words, $0) || begins(option.pane.title, $0)
            }) {
                byWords.append(option)
            }
        }
        return byName + byWords
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func options(_ pane: SettingsPane, _ list: [(String, String)]) -> [SettingsOption] {
        list.map { SettingsOption(pane: pane, name: $0.0, words: $0.1) }
    }

    static let all: [SettingsOption] =
        options(.general, [
            ("Shortcut", "hotkey key keyboard fn globe dictation"),
            ("Alternate shortcut", "hotkey key keyboard second"),
            ("Mode", "push to talk toggle hold"),
            ("Launch at login", "startup start open"),
            ("Show icon in menu bar", "status hide"),
            ("Permissions", "microphone accessibility grant privacy"),
        ])
        + options(.model, [
            ("Transcription model", "whisper speech download large turbo"),
            ("Summarization model", "summary apple intelligence gemma qwen gguf llama download"),
            ("Speakers", "diarization voices who spoke names download"),
            ("Recognise voices from earlier meetings", "recognize voiceprint speakers remember"),
            ("Forget All Voices…", "voiceprint delete remove speakers"),
            ("Keep model in memory", "ram load unload residency"),
            ("Add a Model You Have…", "link import local folder gguf"),
            ("Folder", "models disk reveal finder storage"),
        ])
        + options(.audio, [
            ("Microphone", "input device mic"),
            ("Level", "input meter volume loudness"),
            ("Trim silence before transcribing", "quiet pause cut"),
            ("Sensitivity", "silence threshold speech"),
            ("Maximum length", "recording limit duration time"),
        ])
        + options(.feedback, [
            ("Overlay", "pill position corner hidden cursor"),
            ("Size", "pill overlay scale bigger larger"),
            ("Play sound when recording starts", "audio beep chime"),
            ("Play sound when recording stops", "audio beep chime"),
            ("Play sound when cancelled", "audio beep chime"),
            ("Keep history after quitting", "dictations transcripts past"),
            ("Clear History", "dictations transcripts delete remove"),
        ])
        + options(.transcription, [
            ("Language", "auto detect english dutch german french spanish"),
            ("Translate to English", "translation"),
            ("Custom vocabulary", "words terms names spelling prompt"),
        ])
        + options(.output, [
            ("When finished", "paste copy insert"),
            ("Method", "paste type clipboard keystrokes"),
            ("Keep the transcript on the clipboard", "copy pasteboard restore"),
            ("Trim trailing punctuation", "period full stop"),
            ("Capitalize first letter", "capital uppercase"),
        ])
        + options(.meetings, [
            ("Save notes to", "folder location markdown documents"),
            ("Keep meeting audio", "recording m4a delete days"),
            ("Offer to take notes when a call starts", "detect zoom teams card"),
            ("Merge the same event from several calendars", "duplicate calendar events twice unmerge hidden hide"),
            ("Read names from the call window", "zoom google meet slack huddle browser speakers participants who spoke accessibility"),
            ("Read who is on the call from pictures of its window", "screenshot screen recording participants accepted zoom slack huddle browser google meet attendance"),
            ("Write a summary when the meeting ends", "summarize automatically"),
            ("Instructions for the summary", "prompt edit"),
            ("Font", "summary serif timeless new york san francisco typeface"),
            ("Instructions for the chat", "prompt edit ask questions"),
            ("Let other apps on this Mac read your meetings", "mcp server claude address share"),
            ("Calendar", "access permission events invited"),
            ("Call audio", "system audio recording permission others"),
        ])
        + options(.dayview, [
            ("Stays on screen", "seconds duration how long"),
            ("Layout", "timeline list"),
            ("Countdown", "ring border line"),
            ("Position", "corner centre center screen"),
            ("Preview", "show day"),
            ("Show my day on startup and when my Mac wakes", "launch wake unlock automatically"),
            ("Show Day View before meetings", "reminder automatically"),
            ("Show before start", "minutes reminder meetings"),
            ("Calendar access", "permission events privacy"),
        ])
        + options(.about, [
            ("Version", "build number"),
            ("Source", "github code repository"),
            ("Check for updates automatically", "sparkle update"),
            ("Check Now", "update sparkle"),
        ])
        + options(.developer, [
            ("Onboarding", "welcome setup intro preview"),
            ("Dictation pill", "preview nothing heard error"),
            ("Meeting cards", "preview call detected starting ended"),
            ("Call window", "dump zoom meet slack accessibility names speaking"),
        ])
}
