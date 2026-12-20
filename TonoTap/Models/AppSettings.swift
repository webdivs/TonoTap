import Foundation
import os.log

// MARK: - Supporting enums

enum OverlayPosition: String, Codable, CaseIterable, Sendable {
    case bottom = "bottom"
    case top = "top"
}

enum AfterTranscriptionAction: String, Codable, CaseIterable, Sendable {
    case pasteViaCmdV = "paste_via_cmd_v"
    case copyToClipboard = "copy_to_clipboard"
}

/// Logs when a saved model ID is replaced on load (retired model or a value
/// the app no longer offers), so a silent default never hides a user's choice.
enum SettingsMigration {
    private static let logger = Logger(subsystem: "com.webdivs.TonoTap", category: "SettingsMigration")

    static func replaced(_ field: String, from old: String, to new: String) -> String {
        logger.notice("Settings: \(field, privacy: .public) '\(old, privacy: .public)' is no longer offered; using '\(new, privacy: .public)'.")
        return new
    }
}

// MARK: - Per-provider settings

struct GroqProviderSettings: Codable, Sendable {
    var model: String = "whisper-large-v3"
    var language: String = "en"
    var initialPrompt: String = ""

    init() {}

    private enum CodingKeys: String, CodingKey {
        case model
        case language
        case initialPrompt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        model = try container.decodeIfPresent(String.self, forKey: .model) ?? "whisper-large-v3"
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "en"
        initialPrompt = try container.decodeIfPresent(String.self, forKey: .initialPrompt) ?? ""
    }
}

struct GoogleProviderSettings: Codable, Sendable {
    var languageCode: String = "en-US"
    var model: String = "latest_long"

    init() {}

    private enum CodingKeys: String, CodingKey {
        case languageCode
        case model
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        languageCode = try container.decodeIfPresent(String.self, forKey: .languageCode) ?? "en-US"
        model = try container.decodeIfPresent(String.self, forKey: .model) ?? "latest_long"
    }
}

struct InworldProviderSettings: Codable, Sendable {
    var model: String = "inworld/inworld-stt-1"
    /// "auto" omits the language field so Inworld can auto-detect.
    var language: String = "en"
    var enableVoiceProfile: Bool = false
    var voiceProfileTopN: Int = 3
    var voiceProfileThreshold: Double = 0.5

    init() {}

    private enum CodingKeys: String, CodingKey {
        case model
        case language
        case enableVoiceProfile
        case voiceProfileTopN
        case voiceProfileThreshold
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        model = try container.decodeIfPresent(String.self, forKey: .model) ?? "inworld/inworld-stt-1"
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "en"
        enableVoiceProfile = try container.decodeIfPresent(Bool.self, forKey: .enableVoiceProfile) ?? false
        voiceProfileTopN = try container.decodeIfPresent(Int.self, forKey: .voiceProfileTopN) ?? 3
        voiceProfileThreshold = try container.decodeIfPresent(Double.self, forKey: .voiceProfileThreshold) ?? 0.5
    }
}

struct ElevenLabsProviderSettings: Codable, Sendable {
    var model: String = ElevenLabsTranscriber.defaultModel
    /// "auto" omits language_code so Scribe auto-detects (good for mixed Arabic/English).
    var language: String = "en"
    /// Names and technical terms Scribe should spell exactly (`keyterms`, +$0.05/hour per ElevenLabs pricing, Dec 2026).
    var keyterms: [String] = []
    /// Sends `no_verbatim`: drops fillers and false starts (scribe_v2 only).
    var removeFillers: Bool = false

    init() {}

    private enum CodingKeys: String, CodingKey {
        case model
        case language
        case keyterms
        case removeFillers = "remove_fillers"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let saved = try container.decodeIfPresent(String.self, forKey: .model) ?? ElevenLabsTranscriber.defaultModel
        // scribe_v1 is deprecated by ElevenLabs; move saved choices to the default.
        model = saved == "scribe_v1" ? ElevenLabsTranscriber.defaultModel : saved
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "en"
        keyterms = try container.decodeIfPresent([String].self, forKey: .keyterms) ?? []
        removeFillers = try container.decodeIfPresent(Bool.self, forKey: .removeFillers) ?? false
    }
}

struct OpenAIProviderSettings: Codable, Sendable {
    var model: String = OpenAITranscriber.defaultModel
    var language: String = "en"
    var initialPrompt: String = ""

    init() {}

    private enum CodingKeys: String, CodingKey {
        case model
        case language
        case initialPrompt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        model = try container.decodeIfPresent(String.self, forKey: .model) ?? OpenAITranscriber.defaultModel
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "en"
        initialPrompt = try container.decodeIfPresent(String.self, forKey: .initialPrompt) ?? ""
    }
}

struct OpenRouterProviderSettings: Codable, Sendable {
    var model: String = OpenRouterTranscriber.defaultModel
    var language: String = "en"

    init() {}

    private enum CodingKeys: String, CodingKey {
        case model
        case language
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let saved = try container.decodeIfPresent(String.self, forKey: .model) ?? OpenRouterTranscriber.defaultModel
        // OpenRouter removed Grok STT 1.0 (Nov 2026); 2.0 is its successor.
        // MAI-Transcribe 1.5 expires on OpenRouter on 2026-12-22; 2.5 succeeds it.
        switch saved {
        case "x-ai/grok-stt-1.0": model = "x-ai/grok-stt-2.0"
        case "microsoft/mai-transcribe-1.5":
            model = SettingsMigration.replaced("openrouter.model", from: saved, to: "microsoft/mai-transcribe-2.5")
        default: model = saved
        }
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "en"
    }
}

/// Azure resources the user owns: endpoint + model (deployment) + language.
struct AzureProviderSettings: Codable, Sendable {
    var endpoint: String = ""
    var model: String
    var language: String

    init(model: String, language: String) {
        self.model = model
        self.language = language
    }

    private enum CodingKeys: String, CodingKey {
        case endpoint
        case model
        case language
    }

    static let openAIDefault = AzureProviderSettings(model: AzureOpenAITranscriber.defaultModel, language: "en")
    static let speechDefault = AzureProviderSettings(model: AzureSpeechTranscriber.defaultModel, language: "en-US")

    /// Decodes with the given defaults so a partial JSON block never fails.
    static func decode(
        from container: KeyedDecodingContainer<AppSettings.CodingKeys>,
        key: AppSettings.CodingKeys, defaults: AzureProviderSettings
    ) throws -> AzureProviderSettings {
        guard container.contains(key) else { return defaults }
        let nested = try container.nestedContainer(keyedBy: CodingKeys.self, forKey: key)
        var settings = defaults
        settings.endpoint = try nested.decodeIfPresent(String.self, forKey: .endpoint) ?? ""
        settings.model = try nested.decodeIfPresent(String.self, forKey: .model) ?? defaults.model
        settings.language = try nested.decodeIfPresent(String.self, forKey: .language) ?? defaults.language
        return settings
    }
}

struct CohereProviderSettings: Codable, Sendable {
    var model: String = CohereTranscriber.defaultModel
    var language: String = "en"

    init() {}

    private enum CodingKeys: String, CodingKey {
        case model
        case language
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let saved = try container.decodeIfPresent(String.self, forKey: .model) ?? CohereTranscriber.defaultModel
        model =
            CohereTranscriber.models.contains(saved)
            ? saved : SettingsMigration.replaced("cohere.model", from: saved, to: CohereTranscriber.defaultModel)
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "en"
    }
}

struct LocalWhisperSettings: Codable, Sendable {
    var selectedModelID: String = "large-v3-v20240930"
    var language: String = "en"
    var initialPrompt: String = ""

    init() {}

    private enum CodingKeys: String, CodingKey {
        case selectedModelID
        case language
        case initialPrompt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        selectedModelID = try container.decodeIfPresent(String.self, forKey: .selectedModelID) ?? "large-v3-v20240930"
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "en"
        initialPrompt = try container.decodeIfPresent(String.self, forKey: .initialPrompt) ?? ""
    }
}

enum AudioRetention: String, Codable, CaseIterable, Sendable {
    case oneDay
    case sevenDays
    case thirtyDays
    case forever

    var displayName: String {
        switch self {
        case .oneDay: return L10n.t("1 day", "يوم واحد")
        case .sevenDays: return L10n.t("7 days", "7 أيام")
        case .thirtyDays: return L10n.t("30 days", "30 يومًا")
        case .forever: return L10n.t("Forever", "للأبد")
        }
    }
}

enum StorageLimit: String, Codable, CaseIterable, Sendable {
    case mb500
    case gb1
    case gb2
    case gb5
    case unlimited

    var displayName: String {
        switch self {
        case .mb500: return L10n.t("500 MB", "500 ميغابايت")
        case .gb1: return L10n.t("1 GB", "1 غيغابايت")
        case .gb2: return L10n.t("2 GB", "2 غيغابايت")
        case .gb5: return L10n.t("5 GB", "5 غيغابايت")
        case .unlimited: return L10n.t("Unlimited", "غير محدود")
        }
    }
}

// MARK: - AppSettings

struct AppSettings: Codable, Sendable {
    private static let logger = Logger(subsystem: "com.webdivs.TonoTap", category: "AppSettings")

    // Provider
    var activeProviderID: String = "groq"
    var groq: GroqProviderSettings = GroqProviderSettings()
    var google: GoogleProviderSettings = GoogleProviderSettings()
    var inworld: InworldProviderSettings = InworldProviderSettings()
    var elevenLabs: ElevenLabsProviderSettings = ElevenLabsProviderSettings()
    var openAI: OpenAIProviderSettings = OpenAIProviderSettings()
    var cohere: CohereProviderSettings = CohereProviderSettings()
    var openRouter: OpenRouterProviderSettings = OpenRouterProviderSettings()
    var azureOpenAI: AzureProviderSettings = .openAIDefault
    var azureSpeech: AzureProviderSettings = .speechDefault
    var localWhisper: LocalWhisperSettings = LocalWhisperSettings()
    var gemini: GeminiProviderSettings = GeminiProviderSettings()

    // Hotkey
    var hotkey: String = "Ctrl+Cmd+G"
    var hotkeyMode: HotkeyMode = .toggle
    /// Optional second hotkey that dictates with a language override (e.g. English)
    /// without changing the saved provider language. Empty = disabled.
    var secondaryHotkey: String = ""
    var secondaryHotkeyLanguage: String = "en"

    // Output processing
    var replacementRules: [ReplacementRule] = []
    var postProcessing: PostProcessingSettings = PostProcessingSettings()

    // A/B comparison
    var abCompareEnabled: Bool = false
    var abSecondProviderID: String = "groq"
    /// Times each provider's transcript was picked in the A/B chooser.
    var abWins: [String: Int] = [:]

    // UI
    var showRecordingOverlay: Bool = true
    var overlayPosition: OverlayPosition = .bottom
    /// Interface language: "en" or "ar". Independent of the dictation language.
    var uiLanguage: String = "en"

    // Behaviour
    var afterTranscription: AfterTranscriptionAction = .pasteViaCmdV
    var silenceTimeoutSeconds: Double = 0
    var launchAtLogin: Bool = false
    var playSoundFeedback: Bool = true
    var muteAudioWhileRecording: Bool = false
    /// Recording input device by CoreAudio UID; empty = System Default (follows
    /// the Mac's Sound settings). The name is kept to show a disconnected device.
    var inputDeviceUID: String = ""
    var inputDeviceName: String = ""
    var audioRetention: AudioRetention = .sevenDays
    var storageLimit: StorageLimit = .gb2
    var autoRetryEnabled: Bool = false

    static let `default` = AppSettings()

    init() {}

    enum CodingKeys: String, CodingKey {
        case activeProviderID = "active_provider_id"
        case groq
        case google
        case inworld
        case elevenLabs = "elevenlabs"
        case openAI = "openai"
        case cohere
        case openRouter = "openrouter"
        case azureOpenAI = "azure_openai"
        case azureSpeech = "azure_speech"
        case localWhisper = "local_whisper"
        case gemini
        case hotkey
        case hotkeyMode = "hotkey_mode"
        case secondaryHotkey = "secondary_hotkey"
        case secondaryHotkeyLanguage = "secondary_hotkey_language"
        case replacementRules = "replacement_rules"
        case postProcessing = "post_processing"
        case abCompareEnabled = "ab_compare_enabled"
        case abSecondProviderID = "ab_second_provider_id"
        case abWins = "ab_wins"
        case showRecordingOverlay = "show_recording_overlay"
        case overlayPosition = "overlay_position"
        case uiLanguage = "ui_language"
        case afterTranscription = "after_transcription"
        case silenceTimeoutSeconds = "silence_timeout_seconds"
        case launchAtLogin = "launch_at_login"
        case playSoundFeedback = "play_sound_feedback"
        case muteAudioWhileRecording = "mute_audio_while_recording"
        case inputDeviceUID = "input_device_uid"
        case inputDeviceName = "input_device_name"
        case audioRetention = "audio_retention"
        case storageLimit = "storage_limit"
        case autoRetryEnabled = "auto_retry_enabled"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        activeProviderID = try container.decodeIfPresent(String.self, forKey: .activeProviderID) ?? "groq"
        groq = try container.decodeIfPresent(GroqProviderSettings.self, forKey: .groq) ?? GroqProviderSettings()
        google = try container.decodeIfPresent(GoogleProviderSettings.self, forKey: .google) ?? GoogleProviderSettings()
        inworld = try container.decodeIfPresent(InworldProviderSettings.self, forKey: .inworld) ?? InworldProviderSettings()
        elevenLabs = try container.decodeIfPresent(ElevenLabsProviderSettings.self, forKey: .elevenLabs) ?? ElevenLabsProviderSettings()
        openAI = try container.decodeIfPresent(OpenAIProviderSettings.self, forKey: .openAI) ?? OpenAIProviderSettings()
        cohere = try container.decodeIfPresent(CohereProviderSettings.self, forKey: .cohere) ?? CohereProviderSettings()
        openRouter = try container.decodeIfPresent(OpenRouterProviderSettings.self, forKey: .openRouter) ?? OpenRouterProviderSettings()
        azureOpenAI = try AzureProviderSettings.decode(from: container, key: .azureOpenAI, defaults: .openAIDefault)
        azureSpeech = try AzureProviderSettings.decode(from: container, key: .azureSpeech, defaults: .speechDefault)
        // MAI-Transcribe-1.5 left Microsoft's model list (Dec 2026).
        if !AzureSpeechTranscriber.models.contains(azureSpeech.model) {
            azureSpeech.model = SettingsMigration.replaced(
                "azure_speech.model", from: azureSpeech.model,
                to: AzureSpeechTranscriber.defaultModel)
        }
        localWhisper = try container.decodeIfPresent(LocalWhisperSettings.self, forKey: .localWhisper) ?? LocalWhisperSettings()
        gemini = try container.decodeIfPresent(GeminiProviderSettings.self, forKey: .gemini) ?? GeminiProviderSettings()
        hotkey = try container.decodeIfPresent(String.self, forKey: .hotkey) ?? "Ctrl+Cmd+G"
        hotkeyMode = try container.decodeIfPresent(HotkeyMode.self, forKey: .hotkeyMode) ?? .toggle
        secondaryHotkey = try container.decodeIfPresent(String.self, forKey: .secondaryHotkey) ?? ""
        secondaryHotkeyLanguage = try container.decodeIfPresent(String.self, forKey: .secondaryHotkeyLanguage) ?? "en"
        replacementRules = try container.decodeIfPresent([ReplacementRule].self, forKey: .replacementRules) ?? []
        postProcessing = try container.decodeIfPresent(PostProcessingSettings.self, forKey: .postProcessing) ?? PostProcessingSettings()
        abCompareEnabled = try container.decodeIfPresent(Bool.self, forKey: .abCompareEnabled) ?? false
        abSecondProviderID = try container.decodeIfPresent(String.self, forKey: .abSecondProviderID) ?? "groq"
        abWins = try container.decodeIfPresent([String: Int].self, forKey: .abWins) ?? [:]
        showRecordingOverlay = try container.decodeIfPresent(Bool.self, forKey: .showRecordingOverlay) ?? true
        overlayPosition = try container.decodeIfPresent(OverlayPosition.self, forKey: .overlayPosition) ?? .bottom
        uiLanguage = try container.decodeIfPresent(String.self, forKey: .uiLanguage) ?? "en"
        afterTranscription = try container.decodeIfPresent(AfterTranscriptionAction.self, forKey: .afterTranscription) ?? .pasteViaCmdV
        silenceTimeoutSeconds = try container.decodeIfPresent(Double.self, forKey: .silenceTimeoutSeconds) ?? 0
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        playSoundFeedback = try container.decodeIfPresent(Bool.self, forKey: .playSoundFeedback) ?? true
        muteAudioWhileRecording = try container.decodeIfPresent(Bool.self, forKey: .muteAudioWhileRecording) ?? false
        inputDeviceUID = try container.decodeIfPresent(String.self, forKey: .inputDeviceUID) ?? ""
        inputDeviceName = try container.decodeIfPresent(String.self, forKey: .inputDeviceName) ?? ""
        audioRetention = try container.decodeIfPresent(AudioRetention.self, forKey: .audioRetention) ?? .sevenDays
        storageLimit = try container.decodeIfPresent(StorageLimit.self, forKey: .storageLimit) ?? .gb2
        autoRetryEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoRetryEnabled) ?? false
    }

    // MARK: - Computed helpers

    /// The active microphone can use Gemini Live, while all durable/replayable
    /// flows intentionally retain the unary model returned by `model(forProvider:)`.
    var activeModel: String {
        activeProviderID == "google-gemini"
            ? gemini.microphoneModel.rawValue
            : model(forProvider: activeProviderID)
    }

    var activeLanguage: String { language(forProvider: activeProviderID) }

    /// Configured model for any provider: needed because the A/B secondary
    /// provider must transcribe with ITS OWN model, not the active provider's.
    func model(forProvider id: String) -> String {
        switch id {
        case "google": return google.model
        case "google-gemini": return GeminiMicrophoneModel.recordedModelID
        case "inworld": return inworld.model
        case "elevenlabs": return elevenLabs.model
        case "openai": return openAI.model
        case "cohere": return cohere.model
        case "openrouter": return openRouter.model
        case "azure-openai": return azureOpenAI.model
        case "azure-speech": return azureSpeech.model
        case "local-whisper": return localWhisper.selectedModelID
        default: return groq.model
        }
    }

    /// Configured language for any provider, in that provider's expected format
    /// (Google uses BCP-47 like "ar-SA", the rest use short codes / "auto").
    func language(forProvider id: String) -> String {
        switch id {
        case "google": return google.languageCode
        case "google-gemini": return gemini.language
        case "inworld": return inworld.language
        case "elevenlabs": return elevenLabs.language
        case "openai": return openAI.language
        case "cohere": return cohere.language
        case "openrouter": return openRouter.language
        case "azure-openai": return azureOpenAI.language
        case "azure-speech": return azureSpeech.language
        case "local-whisper": return localWhisper.language
        default: return groq.language
        }
    }

    /// Per-provider connection details the descriptor factory needs besides
    /// the key (Azure endpoints). Empty for providers with fixed endpoints.
    func connectionOptions(forProvider id: String) -> [String: String] {
        switch id {
        case "azure-openai": return ["endpoint": azureOpenAI.endpoint]
        case "azure-speech": return ["endpoint": azureSpeech.endpoint]
        default: return [:]
        }
    }

    var activeLanguageDisplay: String {
        Self.languageDisplay(activeLanguage)
    }

    /// Short badge for any language code ("ar-SA" → "AR", "fr" → "FR",
    /// "auto" → "AUTO"). An empty code shows as "AUTO": no language is sent.
    static func languageDisplay(_ lang: String) -> String {
        let primary =
            lang.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == "," }).first.map(String.init) ?? ""
        if primary.isEmpty || primary.lowercased() == "auto" { return "AUTO" }
        return String(primary.prefix(3)).uppercased()
    }

    /// True when a dictation result goes through the text step: an enabled
    /// replacement rule, the LLM pass, or both.
    var hasTextProcessing: Bool {
        postProcessing.mode != .off || replacementRules.contains { $0.isEnabled && !$0.from.isEmpty }
    }

    var activeInitialPrompt: String {
        switch activeProviderID {
        case "local-whisper": return localWhisper.initialPrompt
        case "openai": return openAI.initialPrompt
        default: return groq.initialPrompt
        }
    }

    /// Built-in Arabic priming prompt. Whisper uses the prompt to steer spelling
    /// and style, and it must be written in the same language as the audio. This
    /// sample of correctly-punctuated Modern Standard Arabic nudges the model
    /// toward proper Arabic orthography and punctuation when the user hasn't set
    /// a custom prompt of their own.
    static let defaultArabicPrompt =
        "النص التالي مكتوب باللغة العربية الفصحى، مع علامات الترقيم الصحيحة: الفاصلة، والنقطة، وعلامة الاستفهام؟ وعلامة التعجب!"

    /// Resolves the prompt to send to a Whisper-style provider:
    /// the user's custom prompt if set, otherwise a sensible Arabic default when
    /// the audio language is Arabic. Returns "" for non-Arabic with no custom prompt
    /// so we never bias a non-Arabic transcription with Arabic context.
    func effectivePrompt(userPrompt: String, language: String) -> String {
        let trimmed = userPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return language.lowercased().hasPrefix("ar") ? Self.defaultArabicPrompt : ""
    }

    var activeTranscriberCacheKey: String {
        // Gemini's microphone model (recorded or Live) belongs to the active
        // provider only: the A/B second provider always uses the recorded one.
        activeProviderID == "google-gemini"
            ? "\(transcriberCacheKey(forProvider: activeProviderID)):\(activeModel)"
            : transcriberCacheKey(forProvider: activeProviderID)
    }

    /// Everything a provider's transcriber is built from (model, endpoint,
    /// provider options). A transcriber is rebuilt when this changes.
    func transcriberCacheKey(forProvider id: String) -> String {
        switch id {
        case "elevenlabs":
            return [
                id,
                elevenLabs.model,
                String(elevenLabs.removeFillers),
                elevenLabs.keyterms.joined(separator: ","),
            ].joined(separator: ":")
        case "azure-openai", "azure-speech":
            let azure = id == "azure-openai" ? azureOpenAI : azureSpeech
            return [id, azure.endpoint, azure.model].joined(separator: ":")
        case "inworld":
            return [
                id,
                inworld.model,
                inworld.language,
                String(inworld.enableVoiceProfile),
                String(inworld.voiceProfileTopN),
                String(format: "%.2f", inworld.voiceProfileThreshold),
            ].joined(separator: ":")
        case "google-gemini":
            // Language, mode, vocabulary, diarization, timestamps: a Gemini
            // transcriber is built with all of them.
            let options = gemini.toProviderOptions().sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            return [id, model(forProvider: id), options].joined(separator: ":")
        default:
            return "\(id):\(model(forProvider: id))"
        }
    }

    func audioExpirationDate(from createdAt: Date) -> Date? {
        switch audioRetention {
        case .oneDay: return createdAt.addingTimeInterval(86400)
        case .sevenDays: return createdAt.addingTimeInterval(7 * 86400)
        case .thirtyDays: return createdAt.addingTimeInterval(30 * 86400)
        case .forever: return nil
        }
    }

    func storageLimitBytes() -> Int? {
        switch storageLimit {
        case .mb500: return 500 * 1024 * 1024
        case .gb1: return 1 * 1024 * 1024 * 1024
        case .gb2: return 2 * 1024 * 1024 * 1024
        case .gb5: return 5 * 1024 * 1024 * 1024
        case .unlimited: return nil
        }
    }

    // MARK: - Persistence

    private static var configDirectory: URL { AppPaths.supportDirectory }

    private static var configFile: URL {
        configDirectory.appendingPathComponent("settings.json")
    }

    static func load() -> AppSettings {
        #if DEBUG
            if let path = DebugFlags.settingsPath,
                let data = FileManager.default.contents(atPath: path),
                let settings = try? JSONDecoder().decode(AppSettings.self, from: data)
            {
                return settings
            }
        #endif
        let fileURL = configFile
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .default
        }
        do {
            let data = try Data(contentsOf: fileURL)
            return (try? JSONDecoder().decode(AppSettings.self, from: data)) ?? .default
        } catch {
            logger.warning("Failed to load settings, using defaults: \(error.localizedDescription)")
            return .default
        }
    }

    func save() throws {
        let dir = Self.configDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try data.write(to: Self.configFile, options: .atomic)
    }
}
