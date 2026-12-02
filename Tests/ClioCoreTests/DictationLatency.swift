import Testing
import Foundation
import WhisperKit
@testable import ClioCore

/// Where the time between letting go of the key and the words goes.
///
///     CLIO_INTEGRATION=1 swift test --filter DictationLatency
///     CLIO_LATENCY_IDLE=300 CLIO_INTEGRATION=1 swift test --filter DictationLatency   # …and after five minutes of nothing
///
/// On the installed speech model, downloading nothing: the load, the first
/// transcription after it, the ones after that, one after sitting idle,
/// and the same clip with the language given instead of detected.
private let enabled = ProcessInfo.processInfo.environment["CLIO_INTEGRATION"] != nil

@Suite("DictationLatency", .enabled(if: enabled), .serialized)
struct DictationLatency {

    private func speak(_ text: String) throws -> [Float] {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("clio-latency-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: file) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-r", "175", "-o", file.path, text]
        try say.run()
        say.waitUntilExit()
        return try AudioProcessor.loadAudioAsFloatArray(fromPath: file.path)
    }

    private func timed(_ what: String, _ work: () async throws -> Void) async rethrows {
        let began = ContinuousClock.now
        try await work()
        let took = ContinuousClock.now - began
        let ms = Double(took.components.seconds) * 1000 + Double(took.components.attoseconds) / 1e15
        print("[latency] \(what): \(Int(ms)) ms")
    }

    @Test("Load, first transcription, later ones, one after idling, and with the language given")
    func whereTheTimeGoes() async throws {
        let manager = await ModelManager()
        let wanted = ProcessInfo.processInfo.environment["CLIO_INTEGRATION_MODEL"]
        let installed = await manager.installed(.speech)
        guard let model = installed.first(where: { $0.id == wanted }) ?? installed.first else {
            print("[latency] no speech model installed; skipping")
            return
        }
        let short = try speak("Let's move the review to Thursday.")
        let long = try speak("Let's move the review to Thursday, and ask Ana to bring the numbers "
                             + "for the second quarter, because the first draft left them out.")
        print("[latency] \(model.id); clips \(short.count / 16_000) s and \(long.count / 16_000) s")
        let engine = WhisperKitEngine()
        let detect = TranscribeOptions()
        let english = TranscribeOptions(language: "en")

        try await timed("load") { try await engine.load(model: model) }
        try await timed("first, short, language detected") { _ = try await engine.transcribe(samples: short, options: detect) }
        for _ in 0..<3 {
            try await timed("again, short, language detected") { _ = try await engine.transcribe(samples: short, options: detect) }
        }
        for _ in 0..<3 {
            try await timed("again, short, language given") { _ = try await engine.transcribe(samples: short, options: english) }
        }
        try await timed("long, language detected") { _ = try await engine.transcribe(samples: long, options: detect) }
        try await timed("long, language given") { _ = try await engine.transcribe(samples: long, options: english) }

        let idle = ProcessInfo.processInfo.environment["CLIO_LATENCY_IDLE"].flatMap(Int.init) ?? 45
        for wait in [idle, idle] {
            try await Task.sleep(for: .seconds(wait))
            try await timed("after \(wait) s idle, short, language detected") {
                _ = try await engine.transcribe(samples: short, options: detect)
            }
            try await timed("straight after, short") { _ = try await engine.transcribe(samples: short, options: detect) }
        }
    }
}
