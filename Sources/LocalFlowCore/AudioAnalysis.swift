import Foundation

/// Energy-based speech detection and silence trimming for 16 kHz mono float audio.
/// Trimming shortens what the speech model has to process (lower latency) and
/// recordings with no speech are rejected before inference (no hallucinated text, no wasted energy).
public enum AudioAnalysis {
    public struct Result: Sendable {
        public let samples: [Float]
        public let hasSpeech: Bool
        public let originalDuration: Double
        public let trimmedDuration: Double
    }

    public static func analyze(_ input: [Float], sampleRate: Int = 16_000, padding: Double = 0.25) -> Result {
        let dur = Double(input.count) / Double(sampleRate)
        let frame = max(1, sampleRate / 50)                      // 20 ms
        let frames = input.count / frame
        guard frames >= 5 else { return Result(samples: input, hasSpeech: false, originalDuration: dur, trimmedDuration: dur) }

        var rms = [Float](repeating: 0, count: frames)
        for f in 0..<frames {
            var sum: Float = 0
            let base = f * frame
            for i in 0..<frame { let v = input[base + i]; sum += v * v }
            rms[f] = (sum / Float(frame)).squareRoot()
        }
        let sorted = rms.sorted()
        let noiseFloor = sorted[max(0, frames / 10)]
        let peak = sorted[frames - 1]
        let threshold = max(noiseFloor * 3, 0.006)
        guard peak > threshold * 1.5 else { return Result(samples: input, hasSpeech: false, originalDuration: dur, trimmedDuration: dur) }

        // Require a few consecutive loud frames so clicks and pops are not treated as speech.
        func isSpeech(_ i: Int) -> Bool { rms[i] > threshold }
        var first: Int?
        var last: Int?
        var run = 0
        for i in 0..<frames {
            if isSpeech(i) { run += 1; if run >= 3, first == nil { first = i - 2 } } else { run = 0 }
        }
        run = 0
        for i in stride(from: frames - 1, through: 0, by: -1) {
            if isSpeech(i) { run += 1; if run >= 3, last == nil { last = i + 2 } } else { run = 0 }
        }
        guard let f = first, let l = last, l >= f else {
            return Result(samples: input, hasSpeech: false, originalDuration: dur, trimmedDuration: dur)
        }
        let pad = Int(padding * Double(sampleRate))
        let start = max(0, f * frame - pad)
        let end = min(input.count, (l + 1) * frame + pad)
        let out = Array(input[start..<end])
        return Result(samples: out, hasSpeech: true, originalDuration: dur, trimmedDuration: Double(out.count) / Double(sampleRate))
    }
}
