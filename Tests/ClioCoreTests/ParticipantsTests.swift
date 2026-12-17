import Testing
import Foundation
@testable import ClioCore

// MARK: - Who took part: the invitation's answers, and the call's window

@Suite("Participants")
struct ParticipantsTests {

    private var invited: [MeetingAttendee] {
        [MeetingAttendee(name: "Bart Bak", email: "bart@example.com", isMe: true, accepted: true),
         MeetingAttendee(name: "Jessica Thornhill", email: "jessica@example.com", accepted: true),
         MeetingAttendee(name: "pedraum", email: "pedraum@example.com"),
         MeetingAttendee(name: "susan", email: "susan@example.com", accepted: true),
         MeetingAttendee(name: "johnny.nunes", declined: true, email: "johnny.nunes@example.com"),
         MeetingAttendee(name: "jason.nichols", email: "jason.nichols@example.com")]
    }

    private func record() -> MeetingRecord {
        var record = MeetingRecord(title: "Design Pin-Up", startDate: Date(timeIntervalSince1970: 1_800_000_000))
        record.attendees = invited
        return record
    }

    @Test("Without a look at the call, those who accepted, as names")
    func acceptedOnly() {
        #expect(MeetingSummarizer.participants(of: record()) == ["Bart Bak", "Jessica Thornhill", "Susan"])
    }

    @Test("With one, each line says who was seen, and someone who never answered is listed")
    func compared() {
        var record = record()
        record.seen = ["Jessica Thornhill", "Pedraum"]
        #expect(MeetingSummarizer.participants(of: record) == [
            "Bart Bak — on the call",
            "Jessica Thornhill — on the call",
            "Pedraum — on the call, had not accepted",
            "Susan — accepted, not seen on the call",
        ])
    }

    @Test("What the window was read as counts for those invited, and adds nobody")
    func joinedCounts() {
        var record = record()
        record.joined = ["aesign", "Jessica Thornhill, No audio connected", "ok, ready!", "Kelly Hoffman",
                         "Pedraum Pardehpoosh", "Johnny Nunes"].map { MeetingAttendee(name: $0) }
        #expect(MeetingSummarizer.participants(of: record) == [
            "Bart Bak — on the call",
            "Jessica Thornhill — on the call",
            "Pedraum — on the call, had not accepted",
            "Susan — accepted, not seen on the call",
            "Johnny Nunes — on the call, had declined",
        ])
    }

    @Test("Someone whose name on the call has their pronouns after it was on the call")
    func pronouns() {
        var record = record()
        record.attendees = [MeetingAttendee(name: "claire.rumore@example.com", email: "claire.rumore@example.com",
                                            accepted: true)]
        record.joined = [MeetingAttendee(name: "Claire (she/her)")]
        #expect(MeetingSummarizer.participants(of: record) == ["Claire Rumore — on the call"])
    }

    @Test("A calendar that gave no answers has nobody who had not accepted")
    func noAnswers() {
        var record = record()
        record.attendees = invited.map { var one = $0; one.accepted = false; return one }
        record.joined = [MeetingAttendee(name: "Jessica Thornhill")]
        #expect(MeetingSummarizer.participants(of: record) == [
            "Bart Bak — on the call", "Jessica Thornhill — on the call",
        ])
    }

    @Test("The list heads the summary exactly, whatever the model made of it")
    func enforced() {
        let listed = ["Bart Bak — on the call", "Jessica Thornhill — on the call"]
        let answer = "### Participants\n- Bart — on the call\n- Ajin\n- Magent\n\n### Nudges\n- point"
        let head = "### Participants\n- Bart Bak — on the call\n- Jessica Thornhill — on the call\n\n"
        #expect(MeetingSummarizer.withParticipants(answer, listed) == head + "### Nudges\n- point")
        #expect(MeetingSummarizer.withParticipants("### Nudges\n- point", listed) == head + "### Nudges\n- point")
        #expect(MeetingSummarizer.withParticipants(answer, []) == answer)
    }

    @Test("Nobody but whoever records is no list")
    func alone() {
        var record = record()
        record.attendees = [invited[0], invited[5]]
        #expect(MeetingSummarizer.participants(of: record).isEmpty)
        #expect(!MeetingSummarizer.details(of: record).contains("Participants"))
    }

    @Test("The list leads the prompt's details, under what to do with it")
    func inThePrompt() {
        var record = record()
        record.seen = ["Jessica Thornhill"]
        let details = MeetingSummarizer.details(of: record)
        #expect(details.contains(MeetingSummarizer.participantsHeading
                                 + "\n- Bart Bak — on the call\n- Jessica Thornhill — on the call\n"))
        #expect(MeetingSummarizer.finalInstructions.contains("### Participants"))
    }

    @Test("A file says whether it has a summary")
    func hasSummary() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("clio-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: file) }
        var record = record()
        try MeetingMarkdown.render(record).write(to: file, atomically: true, encoding: .utf8)
        #expect(MeetingLibrary.file(at: file)?.hasSummary == false)
        record.summary = "### Topic\n- point"
        try MeetingMarkdown.render(record).write(to: file, atomically: true, encoding: .utf8)
        #expect(MeetingLibrary.file(at: file)?.hasSummary == true)
    }

    @Test("An answer and those seen survive the file")
    func roundTrip() throws {
        var record = record()
        record.seen = ["Jessica Thornhill", "Pedraum"]
        let read = try #require(MeetingMarkdown.parse(MeetingMarkdown.render(record),
                                                      fallbackDate: record.startDate))
        #expect(read.attendees == record.attendees)
        #expect(read.seen == record.seen)
    }

    @Test("The calendar's answers now replace the ones the meeting began with")
    func answersTaken() {
        var record = record()
        record.eventKey = "abc@google.com"
        var later = invited
        later[2].accepted = true
        let event = MeetingEvent(id: "new-id", externalID: "abc@google.com", title: "Design Pin-Up",
                                 start: record.startDate, end: record.startDate.addingTimeInterval(3_600),
                                 attendees: later)
        #expect(record.isFor(event))
        record.takeAnswers(from: event)
        #expect(MeetingSummarizer.participants(of: record) == ["Bart Bak", "Jessica Thornhill", "Pedraum", "Susan"])
    }
}

// MARK: - A picture of the call's window, as text

@Suite("Call screen")
struct CallScreenTests {

    private let invited = [
        MeetingAttendee(name: "Jessica Thornhill", email: "jessica@example.com"),
        MeetingAttendee(name: "pedraum", email: "pedraum@example.com"),
        MeetingAttendee(name: "g", email: "g@example.com"),
        MeetingAttendee(name: "Łukasz Żak", email: "lukasz@example.com"),
    ]

    @Test("A name is found in a tile's line, whatever else the line says")
    func tiles() {
        let lines = ["Recording", "Jessica Thornhill", "Lukasz Zak (Host)", "Mute", "G"]
        #expect(CallScreen.seen(in: lines, among: invited) == ["Jessica Thornhill", "Łukasz Żak"])
    }

    @Test("A name of one word has to be the whole line; a paragraph is nobody")
    func strict() {
        #expect(CallScreen.seen(in: ["Pedraum"], among: invited) == ["Pedraum"])
        #expect(CallScreen.seen(in: ["Pedraum Pardehpoosh"], among: invited) == ["Pedraum"])
        #expect(CallScreen.seen(in: ["thanks pedraum for this"], among: invited).isEmpty)
        #expect(CallScreen.seen(in: ["as I said to Jessica Thornhill on Tuesday when we met at the office"],
                                among: invited).isEmpty)
        #expect(CallScreen.seen(in: ["Jessica", "Thornhill"], among: invited).isEmpty)
    }

    @Test("Zoom, Slack and browsers, and nothing else")
    func apps() {
        #expect(CallScreen.app(bundleID: "us.zoom.xos") == .zoom)
        #expect(CallScreen.app(bundleID: "com.tinyspeck.slackmacgap") == .slack)
        #expect(CallScreen.app(bundleID: "com.google.Chrome.beta") == .browser)
        #expect(CallScreen.app(bundleID: "com.apple.Safari") == .browser)
        #expect(CallScreen.app(bundleID: "com.apple.mail") == nil)
    }

    @Test("Only a window that is a call is worth a picture")
    func windows() {
        #expect(CallScreen.isCall(title: "Zoom Meeting", in: .zoom))
        #expect(!CallScreen.isCall(title: "Zoom Workplace", in: .zoom))
        #expect(CallScreen.isCall(title: "Huddle: #design – Beeper – Slack", in: .slack))
        #expect(!CallScreen.isCall(title: "design (Channel) – Beeper – Slack", in: .slack))
        #expect(CallScreen.isCall(title: "Meet – abc-defg-hij – Google Chrome", in: .browser))
        #expect(!CallScreen.isCall(title: "Meeting notes – Google Docs", in: .browser))
        #expect(!CallScreen.isCall(title: "Google Calendar – Week of 30 November", in: .browser))
    }
}
