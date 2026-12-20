import Foundation

/// Central registry of all transcription providers.
/// To add a new provider: append a new ProviderDescriptor to `all`, nothing else changes.
@MainActor
final class ProviderRegistry {
    static let shared = ProviderRegistry()

    /// All registered providers, in display order.
    let all: [ProviderDescriptor] = [
        ProviderDescriptor(
            id: "groq",
            displayName: "Groq Whisper",
            iconName: "bolt.fill",
            tagline: "Ultra-fast inference · Free tier available",
            keychainAccount: "api_key",
            availableModels: ["whisper-large-v3", "whisper-large-v3-turbo"],
            defaultModel: "whisper-large-v3",
            defaultLanguage: "en",
            capabilities: ProviderCapabilities(
                maxDurationSeconds: nil,
                requiresNetwork: true,
                supportedLanguages: ["ar", "en", "es", "fr", "de", "it", "ja", "ko", "pt", "ru", "zh"],
                availableModels: ["whisper-large-v3", "whisper-large-v3-turbo"],
                providerOptions: [],
                supportsTimestamps: false,
                supportsDiarization: false,
                supportsSubtitleExport: false
            )
        ) { apiKey, _, _, _ in
            GroqTranscriber(apiKey: apiKey)
        },

        ProviderDescriptor(
            id: "elevenlabs",
            displayName: "ElevenLabs Scribe",
            iconName: "waveform.circle.fill",
            tagline: "Benchmark leader on Arabic · Egyptian dialect support",
            keychainAccount: "elevenlabs_api_key",
            availableModels: ElevenLabsTranscriber.models,
            defaultModel: ElevenLabsTranscriber.defaultModel,
            defaultLanguage: "en",
            capabilities: ProviderCapabilities(
                maxDurationSeconds: nil,
                requiresNetwork: true,
                supportedLanguages: ["auto", "ar", "en", "fr", "de", "es", "it", "tr"],
                availableModels: ElevenLabsTranscriber.models,
                providerOptions: [],
                supportsTimestamps: false,
                supportsDiarization: false,
                supportsSubtitleExport: false
            )
        ) { apiKey, _, _, _ in
            ElevenLabsTranscriber(apiKey: apiKey)
        },

        ProviderDescriptor(
            id: "openai",
            displayName: "OpenAI",
            iconName: "sparkles",
            tagline: "GPT Transcribe · prompt-aware · 99+ languages",
            keychainAccount: "openai_api_key",
            availableModels: OpenAITranscriber.models,
            defaultModel: OpenAITranscriber.defaultModel,
            defaultLanguage: "en",
            capabilities: ProviderCapabilities(
                maxDurationSeconds: nil,
                requiresNetwork: true,
                supportedLanguages: ["ar", "en", "es", "fr", "de", "it", "ja", "ko", "pt", "ru", "zh"],
                availableModels: OpenAITranscriber.models,
                providerOptions: [],
                supportsTimestamps: false,
                supportsDiarization: false,
                supportsSubtitleExport: false
            )
        ) { apiKey, _, _, _ in
            OpenAITranscriber(apiKey: apiKey)
        },

        ProviderDescriptor(
            id: "cohere",
            displayName: "Cohere Transcribe",
            iconName: "character.bubble.fill",
            tagline: "Transcribe 2 · Arabic dialects · English support",
            keychainAccount: "cohere_api_key",
            availableModels: CohereTranscriber.models,
            defaultModel: CohereTranscriber.defaultModel,
            defaultLanguage: "en",
            capabilities: ProviderCapabilities(
                maxDurationSeconds: nil,
                requiresNetwork: true,
                supportedLanguages: ["ar", "en"],
                availableModels: CohereTranscriber.models,
                providerOptions: [],
                supportsTimestamps: false,
                supportsDiarization: false,
                supportsSubtitleExport: false
            )
        ) { apiKey, _, _, _ in
            CohereTranscriber(apiKey: apiKey)
        },

        ProviderDescriptor(
            id: "openrouter",
            displayName: "OpenRouter",
            iconName: "arrow.triangle.branch",
            tagline: "One key, 23 models · Voxtral, MAI, Grok, AssemblyAI",
            keychainAccount: "openrouter_api_key",
            availableModels: OpenRouterTranscriber.models,
            defaultModel: OpenRouterTranscriber.defaultModel,
            defaultLanguage: "en",
            capabilities: ProviderCapabilities(
                maxDurationSeconds: nil,
                requiresNetwork: true,
                supportedLanguages: OpenRouterTranscriber.languages,
                availableModels: OpenRouterTranscriber.models,
                providerOptions: [],
                supportsTimestamps: false,
                supportsDiarization: false,
                supportsSubtitleExport: false
            )
        ) { apiKey, _, _, _ in
            OpenRouterTranscriber(apiKey: apiKey)
        },

        ProviderDescriptor(
            id: "azure-openai",
            displayName: "Azure OpenAI",
            iconName: "cloud.fill",
            tagline: "GPT Transcribe on your Azure resource · Azure credit",
            keychainAccount: "azure_openai_api_key",
            availableModels: AzureOpenAITranscriber.models,
            defaultModel: AzureOpenAITranscriber.defaultModel,
            defaultLanguage: "en",
            capabilities: ProviderCapabilities(
                maxDurationSeconds: nil,
                requiresNetwork: true,
                supportedLanguages: AzureOpenAITranscriber.languages,
                availableModels: AzureOpenAITranscriber.models,
                providerOptions: [],
                supportsTimestamps: false,
                supportsDiarization: false,
                supportsSubtitleExport: false
            )
        ) { apiKey, _, _, options in
            AzureOpenAITranscriber(apiKey: apiKey, endpoint: options["endpoint"] ?? "")
        },

        ProviderDescriptor(
            id: "azure-speech",
            displayName: "Azure Speech",
            iconName: "waveform.and.mic",
            tagline: "MAI-Transcribe 2 and Azure STT · Arabic dialects · Azure credit",
            keychainAccount: "azure_speech_api_key",
            availableModels: AzureSpeechTranscriber.models,
            defaultModel: AzureSpeechTranscriber.defaultModel,
            defaultLanguage: "en-US",
            capabilities: ProviderCapabilities(
                maxDurationSeconds: nil,
                requiresNetwork: true,
                supportedLanguages: AzureSpeechTranscriber.languages,
                availableModels: AzureSpeechTranscriber.models,
                providerOptions: [],
                supportsTimestamps: false,
                supportsDiarization: false,
                supportsSubtitleExport: false
            )
        ) { apiKey, _, _, options in
            AzureSpeechTranscriber(apiKey: apiKey, endpoint: options["endpoint"] ?? "")
        },

        ProviderDescriptor(
            id: "google",
            displayName: "Google Speech",
            iconName: "globe",
            tagline: "Broad language support · Dialect-aware",
            keychainAccount: "google_api_key",
            availableModels: ["latest_long", "latest_short", "command_and_search"],
            defaultModel: "latest_long",
            defaultLanguage: "en-US",
            capabilities: ProviderCapabilities(
                maxDurationSeconds: GoogleSpeechTranscriber.maxDurationSeconds,
                requiresNetwork: true,
                supportedLanguages: ["ar-SA", "ar-EG", "ar-AE", "ar-KW", "ar-JO", "ar-IQ", "ar-MA", "ar-DZ", "en-US", "en-GB", "fr-FR", "de-DE", "es-ES", "it-IT", "ja-JP", "ko-KR", "pt-BR", "ru-RU", "zh-CN"],
                availableModels: ["latest_long", "latest_short", "command_and_search"],
                providerOptions: [],
                supportsTimestamps: false,
                supportsDiarization: false,
                supportsSubtitleExport: false
            )
        ) { apiKey, _, _, _ in
            GoogleSpeechTranscriber(apiKey: apiKey)
        },

        ProviderDescriptor(
            id: "inworld",
            displayName: "Inworld STT",
            iconName: "waveform.badge.magnifyingglass",
            tagline: "Fast cloud STT · Auto language · Voice Profile",
            keychainAccount: "inworld_api_key",
            availableModels: ["inworld/inworld-stt-1"],
            defaultModel: "inworld/inworld-stt-1",
            defaultLanguage: "en",
            capabilities: ProviderCapabilities(
                maxDurationSeconds: nil,
                requiresNetwork: true,
                supportedLanguages: ["auto", "ar", "en"],
                availableModels: ["inworld/inworld-stt-1"],
                providerOptions: [],
                supportsTimestamps: false,
                supportsDiarization: false,
                supportsSubtitleExport: false
            )
        ) { apiKey, _, _, _ in
            InworldSTTTranscriber(apiKey: apiKey)
        },

        ProviderDescriptor(
            id: "local-whisper",
            displayName: "Local Whisper",
            iconName: "desktopcomputer",
            tagline: "On-device · No internet required · Apple Silicon optimized",
            keychainAccount: "",
            availableModels: WhisperModelManager.availableModels.map(\.id),
            defaultModel: "large-v3-v20240930",
            defaultLanguage: "en",
            capabilities: ProviderCapabilities(
                maxDurationSeconds: nil,
                requiresNetwork: false,
                supportedLanguages: ["ar", "en", "es", "fr", "de", "it", "ja", "ko", "pt", "ru", "zh", "nl", "pl", "sv", "tr", "uk", "hi", "id", "th", "vi", "he", "fa"],
                availableModels: WhisperModelManager.availableModels.map(\.id),
                providerOptions: [],
                supportsTimestamps: false,
                supportsDiarization: false,
                supportsSubtitleExport: false
            )
        ) { _, modelPath, _, _ in
            WhisperKitTranscriber(modelPath: modelPath)
        },

        ProviderDescriptor(
            id: "google-gemini",
            displayName: "Google Gemini Transcribe",
            iconName: "sparkles.rectangle.stack",
            tagline: "Gemini Transcribe 1 · Vocabulary & diarization",
            keychainAccount: "gemini_api_key",
            availableModels: [GeminiMicrophoneModel.recordedModelID],
            defaultModel: GeminiMicrophoneModel.recordedModelID,
            defaultLanguage: "en-US",
            capabilities: ProviderCapabilities(
                maxDurationSeconds: nil,
                requiresNetwork: true,
                supportedLanguages: GeminiLocaleCatalog.selectableLocales,
                availableModels: [GeminiMicrophoneModel.recordedModelID],
                providerOptions: ["language", "mode", "customVocabulary", "enableDiarization", "enableTimestamps"],
                supportsTimestamps: true,
                supportsDiarization: true,
                supportsSubtitleExport: true
            )
        ) { apiKey, _, _, options in
            let merged = GeminiProviderSettings.fromProviderOptions(options, fallback: GeminiProviderSettings())
            return GeminiTranscriber(apiKey: apiKey, settings: merged)
        },
    ]

    /// Returns the descriptor matching the given ID, or the first provider as fallback.
    func descriptor(for id: String) -> ProviderDescriptor {
        all.first { $0.id == id } ?? all[0]
    }

    /// Builds a TranscriptionProvider for the given descriptor.
    /// Returns nil if:
    /// - Cloud provider: no API key stored in Keychain
    /// - Local provider: no model downloaded on disk
    func makeTranscriber(for descriptor: ProviderDescriptor, settings: AppSettings, jobOptions: [String: String] = [:]) -> (any TranscriptionProvider)? {
        if descriptor.id == "local-whisper" {
            let modelID = settings.localWhisper.selectedModelID
            guard let path = WhisperModelManager.downloadedModelPath(for: modelID) else { return nil }
            return descriptor.makeTranscriber("", path, "", [:])
        }

        guard let key = KeychainService.getAPIKey(for: descriptor.keychainAccount),
            !key.isEmpty
        else { return nil }
        if descriptor.id == "elevenlabs" {
            return ElevenLabsTranscriber(
                apiKey: key,
                keyterms: settings.elevenLabs.keyterms,
                removeFillers: settings.elevenLabs.removeFillers)
        }
        if descriptor.id == "inworld" {
            return InworldSTTTranscriber(
                apiKey: key,
                enableVoiceProfile: settings.inworld.enableVoiceProfile,
                voiceProfileTopN: settings.inworld.voiceProfileTopN,
                voiceProfileThreshold: settings.inworld.voiceProfileThreshold
            )
        }
        if descriptor.id == "google-gemini" {
            let merged = GeminiProviderSettings.fromProviderOptions(jobOptions, fallback: settings.gemini)
            return GeminiTranscriber(apiKey: key, settings: merged)
        }
        return descriptor.makeTranscriber(key, "", "", settings.connectionOptions(forProvider: descriptor.id))
    }
}
