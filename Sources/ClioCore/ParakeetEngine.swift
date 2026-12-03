import Foundation
import FluidAudio

/// Which engine runs a speech model, read from what is in its folder — as
/// its kind is. A Parakeet folder has the vocabulary FluidAudio reads
/// beside its compiled models; a WhisperKit folder has none.
public enum SpeechFamily: Sendable, Equatable {
    case whisper
    /// NVIDIA Parakeet TDT 0.6B v2: English.
    case parakeetV2
    /// NVIDIA Parakeet TDT 0.6B v3: 25 European languages.
    case parakeetV3

    /// The file only a Parakeet folder has.
    static let parakeetVocabulary = "parakeet_vocab.json"
    /// The joint only v3 has: it gives its best few tokens, not one.
    static let parakeetV3Joint = "JointDecisionv3.mlmodelc"

    public init(folder: URL) {
        let manager = FileManager.default
        func has(_ name: String) -> Bool {
            manager.fileExists(atPath: folder.appendingPathComponent(name).path)
        }
        if has(Self.parakeetVocabulary) {
            self = has(Self.parakeetV3Joint) ? .parakeetV3 : .parakeetV2
        } else {
            self = .whisper
        }
    }

    public var isParakeet: Bool { self != .whisper }
}

public extension InstalledModel {
    /// The engine a speech model is for. Whisper for anything else, which
    /// is never asked.
    var speechFamily: SpeechFamily { SpeechFamily(folder: url) }
}

/// NVIDIA's Parakeet TDT, run by FluidAudio on Core ML.
///
/// A transducer, not Whisper: it hears one language at a time without being
/// told which, cannot translate, and takes no prompt — so the vocabulary and
/// "translate to English" of `TranscribeOptions` are not used, and the
/// language only as a hint to v3 about which alphabet to write in.
///
/// Loaded with `loadLocal`, from the folder ModelManager installed: the
/// library's own loaders download what is missing, and nothing here may
/// reach for the network.
public actor ParakeetEngine: TranscriptionEngine {

    public enum EngineError: LocalizedError {
        case notLoaded
        case modelFolderMissing(String)
        case notParakeet(String)

        public var errorDescription: String? {
            switch self {
            case .notLoaded:
                return "The transcription model is not loaded yet."
            case .modelFolderMissing(let path):
                return "The model folder is missing at \(path)."
            case .notParakeet(let id):
                return "\(id) is not a Parakeet model."
            }
        }
    }

    private var manager: AsrManager?
    private var decoderLayers = 2
    private var loadedModelID: String?

    public init() {}

    public var isLoaded: Bool { manager != nil }

    public var currentModelID: String? { loadedModelID }

    public func load(model: InstalledModel) async throws {
        if loadedModelID == model.id, manager != nil { return }
        guard FileManager.default.fileExists(atPath: model.url.path) else {
            throw EngineError.modelFolderMissing(model.url.path)
        }
        let version: AsrModelVersion
        switch model.speechFamily {
        case .parakeetV2: version = .v2
        case .parakeetV3: version = .v3
        case .whisper: throw EngineError.notParakeet(model.id)
        }
        if manager != nil { await unload() }

        // Through the link, for a model added from elsewhere.
        let models = try AsrModels.loadLocal(from: model.url.resolvingSymlinksInPath(),
                                             version: version)
        manager = AsrManager(models: models)
        decoderLayers = version.decoderLayers
        loadedModelID = model.id
    }

    public func unload() async {
        await manager?.cleanup()
        manager = nil
        loadedModelID = nil
    }

    public func transcribe(samples: [Float],
                           options: TranscribeOptions) async throws -> Transcript {
        guard let manager else { throw EngineError.notLoaded }
        let duration = Double(samples.count) / AudioRecorder.sampleRate
        // Nothing to hear is nothing said; the model wants a second of
        // audio at least and is given silence to make one up.
        guard !samples.isEmpty else { return Transcript(text: "", duration: duration) }
        var padded = samples
        let least = Int(AudioRecorder.sampleRate)
        if padded.count < least {
            padded.append(contentsOf: [Float](repeating: 0, count: least - padded.count))
        }

        // A state per call: a dictation or a meeting's chunk is whole in
        // itself, and nothing said before it should lean on it.
        var state = TdtDecoderState.make(decoderLayers: decoderLayers)
        let language = options.language.flatMap { Language(rawValue: $0) }
        let result = try await manager.transcribe(padded, decoderState: &state, language: language)

        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = buildWordTimings(from: result.tokenTimings ?? []).map {
            (text: $0.word, start: $0.startTime, end: min($0.endTime, duration))
        }
        return Transcript(text: text, language: options.language, duration: duration,
                          segments: text.isEmpty ? [] : Self.sentences(words))
    }

    /// The words in sentences, each with when it was said: what a meeting
    /// divides a line by when two people spoke in it. Whisper writes its
    /// text in such pieces; Parakeet times every word, and a piece ends
    /// where a word ends a sentence.
    static func sentences(_ words: [(text: String, start: Double, end: Double)]) -> [Transcript.Segment] {
        var segments: [Transcript.Segment] = []
        var current: [String] = []
        var start = 0.0
        var end = 0.0
        func flush() {
            guard !current.isEmpty else { return }
            segments.append(Transcript.Segment(start: start, end: max(start, end),
                                               text: current.joined(separator: " ")))
            current = []
        }
        for word in words {
            if current.isEmpty { start = word.start }
            current.append(word.text)
            end = word.end
            if let last = word.text.last, ".?!…".contains(last) { flush() }
        }
        flush()
        return segments
    }
}

/// The engine the app runs: Whisper or Parakeet, whichever the model
/// loaded is for. One of them holds a model at a time — loading for the
/// other lets the first go.
public actor SpeechEngine: TranscriptionEngine {
    private let whisper: any TranscriptionEngine
    private let parakeet: any TranscriptionEngine
    private var current: (any TranscriptionEngine)?

    public init(whisper: any TranscriptionEngine = WhisperKitEngine(),
                parakeet: any TranscriptionEngine = ParakeetEngine()) {
        self.whisper = whisper
        self.parakeet = parakeet
    }

    public var isLoaded: Bool {
        get async { await current?.isLoaded ?? false }
    }

    public func load(model: InstalledModel) async throws {
        let wanted = model.speechFamily.isParakeet ? parakeet : whisper
        if let current, current !== wanted {
            await current.unload()
            self.current = nil
        }
        try await wanted.load(model: model)
        current = wanted
    }

    public func unload() async {
        await current?.unload()
        current = nil
    }

    public func transcribe(samples: [Float],
                           options: TranscribeOptions) async throws -> Transcript {
        guard let current else { throw WhisperKitEngine.EngineError.notLoaded }
        return try await current.transcribe(samples: samples, options: options)
    }
}
