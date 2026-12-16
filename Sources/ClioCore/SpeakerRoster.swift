import Foundation

/// Who can be on the other side of a call, by its invitation: everyone
/// invited who did not decline, less whoever is recording.
///
/// A language model reading a transcript for names takes any name it
/// meets. On a call of three — the one recording, Claire and Lukasz — it
/// heard "…, Bart?" and named Lukasz's voice Bart, who was "Me"; and a
/// few of Claire's words the diarizer had split off became "Thomas", a
/// child somebody mentioned. The invitation knew better on both counts,
/// and this is what holds a guess to it.
public struct SpeakerRoster: Sendable, Equatable {

    /// Whoever is recording, as the invitation has them. Nil when the
    /// calendar did not say which of those invited that is.
    public var me: String?
    /// Everyone else who was invited and did not decline.
    public var others: [String]
    /// Whether these are the people the call's window showed on it, not
    /// only those invited: then each of them is there to be a voice.
    public var came = false

    public init(me: String? = nil, others: [String] = []) {
        self.me = me
        self.others = others
    }

    public init(attendees: [MeetingAttendee]) {
        var others: [String] = []
        for attendee in attendees where !attendee.declined {
            guard let name = attendee.personName else { continue }
            if attendee.isMe {
                me = name
            } else if !others.contains(where: { Self.tokens($0) == Self.tokens(name) }) {
                others.append(name)
            }
        }
        self.others = others
    }

    /// Who can be a voice of this meeting: those the call's own window
    /// showed on it, when it was read — who came, by the names they go by
    /// there — and otherwise those invited. Someone invited and away is
    /// then nobody's voice, which the invitation alone could not say.
    public init(_ record: MeetingRecord) {
        guard !record.joined.isEmpty else {
            self.init(attendees: record.attendees)
            return
        }
        self.init(attendees: record.joined)
        came = true
        // The window does not always say which of them records; the
        // invitation may: its name for them is taken out of the others.
        if me == nil, let invited = SpeakerRoster(attendees: record.attendees).me {
            let mine = Self.tokens(invited)
            if let index = others.firstIndex(where: {
                let theirs = Self.tokens($0)
                return !theirs.isEmpty && (theirs.isSubset(of: mine) || mine.isSubset(of: theirs))
            }) {
                me = others.remove(at: index)
            }
        }
    }

    /// Who a name belongs to.
    enum Person: Equatable {
        /// The one recording: never a voice on the other side.
        case me
        /// One of the others, by its place in `others`.
        case other(Int)
        /// Nobody invited.
        case nobody
        /// More than one of those invited, and no telling which.
        case unclear
    }

    /// "Claire" is Claire Rumore, and so is "Claire Rumore-Smith" for an
    /// invitation that says only "Claire": one name's words are all among
    /// the other's. A name that is exactly someone's wins over one that is
    /// only part of someone else's.
    func person(named name: String) -> Person {
        let asked = Self.tokens(name)
        guard !asked.isEmpty else { return .nobody }
        var everyone: [(Person, Set<String>)] = others.enumerated().map { (.other($0.offset), Self.tokens($0.element)) }
        if let me { everyone.append((.me, Self.tokens(me))) }

        let exact = everyone.filter { $0.1 == asked }
        if exact.count == 1 { return exact[0].0 }
        let like = everyone.filter { !$0.1.isEmpty && ($0.1.isSubset(of: asked) || asked.isSubset(of: $0.1)) }
        switch like.count {
        case 0: return .nobody
        case 1: return like[0].0
        default: return .unclear
        }
    }

    /// The guesses that can be true, and one more when only one is left.
    ///
    /// `guesses` are a model's, by voice; `known` are the names that stand
    /// already — the user's, and those the voices themselves are sure of;
    /// `voices` is every voice heard; `ruledOut` is who each voice cannot
    /// be, by place in `others` — those it speaks of by name
    /// (`spokenOf`). What comes back are guesses only.
    ///
    /// - The name of whoever is recording is no voice's.
    /// - A name that could be either of two people invited is nobody's.
    /// - A voice is nobody it speaks of by name.
    /// - A person is one voice: given to two, the guess is wrong about at
    ///   least one, and both are left out; given a name that stands
    ///   already, it is left out.
    /// - With no more voices than people invited, a name nobody invited
    ///   has is one that was only talked about. With more voices than
    ///   that, someone is on the call who was not invited, and a name from
    ///   outside the list is allowed.
    /// - With no more voices than people invited: a voice that speaks of
    ///   everyone still free but one is that one.
    /// - With exactly as many voices as people invited, and whoever is
    ///   recording known: one voice left without a name and one person
    ///   left without a voice are each other's. What that voice says of
    ///   them stands in the way only while anything is in doubt: where the
    ///   call's window showed who came and every other voice stands
    ///   already, there is nobody else for it to be. On a call of three,
    ///   "How are you doing Claire? I'm good" — two people, one line — and
    ///   "a subscription to Claire", for Clarity, misheard, had Claire
    ///   ruled out as herself.
    public func settle(_ guesses: [Int: String], known: [Int: String] = [:], voices: [Int],
                       ruledOut: [Int: Set<Int>] = [:]) -> [Int: String] {
        let closed = !others.isEmpty && voices.count <= others.count
        var taken = Set<Int>()
        for name in known.values {
            if case .other(let index) = person(named: name) { taken.insert(index) }
        }
        let standing = Set(known.values.map { Self.tokens($0) })

        // What the voices say of others comes first: it is theirs, where a
        // guess is a model's reading — and Gemma 3 12B, shown a voice that
        // could only be G, gave G's name to the other one.
        var result = bySpeech(known: known, voices: voices, ruledOut: ruledOut)
        for name in result.values {
            if case .other(let index) = person(named: name) { taken.insert(index) }
        }

        var invited: [Int: [Int]] = [:]      // a place in `others` → the voices guessed to be them
        for (voice, name) in guesses
        where known[voice] == nil && result[voice] == nil && voices.contains(voice) {
            switch person(named: name) {
            case .me, .unclear:
                continue
            case .other(let index):
                if ruledOut[voice]?.contains(index) == true { continue }
                if !taken.contains(index) { invited[index, default: []].append(voice) }
            case .nobody:
                if !closed, !standing.contains(Self.tokens(name)) { result[voice] = name }
            }
        }
        for (index, heard) in invited where heard.count == 1 {
            result[heard[0]] = others[index]
            taken.insert(index)
        }

        if closed, me != nil, voices.count == others.count {
            let unnamed = voices.filter { known[$0] == nil && result[$0] == nil }
            let free = others.indices.filter { !taken.contains($0) }
            // Everyone else accounted for: a name that stands for somebody
            // not invited leaves two people free, and nothing follows.
            let certain = came && voices.filter { known[$0] != nil }.count == voices.count - 1
            if unnamed.count == 1, free.count == 1,
               certain || ruledOut[unnamed[0]]?.contains(free[0]) != true {
                result[unnamed[0]] = others[free[0]]
            }
        }
        return result
    }

    /// The voices placed by what they say alone, with no more voices than
    /// people invited: one that speaks of everyone still free but one is
    /// that one. Only on that evidence — a voice that names nobody is not
    /// placed by counting here; not everyone invited comes. A person two
    /// voices are each the only one left for is neither's.
    public func bySpeech(known: [Int: String] = [:], voices: [Int],
                         ruledOut: [Int: Set<Int>]) -> [Int: String] {
        guard !others.isEmpty, voices.count <= others.count else { return [:] }
        var taken = Set<Int>()
        for name in known.values {
            if case .other(let index) = person(named: name) { taken.insert(index) }
        }
        var placed: [Int: [Int]] = [:]   // a place in `others` → the voices it is the only one left for
        for voice in voices where known[voice] == nil {
            guard let out = ruledOut[voice], !out.isEmpty else { continue }
            let left = others.indices.filter { !taken.contains($0) && !out.contains($0) }
            if left.count == 1 { placed[left[0], default: []].append(voice) }
        }
        var result: [Int: String] = [:]
        for (index, heard) in placed where heard.count == 1 { result[heard[0]] = others[index] }
        return result
    }

    /// Who each voice speaks of by name, by place in `others`: a voice
    /// that says "Alessandro's family" or "I'll talk with Jessica" is
    /// neither of them — people say their own name to introduce
    /// themselves and hardly otherwise. A name is the first word of the
    /// invitation's, capitalised as a name is, and one two people invited
    /// share is nobody's. Not counted: a name after "I'm", "I am", "is"
    /// or "it's" ("this is Karen", "my name is Karen"), which may be the
    /// voice's own; and anything in quotation marks, which is somebody
    /// else speaking — on the call this was written for, G told how a
    /// neighbour would knock and ask "Hey, G, are you okay?", and was
    /// ruled out as G for it.
    public func spokenOf(by lines: [(voice: Int, text: String)]) -> [Int: Set<Int>] {
        var called: [String: Int] = [:]
        var shared = Set<String>()
        for (index, name) in others.enumerated() {
            guard let first = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).first,
                  let word = Self.tokens(String(first)).first else { continue }
            if called[word] != nil { shared.insert(word) }
            called[word] = index
        }
        for word in shared { called[word] = nil }
        guard !called.isEmpty else { return [:] }

        let introducing: Set<String> = ["m", "am", "is", "s"]
        var spoken: [Int: Set<Int>] = [:]
        for line in lines {
            // "I'm" is "I" and "m", "Ana's" is "Ana" and "s": apostrophes
            // part words here, which is what the test above leans on.
            let words = Self.unquoted(line.text).split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            for (place, word) in words.enumerated() {
                guard word.first?.isUppercase == true,
                      let folded = Self.tokens(String(word)).first,
                      let index = called[folded] else { continue }
                if place > 0, introducing.contains(words[place - 1].lowercased()) { continue }
                spoken[line.voice, default: []].insert(index)
            }
        }
        return spoken
    }

    /// The first word people are called by, folded, for each of `others`
    /// and for whoever records: what to look for in a transcript.
    var calledNames: Set<String> {
        var names = Set<String>()
        for name in others + (me.map { [$0] } ?? []) {
            if let first = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).first,
               let word = Self.tokens(String(first)).first { names.insert(word) }
        }
        return names
    }

    /// A line without what it quotes: "…" and “…” taken out. A quotation
    /// mark left open quotes to the end of the line.
    static func unquoted(_ text: String) -> String {
        var kept = ""
        var quoting = false
        for character in text {
            switch character {
            case "\"": quoting.toggle()
            case "“": quoting = true
            case "”": quoting = false
            default: if !quoting { kept.append(character) }
            }
        }
        return kept
    }

    /// A name as the words it is made of, for comparing: lowercased,
    /// without accents — "Łukasz" in an invitation is "Lukasz" in a
    /// transcript — and without whatever is not a letter or a digit, or
    /// the pronouns a call app writes after it.
    static func tokens(_ name: String) -> Set<String> {
        let folded = withoutPronouns(name).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: "ł", with: "l")
            .replacingOccurrences(of: "ø", with: "o")
            .replacingOccurrences(of: "đ", with: "d")
        return Set(folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
    }

    private static let pronouns: Set<String> = [
        "she", "her", "hers", "he", "him", "his", "they", "them", "theirs", "it", "its",
        "ze", "zir", "hir", "xe", "xem", "any", "all", "ona", "jej", "on", "jego",
        "ella", "él", "elle", "il", "lui", "sie", "ihr", "er", "ihn",
    ]

    /// "Claire (she/her)" is Claire: Zoom writes the pronouns someone has
    /// in their profile after their name, and as two more words of it they
    /// made her nobody invited — "not seen on the call" of a call she was
    /// on. Two pronouns at least, with a slash between: "(He)" alone may
    /// be a name.
    static func withoutPronouns(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasSuffix(")"), let open = trimmed.lastIndex(of: "(") else { return name }
        let inside = trimmed[trimmed.index(after: open)...].dropLast()
        let words = inside.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        guard words.count > 1, words.allSatisfy(pronouns.contains) else { return name }
        let rest = trimmed[..<open].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? name : rest
    }
}

extension MeetingAttendee {
    /// What to call them: the name the invitation has, or — when it has
    /// only an address, or gives the address as the name — the address's
    /// own words: "claire.rumore@example.com" is Claire Rumore. Nil for an
    /// address with no words in it.
    public var personName: String? {
        let trimmed = SpeakerRoster.withoutPronouns(name.trimmingCharacters(in: .whitespaces))
        if !trimmed.isEmpty, !trimmed.contains("@") {
            // The calendar's fallback for no name at all is the address up
            // to its @: "claire.rumore", which is words in need of the same
            // reading.
            guard let email, trimmed == email.components(separatedBy: "@").first else { return trimmed }
        }
        let address = trimmed.contains("@") ? trimmed : (email ?? trimmed)
        let local = (address.components(separatedBy: "@").first ?? "")
            .components(separatedBy: "+").first ?? ""
        let words = local.split(whereSeparator: { !$0.isLetter })
            .map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }
}
