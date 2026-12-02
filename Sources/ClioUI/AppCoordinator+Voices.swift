import Foundation
import ClioCore

/// Whose the voices on a call are: what earlier meetings' voices say, then
/// what the conversation says, and keeping this meeting's for the next.
extension AppCoordinator {

    /// The names for a meeting's voices, as guesses.
    ///
    /// A voice that earlier meetings are sure of — close, heard often,
    /// confirmed by the user more than once — is named from them alone, and
    /// stands in the transcript under that name for the model to read. The
    /// rest are the model's to work out, with whatever weaker likeness
    /// there is given to it as evidence. Without a model, only the first
    /// kind are named.
    func nameVoices(of record: MeetingRecord, _ voices: IdentifiedVoices,
                    with model: (any SummaryLanguageModel)?,
                    ending session: MeetingSession?) async -> [Int: String] {
        var names: [Int: String] = [:]
        var hints: [Int: VoiceMatch] = [:]
        if settingsStore.settings.rememberVoices {
            // Whoever is recording is "Me": not a voice to be recognised.
            let present = record.attendees.filter { !$0.declined && !$0.isMe }
            let matches = await voiceMemory.matches(
                for: voices.samples, space: voices.space,
                meeting: VoiceMemory.key(for: record),
                invited: present.map { $0.personName ?? $0.name }, invitedEmails: present.compactMap(\.email))
            for (voice, match) in matches {
                if match.level == .high { names[voice] = match.name } else { hints[voice] = match }
            }
        }
        var known = record
        for (voice, name) in names { known.name(voice: voice, as: name, confirmed: true) }
        guard let model else {
            // No model to read the conversation; the invitation alone may
            // still leave one voice for one person.
            return names.merging(SpeakerNamer.settle([:], for: known)) { sure, _ in sure }
        }
        await makeRoomForSummary(by: model, ending: session)
        for (voice, name) in await SpeakerNamer.names(for: known, with: model, matches: hints)
        where names[voice] == nil {
            names[voice] = name
        }
        return names
    }

    /// The names of a saved meeting's voices worked out again from its
    /// transcript, by the model Settings names, and printed beside the
    /// guesses the file has: what the model was shown about who each voice
    /// speaks of, what it answered, and what stands after the invitation's
    /// rules. Reads only — unless `write`, when the guesses go into the
    /// file (never over a name the user gave) and the voiceprints follow.
    ///
    ///     CLIO_NAME_VOICES="$HOME/Documents/Clio Meetings/<file>.md" Clio.app/Contents/MacOS/Clio
    public func runVoiceNamingCheck(file: URL, write: Bool) async -> String {
        if library == nil { library = MeetingLibrary(folder: file.deletingLastPathComponent()) }
        guard let library, let record = library.record(at: file) else {
            return "[voices] FAILED: no meeting at \(file.path)"
        }
        guard let model = summaryModel else { return "[voices] FAILED: no summary model" }
        var report: [String] = []
        let before = record.voiceNumbers.map { "\($0): \(record.voices[$0]?.name ?? "—")" }
        report.append("[voices] in the file: " + before.joined(separator: ", "))
        let prompt = SpeakerNamer.prompt(for: record, limit: model.pieceLimit)
        // Whole when it is an excerpt; a transcript given whole is in the file.
        report.append("[voices] prompt, \(prompt.count) characters"
                      + (prompt.count > 20_000 ? ", up to the transcript:" : ":"))
        report.append(prompt.count > 20_000
                      ? prompt.components(separatedBy: "\n\nTranscript:\n").first ?? "" : prompt)
        await makeRoomForSummary(by: model, ending: nil)
        let names = await SpeakerNamer.names(for: record, with: model)
        let after = record.voiceNumbers.map { "\($0): \(names[$0] ?? "—")" }
        report.append("[voices] by \(summaryModelName): " + after.joined(separator: ", "))
        if write {
            var current = library.record(at: file) ?? record
            for voice in current.voiceNumbers where current.voices[voice]?.confirmed != true {
                current.name(voice: voice, as: names[voice] ?? "", confirmed: false)
            }
            do {
                try library.save(current, at: file)
                await voiceMemory.rename(current)
                report.append("[voices] written to the file")
            } catch {
                report.append("[voices] FAILED to write: \(error.localizedDescription)")
            }
        }
        return report.joined(separator: "\n")
    }

    /// A voice was named, or its name taken away, by hand — in a live
    /// meeting or a saved one. The voiceprints kept for the meeting follow.
    public func voicesRenamed(in record: MeetingRecord) {
        Task {
            await voiceMemory.rename(record)
            refreshVoiceCount()
        }
    }

    /// A meeting is being thrown away: its voices are not kept without it.
    public func forgetVoices(ofMeetingAt url: URL) {
        guard let record = library?.record(at: url) else { return }
        forgetVoices(of: record)
    }

    /// The same, for a meeting whose file has already gone.
    func forgetVoices(of record: MeetingRecord) {
        let key = VoiceMemory.key(for: record)
        Task {
            await voiceMemory.forget(meeting: key)
            refreshVoiceCount()
        }
    }

    /// Settings ▸ Model ▸ Speakers: everything kept, gone.
    public func forgetAllVoices() {
        Task {
            await voiceMemory.forgetAll()
            refreshVoiceCount()
        }
    }

    /// For Settings: how many voices are kept, of how many people.
    public func refreshVoiceCount() {
        Task {
            let count = await voiceMemory.count
            let people = await voiceMemory.peopleCount
            rememberedVoices = (count, people)
        }
    }
}
