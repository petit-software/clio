import Foundation
import WhisperKit

/// Trims leading and trailing silence before transcription (§5.3).
///
/// This is the cheapest latency win available: Whisper pads every clip to a
/// 30-second window internally, so seconds of silence at either end are
/// seconds of inference spent on nothing.
///
/// The spec plans for Silero via onnxruntime. WhisperKit already ships an
/// energy VAD, which means no extra dependency and no ~2 MB model to bundle —
/// so that is what this uses. Silero would slot in behind the same function if
/// noisy rooms ever prove the energy gate is not enough.
public enum VoiceActivityTrimmer {

    public struct Result: Sendable, Equatable {
        public var samples: [Float]
        public var trimmedLeadingSeconds: Double
        public var trimmedTrailingSeconds: Double

        public var totalTrimmedSeconds: Double {
            trimmedLeadingSeconds + trimmedTrailingSeconds
        }
    }

    /// Padding kept around detected speech so the gate cannot clip a soft
    /// consonant at the start or end of an utterance.
    static let paddingSeconds: Double = 0.12

    /// The quietest a clip's loudest tenth of a second may be and still be
    /// taken for someone speaking: −48 dBFS. A room with nobody talking in
    /// it sits under this on every microphone tried; someone talking, even
    /// well away from a display's microphone, is over it.
    static let faintestSpeech: Float = 0.004

    /// Returns nil when the clip contains no speech at all — the caller turns
    /// that into "nothing heard" rather than paying for a transcription that
    /// will come back empty.
    ///
    /// The slider's threshold is where the cut is made when anything
    /// reaches it. When nothing does, the clip is not thrown away for
    /// that: the threshold is a fixed loudness, and the same voice is
    /// 15 dB quieter into a display across a desk than into a laptop.
    /// "No speech detected", with the pill's bars moving to every word,
    /// was a threshold of −31 dBFS and a voice that peaked under it. So a
    /// clip whose loudest moment is over `faintestSpeech` is trimmed
    /// against itself instead — kept where it is within 12 dB of that
    /// moment — and only one quieter than that throughout is nothing.
    public static func trim(_ samples: [Float],
                            sensitivity: Double,
                            sampleRate: Double = AudioRecorder.sampleRate) -> Result? {
        guard !samples.isEmpty else { return nil }

        let frame = max(1, Int(0.1 * sampleRate))
        var loudness: [Float] = []
        loudness.reserveCapacity(samples.count / frame + 1)
        var index = 0
        while index < samples.count {
            let end = min(index + frame, samples.count)
            var sum: Float = 0
            for sample in samples[index..<end] { sum += sample * sample }
            loudness.append((sum / Float(end - index)).squareRoot())
            index = end
        }

        var threshold = energyThreshold(for: sensitivity)
        let loudest = loudness.max() ?? 0
        if loudest <= threshold {
            guard loudest > faintestSpeech else { return nil }
            threshold = max(faintestSpeech, loudest / 4)
        }
        guard let firstActive = loudness.firstIndex(where: { $0 > threshold }),
              let lastActive = loudness.lastIndex(where: { $0 > threshold })
        else { return nil }

        let padding = Int(Self.paddingSeconds * sampleRate)

        let start = max(0, firstActive * frame - padding)
        let end = min(samples.count, (lastActive + 1) * frame + padding)
        guard start < end else { return nil }

        return Result(
            samples: Array(samples[start..<end]),
            trimmedLeadingSeconds: Double(start) / sampleRate,
            trimmedTrailingSeconds: Double(samples.count - end) / sampleRate)
    }

    /// Maps the 0…1 slider onto an energy threshold.
    ///
    /// Inverted: a *more* sensitive setting must detect quieter speech, which
    /// means a *lower* threshold. Midpoint lands near WhisperKit's own 0.02
    /// default so the middle of the slider is the tuned value.
    public static func energyThreshold(for sensitivity: Double) -> Float {
        let clamped = min(1, max(0, sensitivity))
        return Float(0.05 - clamped * 0.048)
    }

    /// Where a loudness sits on the level in Settings, 0…1: decibels from
    /// -60 to -10, a window that does not move. The threshold is drawn on
    /// the same scale (-54 dB at the most sensitive, -26 at the least), so
    /// a sound past the mark is one the trimmer keeps.
    public static func meterPosition(ofLoudness rms: Float) -> Float {
        let db = 20 * log10(max(rms, 1e-7))
        return min(1, max(0, (db + 60) / 50))
    }
}
