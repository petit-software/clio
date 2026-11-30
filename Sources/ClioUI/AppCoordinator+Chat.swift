import Foundation
import ClioCore

/// A chat about one meeting: what was asked and answered, whether an answer
/// is being written, and why the last one was not.
public struct MeetingChatState: Sendable, Equatable {
    public var turns: [ChatTurn] = []
    public var isAnswering = false
    public var problem: String?
}

/// Asking the summary model about a saved meeting.
extension AppCoordinator {

    public func chat(for start: Date) -> MeetingChatState {
        chats[start] ?? MeetingChatState()
    }

    /// Asks `question` about the meeting at `url`, as the file is now. The
    /// question shows at once; the answer joins it when the model has
    /// written it. One question at a time per meeting.
    public func ask(_ question: String, about url: URL) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, let library, let record = library.record(at: url) else { return }
        let key = record.startDate
        guard chatTasks[key] == nil else { return }

        var state = chat(for: key)
        let history = state.turns
        state.turns.append(ChatTurn(role: .user, text: question))
        state.problem = nil
        guard let model = summaryModel else {
            state.problem = "No model can answer. Choose one in Settings ▸ Model."
            chats[key] = state
            return
        }
        state.isAnswering = true
        chats[key] = state

        let name = summaryModelName
        let instructions = settingsStore.settings.chatPrompt
        // By the invitation, where it says who records; else by the Mac.
        let user = MeetingChat.user(of: record, fallback: NSFullUserName())
        chatTasks[key] = Task { @MainActor [weak self] in
            await self?.makeRoomForSummary(by: model, ending: nil)
            var answer: String?
            var problem: String?
            do {
                answer = try await MeetingChat.answer(question, about: record,
                                                      history: history,
                                                      instructions: instructions, user: user,
                                                      with: model)
            } catch is CancellationError {
            } catch {
                problem = "\(name) could not answer: \(error.localizedDescription)"
            }
            // Stopped: whoever stopped it has tidied up, and may have asked
            // again since — that question's task is not this one's to clear.
            guard let self, !Task.isCancelled else { return }
            chatTasks[key] = nil
            guard var state = chats[key] else { return }
            state.isAnswering = false
            if let answer {
                state.turns.append(ChatTurn(role: .model, text: answer))
            } else {
                state.problem = problem ?? "\(name) did not answer."
            }
            chats[key] = state
        }
    }

    /// Stops the answer being written; the question stays.
    public func stopAnswering(_ start: Date) {
        chatTasks[start]?.cancel()
        chatTasks[start] = nil
        chats[start]?.isAnswering = false
    }

    /// Forgets the chat about a meeting.
    public func clearChat(_ start: Date) {
        stopAnswering(start)
        chats[start] = nil
    }
}
