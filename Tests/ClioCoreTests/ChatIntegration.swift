import Testing
import Foundation
@testable import ClioCore

/// A chat about a real meeting file, by the installed summary model: the
/// questions asked one after another, each with the ones before as its
/// history, and every answer printed with how long it took. Reads the
/// file and writes nothing; downloads nothing.
///
///     CLIO_INTEGRATION=1 CLIO_CHAT_FILE="$HOME/Documents/Clio Meetings/<file>.md" \
///       CLIO_CHAT_ASK="what must I do|what is 3Bin" swift test --filter ChatIntegration
private let file = ProcessInfo.processInfo.environment["CLIO_CHAT_FILE"]
private let enabled = ProcessInfo.processInfo.environment["CLIO_INTEGRATION"] != nil && file != nil

@Suite("ChatIntegration", .enabled(if: enabled), .serialized)
struct ChatIntegration {

    @Test("Questions about a meeting file, answered by the installed model")
    func ask() async throws {
        let url = URL(fileURLWithPath: ((file ?? "") as NSString).expandingTildeInPath)
        let text = try String(contentsOf: url, encoding: .utf8)
        let record = try #require(MeetingMarkdown.parse(text))
        let named = ProcessInfo.processInfo.environment["CLIO_SUMMARY_MODEL"]
            .map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        let manager = await ModelManager()
        let installed = await manager.installed(.language).first?.weightsFile
        let weights = try #require(named ?? installed, "no summary model installed")
        let model = LocalSummaryModel(file: weights, idleTime: .seconds(60))
        let user = MeetingChat.user(of: record, fallback: NSFullUserName())
        let questions = (ProcessInfo.processInfo.environment["CLIO_CHAT_ASK"] ?? "What was decided?")
            .components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        var history: [ChatTurn] = []
        for question in questions where !question.isEmpty {
            let began = Date()
            let answer = try await MeetingChat.answer(question, about: record, history: history,
                                                      user: user, with: model)
            print("[chat] \(question)  (\(String(format: "%.0f", Date().timeIntervalSince(began))) s, as \(user ?? "nobody"))")
            print(answer)
            print("")
            #expect(!answer.isEmpty)
            history += [ChatTurn(role: .user, text: question), ChatTurn(role: .model, text: answer)]
        }
        await model.unload()
    }
}
