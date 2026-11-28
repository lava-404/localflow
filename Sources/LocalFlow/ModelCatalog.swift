import Foundation

struct WhisperModelInfo: Identifiable, Hashable {
    let id: String            // folder name in argmaxinc/whisperkit-coreml
    let title: String
    let approxMB: Int
    let multilingual: Bool
    let note: String
}

struct LLMModelInfo: Identifiable, Hashable {
    let id: String            // Hugging Face repo id (MLX 4-bit)
    let title: String
    let approxMB: Int
    let note: String
}

enum ModelCatalog {
    static let defaultWhisper = "openai_whisper-small.en"
    static let defaultLLM = "mlx-community/Qwen2.5-1.5B-Instruct-4bit"

    static let whisper: [WhisperModelInfo] = [
        WhisperModelInfo(id: "openai_whisper-base.en", title: "Whisper Base (English)", approxMB: 145, multilingual: false,
                         note: "Fastest and smallest. Good for clear speech on any Apple Silicon Mac."),
        WhisperModelInfo(id: "openai_whisper-small.en", title: "Whisper Small (English)", approxMB: 490, multilingual: false,
                         note: "Recommended balance of speed and accuracy for English."),
        WhisperModelInfo(id: "openai_whisper-large-v3-v20240930_turbo_632MB", title: "Whisper Large-v3 Turbo (multilingual)", approxMB: 632, multilingual: true,
                         note: "Best accuracy, 99 languages, handles accents and mixed speech. Slower than Small on base M1."),
    ]

    static let llm: [LLMModelInfo] = [
        LLMModelInfo(id: "mlx-community/Qwen2.5-0.5B-Instruct-4bit", title: "Qwen2.5 0.5B", approxMB: 290,
                     note: "Fastest, lowest memory. Handles basic grammar fixes."),
        LLMModelInfo(id: "mlx-community/Qwen2.5-1.5B-Instruct-4bit", title: "Qwen2.5 1.5B", approxMB: 870,
                     note: "Recommended. Good grammar and cleanup quality at low latency."),
        LLMModelInfo(id: "mlx-community/Qwen2.5-3B-Instruct-4bit", title: "Qwen2.5 3B", approxMB: 1750,
                     note: "Highest quality edits. Needs more memory and is slower."),
    ]

    static func whisperInfo(_ id: String) -> WhisperModelInfo? { whisper.first { $0.id == id } }

    static let languages: [(code: String, name: String)] = [
        ("auto", "Detect automatically"), ("en", "English"), ("hi", "Hindi"), ("es", "Spanish"), ("fr", "French"),
        ("de", "German"), ("it", "Italian"), ("pt", "Portuguese"), ("nl", "Dutch"), ("ja", "Japanese"), ("ko", "Korean"),
        ("zh", "Chinese"), ("ar", "Arabic"), ("ru", "Russian"), ("tr", "Turkish"), ("pl", "Polish"), ("mr", "Marathi"),
        ("ta", "Tamil"), ("te", "Telugu"), ("bn", "Bengali"), ("gu", "Gujarati"), ("ur", "Urdu"),
    ]
}
