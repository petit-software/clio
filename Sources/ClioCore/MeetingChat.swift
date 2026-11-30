import Foundation

/// One thing said in a chat about a meeting: asked by the user, or answered
/// by the model.
public struct ChatTurn: Sendable, Equatable, Identifiable {
    public enum Role: String, Sendable { case user, model }

    public let id: UUID
    public var role: Role
    public var text: String

    public init(id: UUID = UUID(), role: Role, text: String) {
        self.id = id
        self.role = role
        self.text = text
    }
}

/// Questions about a saved meeting, answered by the model that writes its
/// summaries: what was decided, who said what, or "put this more formally".
///
/// The models answer one prompt and remember nothing (`SummaryLanguageModel`),
/// so every question is a prompt of its own: what the meeting was, its notes
/// and summary, its transcript, what was asked and answered before, then the
/// question. A transcript the model cannot hold beside all that is read a
/// piece at a time first — each piece asked only for what bears on the
/// question — and the answer written from what that found, as a long
/// meeting's summary is written from bullets.
public enum MeetingChat {

    public static let instructions = """
        You help the person who recorded a meeting. You are given what the \
        meeting was, possibly their notes and its summary, its transcript or \
        excerpts from it, and what you were asked before. Lines marked "Me" \
        are theirs — call them "you" — and the rest are the other people on \
        the call.

        Answer the last question. Where it is about the meeting, use only \
        what you were given, and say so plainly when the answer is not in \
        it. Where it asks for text to be rewritten, rephrased, shortened or \
        translated, give the new text and nothing else. Whole sentences, \
        and no more of them than the question needs. Plain Markdown, no \
        headings, no introduction.
        """

    /// What the model is told before a question: the user's own
    /// instructions, if they wrote any, else `instructions` — and then, in
    /// either, who it is talking to, when that is known. After the
    /// instructions and not in them, so words of the user's own cannot
    /// leave it out: asked "what do I need to do?", a model that does not
    /// know who "I" is looks for a "Me" nobody names in the third person.
    static func instructions(custom: String?, user: String?) -> String {
        let custom = custom?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var text = custom.isEmpty ? instructions : custom
        if let user = user?.trimmingCharacters(in: .whitespacesAndNewlines), !user.isEmpty {
            text += "\n\n" + about(user)
        }
        return text
    }

    /// Who is asking, as the model is told it.
    public static func about(_ user: String) -> String {
        "The person you are talking to is \(user). They recorded this meeting: the "
            + "lines marked \"Me\" are \(user)'s, and \"I\" or \"me\" in a question is "
            + "\(user). Where others in the transcript say that name, they mean this person."
    }

    /// Who recorded `record`, by name: the one the invitation marks as the
    /// user, else `fallback` — the name on the Mac's account.
    public static func user(of record: MeetingRecord, fallback: String?) -> String? {
        let invited = record.attendees.first(where: \.isMe)
            .flatMap(\.personName)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let invited, !invited.isEmpty { return invited }
        let fallback = fallback?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return fallback.isEmpty ? nil : fallback
    }

    static let extractInstructions = """
        You are given a question and part of a meeting transcript. Copy out, \
        as short bullet points, only what in this part helps to answer the \
        question, with who said it. Use only what is in the transcript. If \
        nothing in this part helps, answer with the single word NONE.
        """

    /// What a piece's answer is when it had nothing for the question.
    static func isNothing(_ answer: String) -> Bool {
        let word = answer.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        return word.isEmpty || word.caseInsensitiveCompare("none") == .orderedSame
    }

    /// The least the transcript is given of a prompt, whatever else is in it.
    static let transcriptShare = 3

    /// The answer to `question` about `record`, after `history`.
    /// `instructions` replaces Clio's own; `user` is who is asking.
    /// Throws what the model throws, and `generationFailed` when it said
    /// nothing.
    public static func answer(_ question: String, about record: MeetingRecord,
                              history: [ChatTurn] = [],
                              instructions custom: String? = nil, user: String? = nil,
                              with model: any SummaryLanguageModel) async throws -> String {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = max(1_000, model.pieceLimit)

        // Everything but the transcript, each held to a share of the room.
        var head = MeetingSummarizer.details(of: record)
        let notes = MarkdownSyntax.withoutTimeMarks(record.notes)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty {
            head += "\n\nNotes written during the meeting:\n" + cut(notes, to: max(800, limit / 8))
        }
        if let summary = record.summary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !summary.isEmpty {
            head += "\n\nSummary:\n" + cut(summary, to: max(1_200, limit / 8))
        }
        let before = conversation(history, limit: max(800, limit / 6))
        let asked = "Question: " + cut(question, to: max(500, limit / 6))
        let tail = (before.isEmpty ? "" : "Conversation so far:\n\(before)\n\n") + asked

        let room = max(limit / transcriptShare, limit - head.count - tail.count - 40)
        var material = record.transcriptText
        var label = "Transcript"
        if material.count > room {
            // Too long to send whole: each piece is asked what it has for
            // this question, and the answer is written from that.
            var found: [String] = []
            let pieceRoom = max(500, limit - asked.count - 40)
            for piece in MeetingSummarizer.pieces(of: material, limit: pieceRoom) {
                try Task.checkCancellation()
                let answer = MeetingSummarizer.clean(try await model.respond(
                    instructions: extractInstructions, prompt: "\(asked)\n\nTranscript:\n\(piece)"))
                if !isNothing(answer) { found.append(answer) }
            }
            label = "Excerpts from the transcript"
            material = found.isEmpty
                ? "Nothing in the transcript bears on the question."
                : cut(found.joined(separator: "\n"), to: room)
        }
        try Task.checkCancellation()

        let prompt = "\(head)\n\n\(label):\n\(material)\n\n\(tail)"
        let answer = MeetingSummarizer.clean(
            try await model.respond(instructions: instructions(custom: custom, user: user),
                                    prompt: prompt))
        guard !answer.isEmpty else { throw SummaryError.generationFailed }
        return answer
    }

    /// The turns before this question, newest kept: as many whole ones as
    /// fit in `limit`, oldest first.
    static func conversation(_ history: [ChatTurn], limit: Int) -> String {
        var kept: [String] = []
        var used = 0
        for turn in history.reversed() {
            let line = (turn.role == .user ? "They asked: " : "You answered: ") + turn.text
            guard used + line.count + 1 <= limit else { break }
            kept.append(line)
            used += line.count + 1
        }
        return kept.reversed().joined(separator: "\n")
    }

    private static func cut(_ text: String, to limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit)) + "…" : text
    }
}
