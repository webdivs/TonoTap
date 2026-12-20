import Foundation

enum GeminiMode: String, Codable, CaseIterable, Sendable {
    case smart
    case verbatim
}

/// The Live model is intentionally a microphone-only choice. Recorded files,
/// History re-transcription and A/B keep using the unary model, whose richer
/// output supports diarization and word timestamps.
enum GeminiMicrophoneModel: String, CaseIterable, Sendable {
    case live = "gemini-transcribe-live-1"
    case standard = "gemini-transcribe-1"
}

extension GeminiMicrophoneModel: Codable {
    /// Settings saved before Dec 2026 hold the 3.5 IDs (previous generation,
    /// same request shape). Decoding by string keeps an old or unknown value
    /// from failing the whole settings file.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if let model = GeminiMicrophoneModel(rawValue: raw) {
            self = model
        } else if raw == Self.legacyRecordedModelID {
            self = .standard
        } else {
            self = .live
            if raw != Self.legacyLiveModelID {
                _ = SettingsMigration.replaced("gemini.microphoneModel", from: raw, to: Self.live.rawValue)
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

extension GeminiMicrophoneModel {
    /// Model for recorded audio: files, History, A/B and the Live fallback.
    static let recordedModelID = GeminiMicrophoneModel.standard.rawValue
    /// Previous generation (Aug 2026). Still served by Google, so history
    /// attempts recorded with it can be replayed.
    static let legacyRecordedModelID = "gemini-3.5-transcribe"
    static let legacyLiveModelID = "gemini-3.5-transcribe-live"
    /// Models GeminiTranscriber accepts: current first, previous for replay.
    static let supportedRecordedModels = [recordedModelID, legacyRecordedModelID]

    /// Live has no recorded-audio path, so replaying a Live attempt (current
    /// or legacy) uses the current unary model.
    static func recordedModel(providerID: String, model: String) -> String {
        guard providerID == "google-gemini" else { return model }
        return model == live.rawValue || model == legacyLiveModelID ? recordedModelID : model
    }
}

struct GeminiProviderSettings: Codable, Sendable, Equatable {
    var microphoneModel: GeminiMicrophoneModel = .live
    var language: String = "en-US"
    var mode: GeminiMode = .smart
    var customVocabulary: [String] = []
    var enableDiarization: Bool = false
    var enableTimestamps: Bool = false

    init() {}

    init(language: String = "en-US", mode: GeminiMode = .smart, customVocabulary: [String] = [], enableDiarization: Bool = false, enableTimestamps: Bool = false) {
        self.language = language
        self.mode = mode
        self.customVocabulary = customVocabulary
        self.enableDiarization = enableDiarization
        self.enableTimestamps = enableTimestamps
    }

    private enum CodingKeys: String, CodingKey {
        case microphoneModel
        case language
        case mode
        case customVocabulary
        case enableDiarization
        case enableTimestamps
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        microphoneModel = try container.decodeIfPresent(GeminiMicrophoneModel.self, forKey: .microphoneModel) ?? .live
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "en-US"
        mode = try container.decodeIfPresent(GeminiMode.self, forKey: .mode) ?? .smart
        customVocabulary = try container.decodeIfPresent([String].self, forKey: .customVocabulary) ?? []
        enableDiarization = try container.decodeIfPresent(Bool.self, forKey: .enableDiarization) ?? false
        enableTimestamps = try container.decodeIfPresent(Bool.self, forKey: .enableTimestamps) ?? false
    }

    func validate() -> ValidationResult {
        if !GeminiLocaleCatalog.isSupported(language) {
            return .incompatible(reason: "Unsupported language '\(language)'. Choose Auto or a documented locale.")
        }
        if customVocabulary.count > 1000 {
            return .incompatible(reason: "Custom vocabulary supports up to 1000 terms; received \(customVocabulary.count).")
        }
        if mode == .smart && (enableDiarization || enableTimestamps) {
            return .incompatible(reason: "Smart mode is incompatible with diarization and word timestamps. Requires Verbatim: timestamps may reduce accuracy.")
        }
        return .ok
    }

    mutating func setMode(_ newMode: GeminiMode) {
        mode = newMode
        if newMode == .smart {
            enableDiarization = false
            enableTimestamps = false
        }
    }

    func toProviderOptions() -> [String: String] {
        var dict: [String: String] = [:]
        dict["language"] = language
        dict["mode"] = mode.rawValue
        if !customVocabulary.isEmpty {
            if let data = try? JSONEncoder().encode(customVocabulary), let str = String(data: data, encoding: .utf8) {
                dict["customVocabulary"] = str
            } else {
                dict["customVocabulary"] = customVocabulary.joined(separator: ",")
            }
        }
        dict["enableDiarization"] = enableDiarization ? "true" : "false"
        dict["enableTimestamps"] = enableTimestamps ? "true" : "false"
        return dict
    }

    static func fromProviderOptions(_ options: [String: String], fallback: GeminiProviderSettings = GeminiProviderSettings()) -> GeminiProviderSettings {
        var settings = fallback
        if let lang = options["language"] { settings.language = lang }
        if let modeStr = options["mode"], let m = GeminiMode(rawValue: modeStr) { settings.mode = m }
        if let vocabStr = options["customVocabulary"] {
            if let data = vocabStr.data(using: .utf8), let arr = try? JSONDecoder().decode([String].self, from: data) {
                settings.customVocabulary = arr
            } else if vocabStr.isEmpty {
                settings.customVocabulary = []
            } else {
                settings.customVocabulary = vocabStr.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            }
        }
        if let d = options["enableDiarization"] { settings.enableDiarization = d.lowercased() == "true" }
        if let t = options["enableTimestamps"] { settings.enableTimestamps = t.lowercased() == "true" }
        return settings
    }
}

enum GeminiLocaleCatalog {
    /// Stored selection for Arabic/English code-switching. Requests receive
    /// the individual BCP-47 codes rather than this comma-joined value.
    static let arabicEnglish = "ar-EG,en-US"
    static let documentedLocales: [String] = ["auto", "af-ZA", "am-ET", "ar-EG", "hy-AM", "as-IN", "az-AZ", "be-BY", "bn-BD", "bn-IN", "bs-BA", "bg-BG", "rup-BG", "my-MM", "yue-Hant-HK", "ca-ES", "ceb", "km-KH", "hr-HR", "cs-CZ", "da-DK", "nl-NL", "en-GB", "en-IN", "en-US", "et-EE", "fa-IR", "fil-PH", "fi-FI", "fr-FR", "gl-ES", "ka-GE", "de-DE", "el-GR", "gu-IN", "ha-NG", "he-IL", "hi-IN", "hu-HU", "is-IS", "id-ID", "it-IT", "ja-JP", "jv-ID", "kea-CV", "kn-IN", "kk-KZ", "ko-KR", "ky-KG", "lv-LV", "ln-CD", "lt-LT", "mk-MK", "ms-MY", "ml-IN", "mt-MT", "cmn-Hans-CN", "mr-IN", "mn-MN", "ne-NP", "nb-NO", "or-IN", "pl-PL", "pt-BR", "pt-PT", "pa-IN", "pa-Guru-IN", "ro-RO", "ru-RU", "sr-RS", "sd-Arab-IN", "sk-SK", "sl-SI", "es-419", "es-US", "sw-KE", "sv-SE", "tg-TJ", "te-IN", "th-TH", "tr-TR", "uk-UA", "uz-UZ", "vi-VN"]
    static var selectableLocales: [String] {
        ["auto", arabicEnglish] + documentedLocales.dropFirst()
    }

    static func isSupported(_ code: String) -> Bool {
        selectableLocales.contains(code)
    }

    static func languageCodes(for selection: String) -> [String] {
        let trimmed = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "auto" { return [] }
        if trimmed == arabicEnglish { return ["ar-EG", "en-US"] }
        return [trimmed]
    }

    static func displayName(for selection: String) -> String {
        selection == arabicEnglish
            ? L10n.t("Arabic + English (Egypt/US)", "العربية + الإنجليزية (مصر/أمريكا)")
            : selection
    }
}

extension GeminiProviderSettings {
    /// Splits the vocabulary field on commas and new lines, dropping blanks.
    static func parseVocabulary(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
