import CoreML
import Foundation
import WhisperKit

enum TranscriberError: LocalizedError {
    case modelMissing
    var errorDescription: String? { "The speech model is not installed. Open LocalFlow > Models to download one." }
}

/// Wraps WhisperKit (Whisper compiled to Core ML; the encoder runs on the Neural Engine).
/// The model is loaded on demand and released after a period of inactivity.
actor Transcriber {
    static let shared = Transcriber()

    private var kit: WhisperKit?
    private var loadedFolder: String?
    private var lastUse = Date()
    private var idleTask: Task<Void, Never>?

    private func makeConfig(folder: URL, prewarm: Bool) -> WhisperKitConfig {
        WhisperKitConfig(
            modelFolder: folder.path,
            tokenizerFolder: AppPaths.whisperTokenizers,
            computeOptions: ModelComputeOptions(audioEncoderCompute: .cpuAndNeuralEngine, textDecoderCompute: .cpuAndNeuralEngine),
            verbose: false,
            prewarm: prewarm,
            load: true,
            download: false
        )
    }

    private func ensureLoaded(folder: URL) async throws -> WhisperKit {
        if let kit, loadedFolder == folder.path { return kit }
        kit = nil
        let k = try await WhisperKit(makeConfig(folder: folder, prewarm: false))
        kit = k
        loadedFolder = folder.path
        return k
    }

    var isLoaded: Bool { kit != nil }

    /// Called when the user presses the hotkey so loading overlaps with speaking.
    func preload(folder: URL, idleMinutes: Int) async {
        do { _ = try await ensureLoaded(folder: folder) } catch { appLog.error("Whisper preload failed: \(error.localizedDescription)") }
        touch(idleMinutes: idleMinutes)
    }

    /// First-time setup: fetches the tokenizer (one-time download) and specialises the Core ML models for this Mac.
    func install(folder: URL) async throws {
        kit = nil
        let k = try await WhisperKit(makeConfig(folder: folder, prewarm: true))
        kit = k
        loadedFolder = folder.path
        touch(idleMinutes: 2)
    }

    func transcribe(samples: [Float], folder: URL, language: String, multilingual: Bool,
                    biasWords: [String], idleMinutes: Int) async throws -> String {
        let k = try await ensureLoaded(folder: folder)
        var prompt: [Int]? = nil
        if !biasWords.isEmpty, let tok = k.tokenizer {
            let text = " " + biasWords.prefix(40).joined(separator: ", ")
            let ids = tok.encode(text: text).filter { $0 < tok.specialTokens.specialTokenBegin }
            if !ids.isEmpty && ids.count < 120 { prompt = ids }
        }
        let lang: String? = multilingual ? (language == "auto" ? nil : language) : "en"
        let options = DecodingOptions(
            task: .transcribe,
            language: lang,
            temperature: 0,
            temperatureFallbackCount: 2,
            usePrefillPrompt: true,
            detectLanguage: multilingual && lang == nil,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            promptTokens: prompt,
            chunkingStrategy: samples.count > 28 * 16_000 ? .vad : nil
        )
        let results = try await k.transcribe(audioArray: samples, decodeOptions: options)
        touch(idleMinutes: idleMinutes)
        return Transcriber.clean(results.map(\.text).joined(separator: " "), seconds: Double(samples.count) / 16_000)
    }

    static func clean(_ s: String, seconds: Double) -> String {
        var t = s
        // Non-speech tags such as [BLANK_AUDIO], [MUSIC], (silence)
        t = t.replacingOccurrences(of: #"\[[A-Za-z_ ]{2,30}\]"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\((?:silence|music|noise|inaudible|applause|laughter)\)"#, with: " ", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        // Whisper's well-known hallucinations on near-empty audio.
        if seconds < 1.6 {
            let lowered = t.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!"))
            if ["thank you", "thanks for watching", "you", "bye", "thanks"].contains(lowered) && seconds < 0.9 { return "" }
        }
        return t
    }

    private func touch(idleMinutes: Int) {
        lastUse = Date()
        idleTask?.cancel()
        let seconds = Double(max(1, idleMinutes)) * 60
        idleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.unloadIfIdle(after: seconds)
        }
    }

    private func unloadIfIdle(after seconds: Double) async {
        guard Date().timeIntervalSince(lastUse) >= seconds - 1 else { return }
        await unload()
    }

    func unload() async {
        idleTask?.cancel()
        idleTask = nil
        if let k = kit { await k.unloadModels() }
        kit = nil
        loadedFolder = nil
    }
}
