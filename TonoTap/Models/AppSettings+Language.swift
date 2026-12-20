import Foundation

extension AppSettings {
    /// Sets one provider's dictation language to Arabic ("ar") or English
    /// ("en") in that provider's own format. A regional variant the user
    /// already picked is kept (Google "ar-EG" stays "ar-EG" when choosing Arabic).
    mutating func setDictationLanguage(_ base: String, forProvider id: String) {
        let current = language(forProvider: id)
        if current.lowercased().hasPrefix(base) { return }
        let bcp47 = base == "ar" ? "ar-SA" : "en-US"
        switch id {
        case "google": google.languageCode = bcp47
        case "google-gemini": gemini.language = base == "ar" ? "ar-EG" : "en-US"
        case "inworld": inworld.language = base
        case "elevenlabs": elevenLabs.language = base
        case "openai": openAI.language = base
        case "cohere": cohere.language = base
        case "openrouter": openRouter.language = base
        case "azure-openai": azureOpenAI.language = base
        case "azure-speech": azureSpeech.language = base == "ar" ? "ar-EG" : "en-US"
        case "local-whisper": localWhisper.language = base
        default: groq.language = base
        }
    }

    /// "ar" or "en" for the active provider; auto-detect counts as neither.
    var activeLanguageBase: String? {
        let lang = activeLanguage.lowercased()
        if lang.hasPrefix("ar") { return "ar" }
        if lang.hasPrefix("en") { return "en" }
        return nil
    }
}
