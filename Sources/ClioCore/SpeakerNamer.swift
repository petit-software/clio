import Foundation

/// The names of the voices on a call, worked out from what was said.
///
/// Diarization gives "Speaker 1" and "Speaker 2"; who they are is in the
/// transcript, when it is anywhere: someone says their own name, or is
/// called by it, or it follows from who was invited. A language model
/// reads for that, the way Biscotti's does. What it finds is a guess
/// — marked as one in the file, shown like any name, and replaced by
/// whatever the user types.
public enum SpeakerNamer {

    /// The rules Biscotti gives its model, in Clio's words: what is said in
    /// the conversation and who was invited are both evidence, and a
    /// speaker the model is not confident of is left out. The first
    /// version here allowed only a self-introduction or a name said right
    /// beside a turn, and forbade everything else; on a scripted call it
    /// named the one who said "this is Karen" and left the one asked
    /// "Daniel, do you want to start?" a number.
    static let instructions = """
        You are given the transcript of a call. "Me" is the person who recorded \
        it. Everyone else is labelled Speaker 1, Speaker 2, and so on. Match \
        each numbered speaker to a real person, using what is said in the \
        transcript and, if one is given, the list of people invited. For example:
        - "Hi, I'm Jeff" or "This is Ana from marketing": the one speaking is \
        Jeff, or Ana.
        - "Jeff, what do you think?" or "Do you want to start, Jeff?": whoever \
        answers next is Jeff.
        - "Thanks for that, Jeff": whoever spoke just before is Jeff.
        - If there is only one numbered speaker, a name "Me" calls them by is \
        their name.
        - Other clues in what people say about themselves and each other.
        If a section "Voices heard before" is given, it compares each \
        speaker's voice with named speakers of earlier calls. It is separate \
        evidence from what is said: when the two agree, that is strong; a \
        voice that is "probably" someone's may be named so when nothing said \
        contradicts it; a voice only "a little like" someone's needs the \
        conversation to agree.
        If a section "Names each speaker says" is given, it lists the people \
        invited whom a speaker mentions by name. A speaker does not say their \
        own name except to introduce themselves: one who says "Jeff's idea" or \
        "I'll ask Jeff" is not Jeff. Never give a speaker a name that section \
        says they are not.
        Not everyone invited comes to the call. Someone spoken of as away \
        ("I'll tell Ana when she gets back") is not one of the speakers.
        When a name you found belongs to someone invited, write it as the list \
        has it, in full. A name that is only talked about ("I spoke to Jeff \
        yesterday") names nobody on the call. "Me" is never one of the numbered \
        speakers: when the name of "Me" is given, no numbered speaker has it, \
        and someone who says that name is talking to "Me", not to another \
        speaker. If you cannot tell who a speaker is with confidence, leave \
        them out.

        Answer with one line for each speaker you identified, in the form
        number | name
        and nothing else: no introduction, no explanation. If you identified \
        none, answer: none
        """

    /// The names a model found, by voice, for the voices that have none the
    /// user gave. Empty when there are no voices to name, or it found none.
    ///
    /// `matches` is what the voices themselves say — which earlier
    /// meetings' voices each resembles — for the model to weigh against
    /// the conversation.
    public static func names(for record: MeetingRecord,
                             with model: any SummaryLanguageModel,
                             matches: [Int: VoiceMatch] = [:]) async -> [Int: String] {
        let open = record.voiceNumbers.filter { record.voices[$0]?.confirmed != true }
        guard !open.isEmpty else { return [:] }
        // What follows with no model asked — the last voice for the last
        // person — leaves it nothing to be asked.
        let follows = settle([:], for: record)
        if open.allSatisfy({ follows[$0] != nil }) { return follows }
        // The voices placed by what they say stand under their names in
        // what the model reads, and it is asked about the rest.
        let placed = bySpeech(in: record)
        var read = record
        for (voice, name) in placed { read.name(voice: voice, as: name, confirmed: true) }
        let asked = open.filter { placed[$0] == nil }
        guard !asked.isEmpty else { return placed }
        let answer: String
        do {
            answer = try await model.respond(instructions: instructions,
                                             prompt: prompt(for: read, limit: model.pieceLimit,
                                                            matches: matches.filter { asked.contains($0.key) }))
        } catch {
            return settle([:], for: record)
        }
        return settle(parse(MeetingSummarizer.clean(answer), voices: Set(asked)), for: record)
    }

    /// The voices of `record` without a name the user gave that what they
    /// say places (`SpeakerRoster.bySpeech`).
    static func bySpeech(in record: MeetingRecord) -> [Int: String] {
        var known: [Int: String] = [:]
        for voice in record.voiceNumbers {
            if let named = record.voices[voice], named.confirmed { known[voice] = named.name }
        }
        let roster = SpeakerRoster(record)
        return roster.bySpeech(known: known, voices: record.voiceNumbers,
                               ruledOut: roster.spokenOf(by: spoken(in: record)))
    }

    /// A model's guesses, held to the invitation (`SpeakerRoster.settle`):
    /// never the name of whoever is recording, nobody uninvited while
    /// there are no more voices than people invited, and the last voice
    /// given to the last person. With no guesses at all it is that last
    /// rule alone, which needs no model.
    public static func settle(_ guesses: [Int: String], for record: MeetingRecord) -> [Int: String] {
        var known: [Int: String] = [:]
        for voice in record.voiceNumbers {
            if let named = record.voices[voice], named.confirmed { known[voice] = named.name }
        }
        let roster = SpeakerRoster(record)
        return roster.settle(guesses, known: known, voices: record.voiceNumbers,
                             ruledOut: roster.spokenOf(by: spoken(in: record)))
    }

    /// What each voice said, for `SpeakerRoster.spokenOf`.
    static func spoken(in record: MeetingRecord) -> [(voice: Int, text: String)] {
        record.lines.compactMap { line in
            guard line.speaker == .others, let voice = line.voice else { return nil }
            return (voice, line.text)
        }
    }

    /// Those invited, then the transcript with the voices as numbers —
    /// whatever names are guessed already are left out of it, so a wrong
    /// guess is not read back as evidence. Who each voice speaks of by
    /// name is read from the whole transcript and said apart. The
    /// transcript itself is cut to `limit`, its start and its end kept
    /// (`cut`).
    public static func prompt(for record: MeetingRecord, limit: Int,
                       matches: [Int: VoiceMatch] = [:]) -> String {
        var numbered = record
        for voice in record.voiceNumbers where record.voices[voice]?.confirmed != true {
            numbered.name(voice: voice, as: "", confirmed: true)
        }
        var parts: [String] = []
        // Those invited, less whoever is recording, who is said apart: in
        // one list, "Bart" is a name for a voice like any other.
        let roster = SpeakerRoster(record)
        if let me = roster.me { parts.append("\"Me\" is: \(me)") }
        if !roster.others.isEmpty {
            parts.append("Invited: " + String(roster.others.joined(separator: ", ").prefix(MeetingSummarizer.attendeesLimit)))
        }
        if !matches.isEmpty {
            let lines = matches.keys.sorted().map { voice in
                "\(MeetingRecord.placeholder(voice)): " + describe(matches[voice]!)
            }
            parts.append("Voices heard before:\n" + lines.joined(separator: "\n"))
        }
        let spokenOf = roster.spokenOf(by: spoken(in: record))
        let says = record.voiceNumbers
            .filter { record.voices[$0]?.confirmed != true }
            .compactMap { voice -> String? in
                guard let people = spokenOf[voice], !people.isEmpty else { return nil }
                let names = people.sorted().map { roster.others[$0] }
                return "\(MeetingRecord.placeholder(voice)) says the name of "
                    + names.joined(separator: ", ") + ": so is not "
                    + (names.count == 1 ? names[0] : "any of them") + "."
            }
        if !says.isEmpty {
            parts.append("Names each speaker says:\n" + says.joined(separator: "\n"))
        }
        parts.append("Transcript:\n" + evidence(in: numbered, roster: roster, limit: max(1_000, limit)))
        return parts.joined(separator: "\n\n")
    }

    /// How long a transcript is given whole. Longer, with an invitation to
    /// look names up from, it is given as its start and then only the
    /// places a name is said.
    static let wholeLimit = 8_000

    /// What of the transcript the model reads.
    ///
    /// A short one whole. A long one — an hour and a half is 58,000
    /// characters — with nine tenths of it about something else, was read
    /// badly: Gemma 3 12B had "please Alessandro, mic is yours" followed
    /// by a voice presenting for half an hour, "Good work Alessandro"
    /// after it, and "I'll talk to Jessica when she gets back" from the
    /// other voice, and named the presenter Jessica. So a long transcript
    /// is its start, where people greet each other, then every line in
    /// which someone invited is named, with the line before it and the
    /// line after — who was asked, and who answered. With nobody invited
    /// there are no names to look for, and it is cut instead (`cut`).
    static func evidence(in record: MeetingRecord, roster: SpeakerRoster, limit: Int) -> String {
        let whole = record.transcriptText
        let names = roster.calledNames
        guard whole.count > min(wholeLimit, limit), !names.isEmpty else { return cut(whole, to: limit) }

        let lines = MeetingMarkdown.paragraphs(record.lines)
        func says(_ text: String) -> Bool {
            text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains {
                $0.first?.isUppercase == true
                    && SpeakerRoster.tokens(String($0)).first.map(names.contains) == true
            }
        }
        var wanted = Set<Int>()
        var said = Set<Int>()
        var length = 0
        // The start, whole lines, up to a quarter of what a short
        // transcript may be.
        for (index, line) in lines.enumerated() {
            length += line.text.count
            if length > wholeLimit / 4 { break }
            wanted.insert(index)
        }
        for (index, line) in lines.enumerated() where says(line.text) {
            said.insert(index)
            wanted.formUnion([index - 1, index, index + 1].filter(lines.indices.contains))
        }
        var out: [String] = []
        var last = -1
        for index in wanted.sorted() {
            if index != last + 1 { out.append("[…]") }
            last = index
            let line = lines[index]
            // A line that names someone is kept nearly whole; its
            // neighbours are there for who spoke, and a little of what.
            let text = said.contains(index) ? clipped(line.text, to: 600, around: names)
                                            : clipped(line.text, to: 160, around: [])
            out.append("[\(line.timestamp)] \(record.label(for: line)): \(text)")
        }
        if last != lines.count - 1 { out.append("[…]") }
        return cut(out.joined(separator: "\n"), to: limit)
    }

    /// A long line shortened: its start, or — when it says one of `names`
    /// past that — the stretch around the first name it says.
    static func clipped(_ text: String, to limit: Int, around names: Set<String>) -> String {
        guard text.count > limit else { return text }
        var from = text.startIndex
        if !names.isEmpty {
            var index = text.startIndex
            while index < text.endIndex {
                let rest = text[index...]
                let word = rest.prefix(while: { $0.isLetter || $0.isNumber })
                if word.isEmpty { index = text.index(after: index); continue }
                if word.first?.isUppercase == true,
                   SpeakerRoster.tokens(String(word)).first.map(names.contains) == true {
                    let offset = text.distance(from: text.startIndex, to: index)
                    if offset > limit / 2 {
                        from = text.index(text.startIndex, offsetBy: offset - limit / 2)
                    }
                    break
                }
                index = text.index(index, offsetBy: word.count)
            }
        }
        let piece = text[from...].prefix(limit)
        return (from > text.startIndex ? "… " : "") + piece + (piece.endIndex < text.endIndex ? " …" : "")
    }

    /// A transcript too long for one request, as its start and its end:
    /// three quarters from the start, where people greet each other, and
    /// the rest from the end, where they thank each other by name — on a
    /// long call "Good work, Alessandro" was the last thing said, and the
    /// first `limit` characters alone never reached it. Cut at line ends.
    static func cut(_ transcript: String, to limit: Int) -> String {
        guard transcript.count > limit else { return transcript }
        let lines = transcript.components(separatedBy: "\n")
        var head: [String] = [], tail: [String] = []
        var room = limit * 3 / 4
        var first = 0
        while first < lines.count, lines[first].count + 1 <= room {
            head.append(lines[first]); room -= lines[first].count + 1; first += 1
        }
        room += limit / 4
        var last = lines.count - 1
        while last >= first, lines[last].count + 1 <= room {
            tail.insert(lines[last], at: 0); room -= lines[last].count + 1; last -= 1
        }
        // Nothing fit whole: the old cut, mid-line, is better than nothing.
        if head.isEmpty, tail.isEmpty { return String(transcript.prefix(limit)) }
        return (head + ["[…]"] + tail).joined(separator: "\n")
    }

    /// A match as a sentence the model can weigh.
    static func describe(_ match: VoiceMatch) -> String {
        let meetings = "\(match.meetings) earlier \(match.meetings == 1 ? "call" : "calls")"
        switch match.level {
        case .high:
            return "the voice is almost certainly \(match.name)'s (\(meetings))."
        case .medium:
            return "the voice is probably \(match.name)'s (\(meetings))."
        case .low:
            return "the voice is a little like \(match.name)'s; not enough on its own."
        case .ambiguous:
            return "the voice is like those of " + match.names.joined(separator: " and ")
                + "; the conversation has to say which."
        }
    }

    /// "2 | Ana Ruiz" → [2: "Ana Ruiz"]. Forgiving of "Speaker 2 | Ana" and
    /// of Markdown around either side; strict about everything else: a
    /// number that is no voice, a name that is no name, and one name given
    /// to two voices — which is wrong about at least one of them — are all
    /// left out.
    static func parse(_ answer: String, voices: Set<Int>) -> [Int: String] {
        var found: [Int: String] = [:]
        for line in answer.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let digits = parts[0].filter(\.isNumber)
            guard let voice = Int(digits), voices.contains(voice), found[voice] == nil else { continue }
            let name = MeetingRecord.cleanName(
                parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " `\"'“”").union(.whitespaces)))
            let lowered = name.lowercased()
            guard !name.isEmpty, name.count <= 40, name.contains(where: \.isLetter),
                  !["none", "unknown", "n/a", "?"].contains(lowered),
                  !lowered.hasPrefix("unknown"), !lowered.hasPrefix("not ") else { continue }
            found[voice] = name
        }
        var counts: [String: Int] = [:]
        for name in found.values { counts[name.lowercased(), default: 0] += 1 }
        return found.filter { counts[$0.value.lowercased()] == 1 }
    }
}
