import Foundation

/// Price and measured quality per (provider, model), shown in the Providers
/// "Compare models" list. Same model id can differ per provider (route,
/// price), so ratings are keyed by both.
struct ModelRating: Sendable, Equatable {
    /// USD per hour of audio. 0 = free, nil = price not published.
    let costPerHour: Double?
    /// 1...5 from word accuracy in the benchmark; 0 = not tested.
    let quality: Int
    /// Seconds to transcribe the 13 s benchmark clip, nil = not measured.
    let seconds: Double?
}

enum ModelRatings {
    static func rating(provider: String, model: String) -> ModelRating? {
        table["\(provider)|\(model)"]
    }

    /// "$0.27 / hour" plus a per-minute figure, or Free / not published.
    static func costText(_ costPerHour: Double?) -> String {
        guard let cost = costPerHour else { return L10n.t("Price not published", "السعر غير معلن") }
        if cost == 0 { return L10n.t("Free", "مجاني") }
        let hour = String(format: cost < 0.1 ? "%.3f" : "%.2f", cost)
        let minute = String(format: "%.4f", cost / 60)
        return L10n.t("$\(hour) / hour · $\(minute) / min", "\(hour)$ للساعة · \(minute)$ للدقيقة")
    }

    /// Prices: official list prices (Groq, OpenAI, ElevenLabs, Google, Gemini,
    /// Inworld, Azure Retail Prices API) or, for OpenRouter, the charge it
    /// reported for a 13.4 s clip scaled to an hour (checked 2026-10-22).
    /// Quality and seconds: ModelBenchmarkTests on two Arabic dictations.
    /// Models added in Dec 2026 are not benchmarked yet (quality 0, seconds nil).
    static let table: [String: ModelRating] = [
        "azure-openai|gpt-4o-mini-transcribe": ModelRating(costPerHour: 0.18, quality: 5, seconds: 1.5),
        "azure-openai|gpt-4o-transcribe": ModelRating(costPerHour: 0.36, quality: 1, seconds: 1.1),
        "azure-openai|gpt-4o-transcribe-diarize": ModelRating(costPerHour: 0.36, quality: 5, seconds: 5.0),
        "azure-openai|gpt-transcribe": ModelRating(costPerHour: 0.27, quality: 5, seconds: 2.2),
        "azure-openai|whisper": ModelRating(costPerHour: 0.36, quality: 3, seconds: 1.3),
        "azure-speech|MAI-Transcribe-2.5": ModelRating(costPerHour: nil, quality: 0, seconds: nil),
        "azure-speech|MAI-Transcribe-2": ModelRating(costPerHour: 0.54, quality: 5, seconds: 9.2),
        "azure-speech|azure-speech-standard": ModelRating(costPerHour: 0.36, quality: 4, seconds: 1.2),
        "cohere|cohere-transcribe-2.0": ModelRating(costPerHour: nil, quality: 0, seconds: nil),
        "cohere|cohere-transcribe-arabic-07-2026": ModelRating(costPerHour: nil, quality: 4, seconds: 1.3),
        "elevenlabs|scribe_v2": ModelRating(costPerHour: 0.22, quality: 4, seconds: 1.2),
        "elevenlabs|scribe_v3": ModelRating(costPerHour: 0.20, quality: 4, seconds: 1.4),
        "google|command_and_search": ModelRating(costPerHour: 0.96, quality: 1, seconds: 3.5),
        "google|latest_long": ModelRating(costPerHour: 0.96, quality: 2, seconds: 4.9),
        "google|latest_short": ModelRating(costPerHour: 0.96, quality: 2, seconds: 2.8),
        "google-gemini|gemini-transcribe-1": ModelRating(costPerHour: 0.19, quality: 0, seconds: nil),
        "groq|whisper-large-v3": ModelRating(costPerHour: 0.111, quality: 3, seconds: 1.1),
        "groq|whisper-large-v3-turbo": ModelRating(costPerHour: 0.04, quality: 3, seconds: 0.7),
        "inworld|inworld/inworld-stt-1": ModelRating(costPerHour: 0.15, quality: 4, seconds: 1.5),
        "local-whisper|large-v3-v20240930": ModelRating(costPerHour: 0, quality: 3, seconds: 8.3),
        "openai|gpt-4o-mini-transcribe": ModelRating(costPerHour: 0.18, quality: 5, seconds: 2.7),
        "openai|gpt-4o-transcribe": ModelRating(costPerHour: 0.36, quality: 1, seconds: 1.2),
        "openai|gpt-transcribe": ModelRating(costPerHour: 0.27, quality: 5, seconds: 2.7),
        "openai|whisper-1": ModelRating(costPerHour: 0.36, quality: 3, seconds: 2.0),
        "openrouter|assemblyai/universal-3-5-pro": ModelRating(costPerHour: 0.3, quality: 4, seconds: 1.0),
        "openrouter|assemblyai/universal-3-6-pro": ModelRating(costPerHour: 0.3, quality: 4, seconds: 1.1),
        "openrouter|deepgram/nova-3": ModelRating(costPerHour: 0.258, quality: 3, seconds: 1.8),
        "openrouter|elevenlabs/scribe-v2": ModelRating(costPerHour: 0.22, quality: 5, seconds: 2.1),
        "openrouter|elevenlabs/scribe-v2-medical": ModelRating(costPerHour: 0.22, quality: 3, seconds: 1.2),
        "openrouter|fish-audio/transcribe-1": ModelRating(costPerHour: 0.376, quality: 4, seconds: 1.2),
        "openrouter|google/chirp-3": ModelRating(costPerHour: 1.003, quality: 2, seconds: 3.6),
        "openrouter|google/gemini-3.5-transcribe": ModelRating(costPerHour: 0.274, quality: 5, seconds: 2.9),
        "openrouter|meta/muse-voice-transcribe-1.0": ModelRating(costPerHour: 0.181, quality: 2, seconds: 3.7),
        "openrouter|microsoft/mai-transcribe-2.5": ModelRating(costPerHour: 0.1, quality: 0, seconds: nil),
        "openrouter|microsoft/mai-transcribe-2": ModelRating(costPerHour: 0.1, quality: 5, seconds: 1.1),
        "openrouter|mistralai/voxtral-mini-3b-2507": ModelRating(costPerHour: 0.06, quality: 2, seconds: 1.4),
        "openrouter|mistralai/voxtral-mini-transcribe": ModelRating(costPerHour: 0.175, quality: 2, seconds: 1.0),
        "openrouter|mistralai/voxtral-mini-transcribe-3-0": ModelRating(costPerHour: 0.204, quality: 5, seconds: 1.1),
        "openrouter|mistralai/voxtral-small-24b-2507-stt": ModelRating(costPerHour: 0.18, quality: 5, seconds: 2.8),
        "openrouter|mistralai/voxtral-small-transcribe-3-0": ModelRating(costPerHour: 0.233, quality: 5, seconds: 1.4),
        "openrouter|nvidia/nemotron-3.5-asr-streaming-multilingual-0.6b": ModelRating(costPerHour: 0.012, quality: 3, seconds: 1.6),
        "openrouter|nvidia/nemotron-3.5-transcribe": ModelRating(costPerHour: 0.06, quality: 2, seconds: 3.3),
        "openrouter|openai/whisper-large-v3": ModelRating(costPerHour: 0.111, quality: 2, seconds: 2.5),
        "openrouter|openai/whisper-large-v3-turbo": ModelRating(costPerHour: 0.012, quality: 2, seconds: 1.4),
        "openrouter|qwen/qwen3-asr-0.6b": ModelRating(costPerHour: 0.012, quality: 2, seconds: 1.0),
        "openrouter|qwen/qwen3-asr-1.7b": ModelRating(costPerHour: 0.027, quality: 4, seconds: 1.1),
        "openrouter|x-ai/grok-stt-2.0": ModelRating(costPerHour: 0.1, quality: 5, seconds: 1.4),
        "local-whisper|large-v3-v20240930-turbo": ModelRating(costPerHour: 0, quality: 0, seconds: nil),
        "local-whisper|large-v3-v20240930-turbo-632mb": ModelRating(costPerHour: 0, quality: 0, seconds: nil),
        "local-whisper|large-v3-v20240930-626mb": ModelRating(costPerHour: 0, quality: 0, seconds: nil),
        "local-whisper|distil-large-v3": ModelRating(costPerHour: 0, quality: 0, seconds: nil),
        "local-whisper|large-v3-turbo": ModelRating(costPerHour: 0, quality: 0, seconds: nil),
        "local-whisper|large-v3": ModelRating(costPerHour: 0, quality: 0, seconds: nil),
        "local-whisper|small": ModelRating(costPerHour: 0, quality: 0, seconds: nil),
        "local-whisper|base": ModelRating(costPerHour: 0, quality: 0, seconds: nil),
        "local-whisper|tiny": ModelRating(costPerHour: 0, quality: 0, seconds: nil),
    ]
}
