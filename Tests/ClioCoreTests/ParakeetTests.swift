import Testing
import Foundation
import WhisperKit
@testable import ClioCore

// MARK: - Which engine a folder is for

private func folder(holding names: [String]) throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("clio-parakeet-\(UUID().uuidString)")
    for name in names {
        let url = root.appendingPathComponent(name)
        if name.hasSuffix(".mlmodelc") {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } else {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: url)
        }
    }
    return root
}

@MainActor
@Test("A speech model's engine is read from its folder: Whisper, Parakeet v2, Parakeet v3")
func speechFamilyFromTheFolder() throws {
    let whisper = try folder(holding: ["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc"])
    let v2 = try folder(holding: ["Encoder.mlmodelc", "JointDecision.mlmodelc", "parakeet_vocab.json"])
    let v3 = try folder(holding: ["Encoder.mlmodelc", "JointDecisionv3.mlmodelc", "parakeet_vocab.json"])
    defer { [whisper, v2, v3].forEach { try? FileManager.default.removeItem(at: $0) } }

    #expect(SpeechFamily(folder: whisper) == .whisper)
    #expect(SpeechFamily(folder: v2) == .parakeetV2)
    #expect(SpeechFamily(folder: v3) == .parakeetV3)
    // All three are speech models to the manager: compiled Core ML at the top.
    #expect([whisper, v2, v3].allSatisfy { ModelManager.kind(of: $0) == .speech })
}

@Test("The catalog offers both Parakeets, and takes only what the engine loads from their repos")
func catalogHasParakeet() throws {
    // Resources/models.json in the checkout, which is what ships.
    let shipped = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/models.json")
    for catalog in [ModelCatalog.builtIn, try #require(ModelCatalog.decode(contentsOf: shipped))] {
        let v3 = try #require(catalog.first { $0.id == "parakeet-tdt-0.6b-v3" })
        let v2 = try #require(catalog.first { $0.id == "parakeet-tdt-0.6b-v2" })
        #expect(v3.kind == .speech && v2.kind == .speech)
        #expect(v3.languages == .multilingual && v2.languages == .english)
        #expect(v3.repoPath == "" && v2.repoPath == "")
        #expect(v3.tokenizerRepo == nil && v2.tokenizerRepo == nil)

        #expect(v3.wants(path: "Encoder.mlmodelc/weights/weight.bin"))
        #expect(v3.wants(path: "JointDecisionv3.mlmodelc/model.mil"))
        #expect(v3.wants(path: "parakeet_vocab.json"))
        // The repo's other builds of the same model, and its sources.
        #expect(!v3.wants(path: "Encoder_v2.mlmodelc/weights/weight.bin"))
        #expect(!v3.wants(path: "EncoderInt4.mlmodelc/weights/weight.bin"))
        #expect(!v3.wants(path: "JointDecision.mlmodelc/model.mil"))
        #expect(!v3.wants(path: "parakeet_v3_vocab.json"))
        #expect(!v3.wants(path: "mlpackages/Encoder.mlpackage/Manifest.json"))
        #expect(v2.wants(path: "JointDecision.mlmodelc/model.mil"))
        #expect(!v2.wants(path: "ParakeetEncoder.mlmodelc/weights/weight.bin"))
    }
    // A model with no list takes its whole folder, as before.
    let whisper = try #require(ModelCatalog.builtIn.first { $0.id == ModelCatalog.defaultModelID })
    #expect(whisper.wants(path: "anything/at/all"))
}

@Test("Parakeet's words become sentences, each timed from its first word to its last")
func parakeetSentences() {
    let words: [(text: String, start: Double, end: Double)] = [
        ("Shall", 0.2, 0.4), ("we", 0.4, 0.5), ("start?", 0.5, 0.9),
        ("Yes,", 1.4, 1.6), ("go", 1.6, 1.7), ("ahead.", 1.7, 2.1),
        ("and", 2.5, 2.6), ("then", 2.6, 2.8),
    ]
    #expect(ParakeetEngine.sentences(words) == [
        Transcript.Segment(start: 0.2, end: 0.9, text: "Shall we start?"),
        Transcript.Segment(start: 1.4, end: 2.1, text: "Yes, go ahead."),
        Transcript.Segment(start: 2.5, end: 2.8, text: "and then"),
    ])
    #expect(ParakeetEngine.sentences([]).isEmpty)
}

// MARK: - One engine at a time

private actor ScriptedEngine: TranscriptionEngine {
    let says: String
    private(set) var loaded: String?
    private(set) var unloads = 0

    init(says: String) { self.says = says }

    var isLoaded: Bool { loaded != nil }
    func load(model: InstalledModel) async throws { loaded = model.id }
    func unload() async {
        loaded = nil
        unloads += 1
    }
    func transcribe(samples: [Float], options: TranscribeOptions) async throws -> Transcript {
        Transcript(text: says)
    }
}

@Test("The app's engine gives a model to Whisper or to Parakeet, and lets the other go")
func oneEngineAtATime() async throws {
    let whisperFolder = try folder(holding: ["AudioEncoder.mlmodelc"])
    let parakeetFolder = try folder(holding: ["Encoder.mlmodelc", "JointDecisionv3.mlmodelc",
                                              "parakeet_vocab.json"])
    defer { [whisperFolder, parakeetFolder].forEach { try? FileManager.default.removeItem(at: $0) } }
    let whisperModel = InstalledModel(id: "w", displayName: "W", sizeBytes: 1, url: whisperFolder)
    let parakeetModel = InstalledModel(id: "p", displayName: "P", sizeBytes: 1, url: parakeetFolder)

    let whisper = ScriptedEngine(says: "whisper")
    let parakeet = ScriptedEngine(says: "parakeet")
    let engine = SpeechEngine(whisper: whisper, parakeet: parakeet)
    #expect(await engine.isLoaded == false)
    await #expect(throws: (any Error).self) {
        _ = try await engine.transcribe(samples: [0], options: TranscribeOptions())
    }

    try await engine.load(model: whisperModel)
    #expect(try await engine.transcribe(samples: [0], options: TranscribeOptions()).text == "whisper")

    try await engine.load(model: parakeetModel)
    #expect(try await engine.transcribe(samples: [0], options: TranscribeOptions()).text == "parakeet")
    #expect(await whisper.loaded == nil)
    #expect(await parakeet.loaded == "p")

    try await engine.load(model: whisperModel)
    #expect(await parakeet.loaded == nil)
    #expect(await whisper.loaded == "w")

    await engine.unload()
    #expect(await engine.isLoaded == false)
    #expect(await whisper.loaded == nil)
}

// MARK: - The real models

/// Each Parakeet downloaded through ModelManager as the app does it, loaded
/// from that folder, and given macOS's own voice.
///
///     CLIO_INTEGRATION=1 swift test --filter ParakeetIntegration   # the first run downloads 950 MB into /tmp
private let enabled = ProcessInfo.processInfo.environment["CLIO_INTEGRATION"] != nil

@Suite("ParakeetIntegration", .enabled(if: enabled), .serialized)
struct ParakeetIntegration {

    private func speak(_ text: String, voice: String? = nil) throws -> [Float] {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("clio-parakeet-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: file) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = (voice.map { ["-v", $0] } ?? []) + ["-r", "170", "-o", file.path, text]
        try say.run()
        say.waitUntilExit()
        return try AudioProcessor.loadAudioAsFloatArray(fromPath: file.path)
    }

    /// Kept between runs, as the Whisper suite keeps its own.
    private var root: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("clio-integration-models", isDirectory: true)
    }

    private func install(_ id: String) async throws -> InstalledModel {
        let model = try #require(ModelCatalog.builtIn.first { $0.id == id })
        let manager = await ModelManager(
            modelsDirectory: root,
            huggingFaceCache: URL(fileURLWithPath: "/nonexistent"))
        // Whole only with its vocabulary, the last file asked for.
        let vocabulary = root.appendingPathComponent(id).appendingPathComponent("parakeet_vocab.json")
        if !FileManager.default.fileExists(atPath: vocabulary.path) {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(id))
            await manager.refreshInstalled()
            await manager.download(model)
            while await manager.isDownloading(id) {
                try await Task.sleep(for: .milliseconds(250))
            }
            if let failure = await manager.failures[id] {
                Issue.record("download failed: \(failure)")
            }
        }
        await manager.refreshInstalled()
        return try #require(await manager.installedModel(id: id))
    }

    private func milliseconds(_ work: () async throws -> Void) async rethrows -> Int {
        let began = ContinuousClock.now
        try await work()
        let took = ContinuousClock.now - began
        return Int(Double(took.components.seconds) * 1000 + Double(took.components.attoseconds) / 1e15)
    }

    @Test("Each Parakeet, downloaded as the app does it, transcribes speech with nothing but its folder",
          arguments: ["parakeet-tdt-0.6b-v3", "parakeet-tdt-0.6b-v2"])
    func transcribes(id: String) async throws {
        let installed = try await install(id)
        #expect(installed.kind == .speech)
        #expect(installed.speechFamily == (id.hasSuffix("v3") ? .parakeetV3 : .parakeetV2))
        // Only what was asked for came down.
        let contents = try FileManager.default.contentsOfDirectory(atPath: installed.url.path)
        #expect(contents.filter { !$0.hasPrefix(".") }.count == 5)
        print("[parakeet] \(id): \(installed.sizeBytes / 1_000_000) MB on disk")

        // Through the engine the app uses, so the choice of engine is part of it.
        let engine = SpeechEngine()
        let load = try await milliseconds { try await engine.load(model: installed) }
        #expect(await engine.isLoaded)

        let short = try speak("The quick brown fox jumps over the lazy dog.")
        var transcript = Transcript(text: "")
        let first = try await milliseconds {
            transcript = try await engine.transcribe(samples: short, options: TranscribeOptions(language: "en"))
        }
        print("[parakeet] \(id): \(transcript.text)")
        #expect(transcript.text.lowercased().contains("quick brown fox"))
        #expect(transcript.text.lowercased().contains("lazy dog"))
        let again = try await milliseconds {
            _ = try await engine.transcribe(samples: short, options: TranscribeOptions())
        }

        // Past one of the model's windows, and in sentences a meeting can divide.
        let long = try speak("Shall we move the review to Thursday? Yes, that works for me. "
            + "Then ask Ana to bring the numbers for the second quarter, because the first draft left them out. "
            + "After that we should look at the release notes, which nobody has written yet. "
            + "I can take those on Friday morning, before the planning call starts.")
        var longTranscript = Transcript(text: "")
        let longTook = try await milliseconds {
            longTranscript = try await engine.transcribe(samples: long, options: TranscribeOptions())
        }
        print("[parakeet] \(id): \(long.count / 16_000) s of speech: \(longTranscript.text)")
        for segment in longTranscript.segments {
            print(String(format: "[parakeet]   %5.1f–%5.1f  %@", segment.start, segment.end, segment.text))
        }
        let text = longTranscript.text.lowercased()
        #expect(text.contains("thursday"))
        #expect(text.contains("planning call"))
        // How many depends on where the model puts its full stops: v2 ran three
        // of these sentences together with commas.
        #expect(longTranscript.segments.count >= 2)
        #expect(longTranscript.segments.allSatisfy { $0.end >= $0.start && $0.end <= longTranscript.duration + 0.01 })
        #expect(zip(longTranscript.segments, longTranscript.segments.dropFirst()).allSatisfy { $0.start <= $1.start })

        // Silence is nothing said, not an error.
        let silence = try await engine.transcribe(samples: [Float](repeating: 0, count: 48_000),
                                                  options: TranscribeOptions())
        print("[parakeet] \(id): three seconds of silence: \(silence.text.debugDescription)")
        #expect(silence.text.isEmpty)
        let nothing = try await engine.transcribe(samples: [], options: TranscribeOptions())
        #expect(nothing.text.isEmpty)

        print("[parakeet] \(id): load \(load) ms, first \(first) ms, again \(again) ms, "
              + "\(long.count / 16_000) s in \(longTook) ms")
        await engine.unload()
        #expect(await engine.isLoaded == false)
    }

    @Test("v3 writes the language it hears")
    func german() async throws {
        let installed = try await install("parakeet-tdt-0.6b-v3")
        let engine = SpeechEngine()
        try await engine.load(model: installed)
        guard let samples = try? speak("Guten Morgen, wir treffen uns am Donnerstag um zehn Uhr.", voice: "Anna"),
              samples.count > 16_000 else {
            print("[parakeet] no German voice installed; skipping")
            return
        }
        let transcript = try await engine.transcribe(samples: samples, options: TranscribeOptions())
        print("[parakeet] German: \(transcript.text)")
        #expect(transcript.text.lowercased().contains("donnerstag"))
        await engine.unload()
    }
}
