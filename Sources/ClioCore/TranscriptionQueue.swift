import Foundation

/// Who is waiting for a transcription.
public enum TranscriptionPriority: Sendable {
    /// Someone is holding a key and watching a pill: first, always.
    case dictation
    /// A meeting chunk. Minutes behind is fine; seconds behind a dictation
    /// is not.
    case meeting
}

/// One engine, used by two callers, one job at a time.
///
/// The engine is an actor, but an actor is re-entered at every `await`, and
/// `WhisperKit.transcribe` awaits all the way through. Two calls would run on
/// the one pipeline at once — and a meeting holds a stream of them. So every
/// call waits its turn here, and a dictation jumps ahead of any meeting
/// chunks that are waiting: the one already running finishes (CoreML cannot
/// be interrupted), and the dictation is next. Chunks are at most 25
/// seconds, so that is the longest a dictation ever waits.
///
/// Loading goes through the queue too. Switching models while a chunk is
/// mid-transcription would pull the model out from under it.
public actor TranscriptionQueue: TranscriptionEngine {
    private let engine: any TranscriptionEngine
    private var isBusy = false
    private var dictationWaiting: [CheckedContinuation<Void, Never>] = []
    private var meetingWaiting: [CheckedContinuation<Void, Never>] = []
    /// A dictation is being spoken, transcribed or pasted: no meeting chunk
    /// is started (`dictationInProgress`).
    private var holdsMeetings = false
    private var holdStamp = 0

    public init(_ engine: any TranscriptionEngine) {
        self.engine = engine
    }

    /// Meeting chunks waiting their turn, for the meeting window to say how
    /// far behind the transcript is.
    public var meetingBacklog: Int { meetingWaiting.count }

    public var isLoaded: Bool {
        get async { await engine.isLoaded }
    }

    public func load(model: InstalledModel) async throws {
        await acquire(.dictation)
        defer { release() }
        try await engine.load(model: model)
    }

    public func unload() async {
        await acquire(.dictation)
        defer { release() }
        await engine.unload()
    }

    public func transcribe(samples: [Float], options: TranscribeOptions) async throws -> Transcript {
        try await transcribe(samples: samples, options: options, priority: .dictation)
    }

    public func transcribe(samples: [Float], options: TranscribeOptions,
                           priority: TranscriptionPriority) async throws -> Transcript {
        await acquire(priority)
        defer { release() }
        return try await engine.transcribe(samples: samples, options: options)
    }

    /// Loads `model` if needed and transcribes, as one turn — so nothing can
    /// switch the model between the two.
    public func transcribe(samples: [Float], options: TranscribeOptions,
                           model: InstalledModel,
                           priority: TranscriptionPriority) async throws -> Transcript {
        try await timed(samples: samples, options: options, model: model, priority: priority).transcript
    }

    /// Where a turn's time went: waiting for the engine, loading the
    /// model, and the transcription itself.
    public struct Timing: Sendable, Equatable {
        public var waited: Duration = .zero
        public var loaded: Duration = .zero
        public var transcribed: Duration = .zero
    }

    /// The same turn, with how long each part of it took — for a dictation,
    /// where a second nobody can account for is the complaint.
    public func timed(samples: [Float], options: TranscribeOptions, model: InstalledModel,
                      priority: TranscriptionPriority) async throws -> (transcript: Transcript, timing: Timing) {
        var timing = Timing()
        let clock = ContinuousClock()
        var mark = clock.now
        await acquire(priority)
        defer { release() }
        timing.waited = clock.now - mark
        mark = clock.now
        try await engine.load(model: model)
        timing.loaded = clock.now - mark
        mark = clock.now
        let transcript = try await engine.transcribe(samples: samples, options: options)
        timing.transcribed = clock.now - mark
        return (transcript, timing)
    }

    /// A dictation has begun, or ended.
    ///
    /// While one is in progress no meeting chunk is started: the engine
    /// cannot be interrupted, and a chunk begun a moment before the key was
    /// let go — up to 25 seconds of talk, a second or two of work — was
    /// what the words then waited behind. A chunk already running when the
    /// key goes down finishes while the dictation is still being spoken.
    /// The chunks wait; they are minutes behind at worst, and catch up.
    ///
    /// `stamp` orders the calls, which arrive from tasks of their own: an
    /// older one that lands late changes nothing.
    public func dictationInProgress(_ inProgress: Bool, stamp: Int) {
        guard stamp > holdStamp else { return }
        holdStamp = stamp
        holdsMeetings = inProgress
        if !inProgress, !isBusy, !meetingWaiting.isEmpty {
            isBusy = true
            meetingWaiting.removeFirst().resume()
        }
    }

    // MARK: Turns

    private func acquire(_ priority: TranscriptionPriority) async {
        if !isBusy, !(priority == .meeting && holdsMeetings) {
            isBusy = true
            return
        }
        await withCheckedContinuation { continuation in
            switch priority {
            case .dictation: dictationWaiting.append(continuation)
            case .meeting: meetingWaiting.append(continuation)
            }
        }
        // Handed the turn directly by `release`; `isBusy` never went false.
    }

    private func release() {
        if !dictationWaiting.isEmpty {
            dictationWaiting.removeFirst().resume()
        } else if !meetingWaiting.isEmpty, !holdsMeetings {
            meetingWaiting.removeFirst().resume()
        } else {
            isBusy = false
        }
    }
}
