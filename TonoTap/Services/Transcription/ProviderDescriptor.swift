import Foundation

/// Lightweight descriptor for a transcription provider.
/// Add a new provider by creating a new ProviderDescriptor instance: no other changes needed.
struct ProviderDescriptor: Identifiable, Sendable {
    let id: String  // unique, stable, used in settings.json e.g. "groq", "google"
    let displayName: String  // shown in UI e.g. "Groq Whisper"
    let iconName: String  // SF Symbol name e.g. "bolt.fill"
    let tagline: String  // one-line description shown in the provider card
    let keychainAccount: String  // key used in KeychainService.getAPIKey(for:)
    let availableModels: [String]  // list shown in the model picker
    let defaultModel: String  // pre-selected when no settings saved
    let defaultLanguage: String  // language code default e.g. "ar" or "ar-SA"
    let capabilities: ProviderCapabilities

    /// Factory that builds a ready-to-use TranscriptionProvider from the stored API key and settings.
    /// Returns nil if the API key is missing. Fourth dictionary carries per-job options
    /// (language, mode, customVocabulary, enableDiarization, enableTimestamps for Gemini).
    let makeTranscriber: @Sendable (String, String, String, [String: String]) -> any TranscriptionProvider
    //                              apiKey  model   language  providerOptions

    func validate(requestSeconds: TimeInterval, options: [String: String] = [:]) -> ValidationResult {
        if !capabilities.isDurationCompatible(requestSeconds) {
            return .incompatible(reason: capabilities.explanationForIncompatibleDuration(fileSeconds: requestSeconds))
        }
        if id == "google-gemini" {
            let geminiSettings = GeminiProviderSettings.fromProviderOptions(options, fallback: GeminiProviderSettings())
            if !options.isEmpty {
                let result = geminiSettings.validate()
                if case .incompatible = result { return result }
            }
        }
        return .ok
    }
}
