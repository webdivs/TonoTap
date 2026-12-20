import Foundation

/// What the LLM pass does to the transcription before pasting.
enum PostProcessingMode: String, Codable, CaseIterable, Sendable {
    case off
    case cleanup
    case translateToEnglish = "translate_en"
    case promptPolish = "prompt_polish"

    var localizedName: String {
        switch self {
        case .off: L10n.t("Off", "إيقاف")
        case .cleanup: L10n.t("Clean up", "تنظيف")
        case .translateToEnglish: L10n.t("Translate → English", "ترجمة → إنجليزي")
        case .promptPolish: L10n.t("Polish as prompt", "صقل كبرومبت")
        }
    }

    /// Short badge for the menu popover.
    var badge: String? {
        switch self {
        case .off: nil
        case .cleanup: L10n.t("Clean", "تنظيف")
        case .translateToEnglish: "→ EN"
        case .promptPolish: L10n.t("Prompt", "برومبت")
        }
    }

    /// System prompt for the LLM. The transcription is sent as the user message;
    /// the model must return ONLY the rewritten text.
    var systemPrompt: String? {
        switch self {
        case .off:
            return nil
        case .cleanup:
            return """
                You clean up dictated text. Remove filler words (e.g. "يعني", "اه", "um"), \
                false starts, and immediate self-corrections; fix punctuation and obvious \
                transcription slips. Keep the original language, dialect, tone, meaning, \
                and technical terms exactly as spoken. Return ONLY the cleaned text: \
                no explanations, no quotes.
                """
        case .translateToEnglish:
            return """
                You translate dictated Arabic (any dialect) into clear, natural English. \
                Remove filler words and false starts. Keep technical terms, product names, \
                and code identifiers as-is. Preserve the speaker's intent and level of \
                detail. If parts are already English, keep them. Return ONLY the English \
                text: no explanations, no quotes.
                """
        case .promptPolish:
            return """
                You rewrite dictated speech into a well-structured instruction/prompt for \
                an AI coding assistant. Organize the request clearly (goal, context, \
                constraints if present), remove filler and repetition, and keep ALL \
                technical details. Write in English unless the dictation is clearly meant \
                to stay in Arabic. Return ONLY the rewritten prompt: no explanations.
                """
        }
    }
}

/// How much the reasoning model thinks before answering (`reasoning_effort`).
/// Low keeps the pass under a second for dictation-sized text.
enum PostProcessingReasoning: String, Codable, CaseIterable, Sendable {
    case low
    case medium
    case high

    var localizedName: String {
        switch self {
        case .low: L10n.t("Low (fastest)", "منخفض (الأسرع)")
        case .medium: L10n.t("Medium", "متوسط")
        case .high: L10n.t("High (slowest)", "عالٍ (الأبطأ)")
        }
    }
}

/// Settings for the optional LLM pass (runs on Groq chat completions using the
/// already-stored Groq API key).
struct PostProcessingSettings: Codable, Sendable {
    /// Groq production models tested with Arabic dictation (Dec 2026).
    /// llama-3.3-70b-versatile was shut down by Groq (404 model_not_found);
    /// gpt-oss-120b is Groq's named replacement.
    static let defaultModel = "openai/gpt-oss-120b"
    static let models = [defaultModel, "openai/gpt-oss-20b"]

    var mode: PostProcessingMode = .off
    var model: String = PostProcessingSettings.defaultModel
    var reasoningEffort: PostProcessingReasoning = .low
    /// Optional extra guidance appended to the system prompt (e.g. glossary notes).
    var customInstruction: String = ""

    init() {}

    private enum CodingKeys: String, CodingKey {
        case mode
        case model
        case reasoningEffort = "reasoning_effort"
        case customInstruction = "custom_instruction"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mode = try container.decodeIfPresent(PostProcessingMode.self, forKey: .mode) ?? .off
        let saved = try container.decodeIfPresent(String.self, forKey: .model) ?? Self.defaultModel
        model = Self.validModel(saved)
        let effort = try container.decodeIfPresent(String.self, forKey: .reasoningEffort) ?? PostProcessingReasoning.low.rawValue
        reasoningEffort = PostProcessingReasoning(rawValue: effort) ?? .low
        customInstruction = try container.decodeIfPresent(String.self, forKey: .customInstruction) ?? ""
    }

    /// A saved model outside the tested list (a retired model, or free text
    /// from the old text field) falls back to the default, and is logged.
    static func validModel(_ saved: String) -> String {
        models.contains(saved) ? saved : SettingsMigration.replaced("post_processing.model", from: saved, to: defaultModel)
    }
}
