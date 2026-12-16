import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// A language model that can answer one prompt, for the summarizer.
///
/// Two of them: the model built into macOS (`SystemSummaryModel`) and a
/// downloaded GGUF run by llama.cpp (`LocalSummaryModel`). The summarizer
/// does not care which; it only needs to know how much it may send at once.
public protocol SummaryLanguageModel: Sendable {
    /// Characters of transcript per request, leaving room for the
    /// instructions and the answer.
    var pieceLimit: Int { get }
    /// One answer to one prompt. Nothing carries over between calls.
    func respond(instructions: String, prompt: String) async throws -> String
}

/// A summary of a meeting, written by a language model on this Mac.
///
/// By default that is Apple's on-device model: nothing to fetch, nothing
/// leaves the Mac, and on a Mac without Apple Intelligence the meeting simply
/// has no summary. Its context is about four thousand tokens, so a long
/// transcript is summarised a piece at a time and the pieces combined — with
/// the user's own notes, which say what mattered, given the final word. A
/// downloaded model holds the whole transcript of most meetings, so it
/// usually writes the summary from all of it in one go.
public enum MeetingSummarizer {

    /// Whether this Mac has the built-in model, right now.
    public static var isAvailable: Bool { SystemSummaryModel.isAvailable }

    /// The built-in model, where there is one.
    public static var system: (any SummaryLanguageModel)? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), SystemLanguageModel.default.isAvailable {
            return SystemSummaryModel()
        }
        #endif
        return nil
    }

    /// The most transcript summarized in one request, whatever the model
    /// could hold: about twenty minutes of talk.
    static let wholeLimit = 12_000

    /// The built-in model's piece: about 1,500 tokens.
    static let pieceLimit = 5_000

    static let pieceInstructions = """
        You summarize part of a meeting transcript. Lines are marked "Me" (the \
        person taking notes), with a speaker's name, or "Others" (everyone \
        else on the call). Write \
        short bullet points of what was said: facts, decisions, numbers, names, \
        dates, and anything someone agreed to do — saying who, by the name the \
        transcript has for them ("Me" stays "Me"). Leave out greetings and small \
        talk. Use only what is in the transcript.
        """

    public static let finalInstructions = """
        You write meeting notes. You are given either a transcript or bullet \
        points from one, and possibly the notes the person wrote during the \
        meeting. Their notes show what mattered most: cover those topics first \
        and fill them in from the transcript.

        Format, in Markdown:
        - When you are given a list headed "Participants", begin with a \
        "### Participants" heading and that list under it, copied as it is: \
        the same people in the same order, the same words after each name, \
        and nobody added or left out. With no such list, no such heading.
        - A "### " heading per topic, named after what was actually discussed \
        (never "Discussion" or "Key points").
        - At most eight headings besides Participants: related points go under one, and nobody's \
        comments get a heading of their own.
        - Short factual bullets under each heading, six at most: what was \
        shown or proposed, what was decided, what is still open. Where it \
        matters who, name them in the sentence ("Ana will prototype it"); \
        never a name or a label in brackets after a bullet or a heading. \
        When you are told who "Me" is, write their name, never "Me".
        - Leave out greetings and small talk — birthdays, the weather, \
        whether everyone can be heard.
        - Give each topic room for how long it was discussed: one somebody \
        presented at length gets more bullets than one mentioned in passing, \
        wherever in the meeting it came.
        - A final "### Next steps" heading with "- [ ] task — owner" items, if \
        anyone agreed to do anything. Leave it out if not.
        No introduction, no conclusion, nothing that was not said.
        """

    /// Bullets under a topic: what `finalInstructions` asks for.
    static let bulletsLimit = 6

    static let tidyInstructions = """
        You are given the bullets under one heading of some meeting notes. \
        There are too many. Answer with a Markdown list of at most six bullets \
        in their place: join those that say the same thing or belong \
        together, and drop the least important. Change no fact, name, number \
        or date, and add nothing. Only the bullets, no heading.
        """

    /// With the built-in model. Nil where there is none.
    public static func summarize(_ record: MeetingRecord) async -> String? {
        guard let system else { return nil }
        return await summarize(record, with: system)
    }

    /// The instructions for the last request: the user's own, if they
    /// wrote any, else `finalInstructions`.
    static func instructions(custom: String?) -> String {
        let custom = (custom ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? finalInstructions : custom
    }

    /// With `model`. Nil when it had nothing to say, or failed throughout.
    /// `instructions` replaces Clio's own for the summary itself; the
    /// bullets a long transcript is first reduced to are always Clio's.
    public static func summarize(_ record: MeetingRecord,
                                 with model: any SummaryLanguageModel,
                                 instructions: String? = nil) async -> String? {
        let limit = max(1_000, model.pieceLimit)
        var material = transcript(of: record)
        let about = context(of: record)
        var label = "Transcript"
        // A transcript is read a piece at a time well before it stops
        // fitting: an hour and a half given whole to Gemma 3 12B (55,000
        // characters, inside its 32k context) came back as a summary of
        // its first ten minutes — the birthdays — with one line for the
        // half hour somebody presented in.
        var size = min(limit, wholeLimit)
        // Map, then reduce again if the bullets are still too long.
        for _ in 0..<3 where material.count > size {
            defer { size = limit }
            var bullets: [String] = []
            // Who and when goes with every piece: one read without it had a
            // project running on the computer of whoever "Me" was talking to.
            let room = max(size / 2, size - about.count - 2)
            for piece in pieces(of: material, limit: room) {
                if Task.isCancelled { return nil }
                let prompt = about.count + 2 + piece.count <= size ? about + "\n\n" + piece : piece
                if let answer = await respond(model, instructions: pieceInstructions, prompt: prompt) {
                    bullets.append(answer)
                }
            }
            guard !bullets.isEmpty else { return nil }
            material = bullets.joined(separator: "\n")
            label = "Bullet points from the transcript"
        }
        if Task.isCancelled { return nil }
        let prompt = finalPrompt(about: details(of: record), notes: record.notes,
                                 material: material, label: label, limit: limit)
        guard let answer = await respond(model, instructions: Self.instructions(custom: instructions),
                                         prompt: prompt) else { return nil }
        // The user's own instructions may want a dozen bullets; Clio's do not.
        let standard = Self.instructions(custom: instructions) == finalInstructions
        return withParticipants(standard ? await tidied(answer, with: model) : answer,
                                participants(of: record))
    }

    /// The transcript with the name of whoever records where it says "Me",
    /// when the invitation has it: told that "Me" was Bart, a model still
    /// gave what he said of his own computer to the one he said it to.
    static func transcript(of record: MeetingRecord) -> String {
        guard let name = recorder(of: record) else { return record.transcriptText }
        return record.transcriptText.components(separatedBy: "\n").map { line in
            guard line.hasPrefix("["), let label = line.range(of: "] Me: "),
                  !line[..<label.lowerBound].contains(" ") else { return line }
            return line.replacingCharacters(in: label, with: "] \(name): ")
        }.joined(separator: "\n")
    }

    private static func recorder(of record: MeetingRecord) -> String? {
        record.attendees.first { $0.isMe && !$0.declined }?.personName
    }

    /// What every piece of a long transcript is read with: the meeting, its
    /// day — "Wednesday the 30th" is of some month — and who records it.
    static func context(of record: MeetingRecord) -> String {
        var lines = ["Meeting: \(record.title.prefix(120))", "Date: \(day(of: record))"]
        if let name = recorder(of: record) { lines.append("Taking notes: \(name)") }
        return lines.joined(separator: "\n")
    }

    private static func day(of record: MeetingRecord) -> String {
        record.startDate.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute())
    }

    /// Each topic with more bullets than asked for, given back to the model
    /// to be joined into fewer: told six, Gemma 3 12B wrote twelve, and
    /// cutting at six would drop whatever came last. A heading at a time. An
    /// answer that is not one to six bullets is not taken.
    static func tidied(_ summary: String, with model: any SummaryLanguageModel) async -> String {
        func isBullet(_ line: String) -> Bool {
            let text = line.trimmingCharacters(in: .whitespaces)
            return text.hasPrefix("- ") || text.hasPrefix("* ")
        }
        var sections: [[String]] = [[]]
        for line in summary.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("#") { sections.append([]) }
            sections[sections.count - 1].append(line)
        }
        for index in sections.indices {
            let lines = sections[index]
            let bullets = lines.filter(isBullet)
            guard let first = lines.first, bullets.count > bulletsLimit,
                  !["participants", "attendees", "next steps"].contains(heading(first)), !Task.isCancelled,
                  let answer = await respond(model, instructions: tidyInstructions,
                                             prompt: bullets.joined(separator: "\n")) else { continue }
            let fewer = answer.components(separatedBy: "\n").filter(isBullet)
            guard (1...bulletsLimit).contains(fewer.count) else { continue }
            sections[index] = lines.prefix { !isBullet($0) } + fewer + (index < sections.count - 1 ? [""] : [])
        }
        return sections.flatMap { $0 }.joined(separator: "\n")
    }

    private static func heading(_ line: String) -> String {
        line.trimmingCharacters(in: .whitespaces).drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "*_:")).lowercased()
    }

    /// The summary with the participants at its head, exactly as listed.
    /// The model is asked for this and cannot be left to it: told to copy
    /// two lines, Gemma 3 12B wrote eight — everyone the transcript
    /// mentions, two of them misheard words ("Ajin", "Magent"). Whatever
    /// it wrote under a Participants heading is taken out and the list
    /// put first. Nothing changes when there is no list.
    static func withParticipants(_ summary: String, _ listed: [String]) -> String {
        guard !listed.isEmpty else { return summary }
        var kept: [String] = []
        var skipping = false
        for line in summary.components(separatedBy: "\n") {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("#") {
                let name = heading(text)
                skipping = name == "participants" || name == "attendees"
            }
            if !skipping { kept.append(line) }
        }
        let body = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let head = "### Participants\n" + listed.map { "- " + $0 }.joined(separator: "\n")
        return body.isEmpty ? head : head + "\n\n" + body
    }

    // MARK: A title

    static let titleInstructions = """
        You name meetings. Given the notes of one, answer with a title for it: \
        at most six words, what it was about, in the language of the notes. \
        No quotation marks, no full stop, nothing but the title.
        """

    /// A title for a meeting that has none of its own, from its summary —
    /// short enough for any model, and already what the meeting was about.
    /// Nil when the model gave nothing usable.
    public static func title(forSummary summary: String,
                             with model: any SummaryLanguageModel) async -> String? {
        let summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summary.isEmpty else { return nil }
        let prompt = String(summary.prefix(min(3_000, max(1_000, model.pieceLimit))))
        guard let answer = await respond(model, instructions: titleInstructions, prompt: prompt)
        else { return nil }
        return cleanTitle(answer)
    }

    /// The first line of the answer as a title: Markdown marks, quotes and a
    /// closing full stop off, and nothing if what is left is no title — too
    /// long to be one, or empty.
    static func cleanTitle(_ answer: String) -> String? {
        guard var line = answer.split(whereSeparator: \.isNewline).first.map(String.init)
        else { return nil }
        if line.lowercased().hasPrefix("title:") { line.removeFirst("title:".count) }
        let marks = CharacterSet(charactersIn: "#*_`\"'“”‘’ ").union(.whitespaces)
        line = line.trimmingCharacters(in: marks)
        while line.hasSuffix(".") { line.removeLast() }
        line = line.trimmingCharacters(in: marks)
        guard !line.isEmpty, line.count <= 80 else { return nil }
        return line
    }

    /// How much room the attendees may take. A company-wide invitation
    /// lists hundreds, and the transcript is what the summary is of.
    static let attendeesLimit = 400

    /// Said after the list of those invited. The list is for spelling a
    /// name the transcript says; it is not who is speaking.
    static let attribution = "The list is only for spelling names. The transcript does not "
        + "say which of them is speaking, or who came: name a person only where the "
        + "transcript itself names them."

    /// What the meeting was and who was invited, to lead the last prompt:
    /// the transcript only says "Me" and "Others", and a name said aloud
    /// means more to the model once it has seen the list. Those who declined
    /// are left out; they were not there to be quoted.
    static func details(of record: MeetingRecord) -> String {
        var lines = ["Meeting: \(record.title)",
                     "Date: \(day(of: record))"]
        var names: [String] = []
        var used = 0
        let present = record.attendees.filter { !$0.declined && !$0.name.isEmpty }
        for attendee in present {
            guard used + attendee.name.count + 2 <= attendeesLimit else { break }
            names.append(attendee.name)
            used += attendee.name.count + 2
        }
        if !names.isEmpty {
            let more = present.count - names.count
            lines.append("Invited: " + names.joined(separator: ", ")
                         + (more > 0 ? ", and \(more) more" : ""))
            // Without this the model works out who "Others" must be by
            // elimination and writes it down as fact: two invited, one
            // addressed by name, so the other one "will write the release
            // notes" (seen on Qwen3 4B, SummaryModelIntegration).
            lines.append(attribution)
        }
        // Who records, when the invitation says: bullets from a long
        // transcript say "Me will apply this design", and so did the
        // summary made of them.
        if let me = record.attendees.first(where: { $0.isMe && !$0.declined })?.personName {
            lines.append("\"Me\" in the transcript is \(me).")
        }
        let listed = participants(of: record)
        if !listed.isEmpty {
            lines.append("")
            lines.append(participantsHeading)
            lines += listed.map { "- " + $0 }
        }
        return lines.joined(separator: "\n")
    }

    /// What heads the participants in the prompt: what to do with them,
    /// said here as well as in the instructions, which the user may have
    /// replaced with their own.
    static let participantsHeading = "Participants. The summary begins with a "
        + "\"### Participants\" heading and this list under it, copied as it is:"

    /// The most people listed: a company-wide invitation is not a list of
    /// who took part.
    static let participantsLimit = 30

    /// Who took part, a line each, for the head of the summary: those who
    /// said yes to the invitation, by the calendar, and whoever records;
    /// and, where the call's own window was read or pictured, anyone else
    /// invited who was seen on it — someone who had not answered, or had
    /// said no and came. With that evidence each line says which it was;
    /// without it a line is a name. Empty when it would be nobody, or
    /// only whoever records.
    ///
    /// Only people the invitation has: what the call's window was read as
    /// showing has had a status line and a chat message among its names
    /// ("Jessica Thornhill, No audio connected", "ok, ready!").
    static func participants(of record: MeetingRecord) -> [String] {
        let seen = record.seen.map(SpeakerRoster.tokens).filter { !$0.isEmpty }
        let joined = record.joined.map { SpeakerRoster.tokens($0.name) }.filter { !$0.isEmpty }
        let evidence = !seen.isEmpty || !joined.isEmpty
        // A calendar that gives no answers, or a file from before they
        // were kept: then nobody "had not accepted".
        let answered = record.attendees.contains { $0.accepted && !$0.isMe }
        var lines: [String] = []
        var listed: [Set<String>] = []
        var others = 0
        for attendee in record.attendees {
            guard let name = attendee.personName else { continue }
            let words = SpeakerRoster.tokens(name)
            guard !words.isEmpty, !listed.contains(words) else { continue }
            // The window's name for someone may be longer than theirs —
            // "Pedraum Pardehpoosh" for an invitation that has an address
            // and so only "Pedraum" — or shorter. One letter is nobody.
            let onCall = attendee.isMe || seen.contains(words) || joined.contains { theirs in
                guard words.count > 1 || (words.first?.count ?? 0) >= 3 else { return theirs == words }
                return words.isSubset(of: theirs)
                    || (theirs.isSubset(of: words) && theirs.contains { $0.count >= 3 })
            }
            guard onCall || (attendee.accepted && !attendee.declined) else { continue }
            listed.append(words)
            if !attendee.isMe { others += 1 }
            guard evidence else {
                lines.append(name)
                continue
            }
            if !onCall {
                lines.append("\(name) — accepted, not seen on the call")
            } else if attendee.declined {
                lines.append("\(name) — on the call, had declined")
            } else if attendee.accepted || attendee.isMe || !answered {
                lines.append("\(name) — on the call")
            } else {
                lines.append("\(name) — on the call, had not accepted")
            }
        }
        guard others > 0 else { return [] }
        if lines.count > participantsLimit {
            let more = lines.count - participantsLimit
            lines = Array(lines.prefix(participantsLimit)) + ["and \(more) more"]
        }
        return lines
    }

    /// The least of the user's notes that goes in, whatever the model: they
    /// are the guide — what mattered — so they lead the prompt, but long
    /// ones are cut. Written out in full they pushed the prompt past a small
    /// model's context, and the summary was dropped without a word on
    /// exactly the meetings where the user had written most.
    static let notesLimit = 2_000

    /// How much of the notes a model with `limit` characters of room is
    /// given: a fifth of it, and never under `notesLimit`. Apple's model
    /// gets 2,000 characters; a downloaded one that holds an hour of
    /// meeting gets pages of them.
    static func notesLimit(for limit: Int) -> Int {
        max(notesLimit, limit / 5)
    }

    /// What heads the notes in the prompt. It says what they are and what
    /// to do with them, here and not only in the instructions — which the
    /// user may have replaced with their own, and theirs may not mention
    /// notes at all.
    static let notesHeading = "Notes written during the meeting, by the person this summary "
        + "is for. They are what mattered to them: cover every point in them, filled in "
        + "from what was said."

    /// The last prompt: the notes, capped, then the material, capped — so it
    /// always fits, however much was written or said. Notes beyond the
    /// least every model gets take their room from the material.
    static func finalPrompt(about details: String = "", notes: String, material: String,
                            label: String, limit: Int = pieceLimit) -> String {
        // As words: the times lines were written at are for the page.
        let notes = MarkdownSyntax.withoutTimeMarks(notes)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var block = details.isEmpty ? "" : details + "\n\n"
        var room = limit
        if !notes.isEmpty {
            let most = notesLimit(for: limit)
            let kept = notes.count > most ? String(notes.prefix(most)) + "…" : notes
            block += "\(notesHeading)\n\(kept)\n\n"
            room -= max(0, kept.count - notesLimit)
        }
        return "\(block)\(label):\n\(String(material.prefix(room)))"
    }

    /// Splits text into pieces at line breaks, none over `limit`.
    static func pieces(of text: String, limit: Int = pieceLimit) -> [String] {
        var pieces: [String] = []
        var current = ""
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(line.prefix(limit))
            if !current.isEmpty, current.count + line.count + 1 > limit {
                pieces.append(current)
                current = ""
            }
            current += (current.isEmpty ? "" : "\n") + line
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }

    private static func respond(_ model: any SummaryLanguageModel,
                                instructions: String, prompt: String) async -> String? {
        do {
            let answer = clean(try await model.respond(instructions: instructions, prompt: prompt))
            return answer.isEmpty ? nil : answer
        } catch {
            return nil
        }
    }

    /// The answer as notes: a model's thinking, where it has a mode for it,
    /// is cut out, and a Markdown fence around the whole answer is opened.
    static func clean(_ answer: String) -> String {
        var text = answer
        while let open = text.range(of: "<think>") {
            guard let close = text.range(of: "</think>", range: open.upperBound..<text.endIndex) else {
                text.removeSubrange(open.lowerBound...)
                break
            }
            text.removeSubrange(open.lowerBound..<close.upperBound)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A to-do is "- [ ]" here; Gemma writes "*   [ ]" as often, which
        // the notes do not draw as a box.
        text = text.replacingOccurrences(of: #"(?m)^[ \t]*[*+][ \t]+\[( |x|X)\][ \t]+"#,
                                         with: "- [$1] ", options: .regularExpression)
        if text.hasPrefix("```"), text.hasSuffix("```"), text.count > 6 {
            var lines = text.components(separatedBy: "\n")
            lines.removeFirst()
            lines.removeLast()
            text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }
}

/// The model built into macOS 26, through FoundationModels.
public struct SystemSummaryModel: SummaryLanguageModel {
    public var pieceLimit: Int { MeetingSummarizer.pieceLimit }

    public init() {}

    public static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return SystemLanguageModel.default.isAvailable
        }
        #endif
        return false
    }

    public func respond(instructions: String, prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            // A session per request: nothing carries over to fill the context.
            let session = LanguageModelSession(instructions: instructions)
            return try await session.respond(to: prompt).content
        }
        #endif
        throw SummaryError.unavailable
    }
}

public enum SummaryError: LocalizedError {
    case unavailable
    case modelFailedToLoad(String)
    case promptTooLong
    case generationFailed

    public var errorDescription: String? {
        switch self {
        case .unavailable: return "No model is available to write a summary."
        case .modelFailedToLoad(let name): return "The model \(name) could not be loaded."
        case .promptTooLong: return "The transcript is too long for the model's context."
        case .generationFailed: return "The model stopped before finishing."
        }
    }
}
