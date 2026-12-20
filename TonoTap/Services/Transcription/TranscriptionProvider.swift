import Foundation

struct VoiceProfile: Decodable, Sendable, Equatable {
    struct ClassLabel: Decodable, Sendable, Equatable, Identifiable {
        var id: String { "\(label)-\(confidence)" }
        let label: String
        let confidence: Double
    }

    let age: [ClassLabel]
    let accent: [ClassLabel]
    let emotion: [ClassLabel]
    let vocalStyle: [ClassLabel]
    let pitch: [ClassLabel]

    var isEmpty: Bool {
        age.isEmpty && accent.isEmpty && emotion.isEmpty && vocalStyle.isEmpty && pitch.isEmpty
    }

    private enum CodingKeys: String, CodingKey {
        case age
        case accent
        case emotion
        case vocalStyle
        case vocalStyleSnake = "vocal_style"
        case pitch
    }

    init(
        age: [ClassLabel] = [],
        accent: [ClassLabel] = [],
        emotion: [ClassLabel] = [],
        vocalStyle: [ClassLabel] = [],
        pitch: [ClassLabel] = []
    ) {
        self.age = age
        self.accent = accent
        self.emotion = emotion
        self.vocalStyle = vocalStyle
        self.pitch = pitch
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        age = try Self.decodeLabels(from: container, forKey: .age)
        accent = try Self.decodeLabels(from: container, forKey: .accent)
        emotion = try Self.decodeLabels(from: container, forKey: .emotion)
        let camelVocalStyle = try Self.decodeLabels(from: container, forKey: .vocalStyle)
        vocalStyle =
            camelVocalStyle.isEmpty
            ? try Self.decodeLabelsIfPresent(from: container, forKey: .vocalStyleSnake)
            : camelVocalStyle
        pitch = try Self.decodeLabels(from: container, forKey: .pitch)
    }

    private static func decodeLabels(
        from container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws -> [ClassLabel] {
        try decodeLabelsIfPresent(from: container, forKey: key)
    }

    private static func decodeLabelsIfPresent(
        from container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws -> [ClassLabel] {
        if let labels = try? container.decodeIfPresent([ClassLabel].self, forKey: key) {
            return labels
        }
        if let label = try? container.decodeIfPresent(ClassLabel.self, forKey: key) {
            return [label]
        }
        return []
    }
}

struct TranscriptionResult: Sendable {
    let text: String
    let language: String?
    let duration: TimeInterval?
    let provider: String
    let voiceProfile: VoiceProfile?
    /// Mean per-segment average log-probability reported by the model, when available.
    /// Closer to 0 is more confident; values below ~-0.7 indicate shaky transcription.
    let avgLogprob: Double?
    let wordTimestamps: [WordTimestamp]?
    /// Who said what, when the provider separated speakers (Gemini only).
    let speakerTurns: [SpeakerTurn]?

    init(
        text: String,
        language: String?,
        duration: TimeInterval?,
        provider: String,
        voiceProfile: VoiceProfile? = nil,
        avgLogprob: Double? = nil,
        wordTimestamps: [WordTimestamp]? = nil,
        speakerTurns: [SpeakerTurn]? = nil
    ) {
        self.speakerTurns = speakerTurns
        self.text = text
        self.language = language
        self.duration = duration
        self.provider = provider
        self.voiceProfile = voiceProfile
        self.avgLogprob = avgLogprob
        self.wordTimestamps = wordTimestamps
    }
}

enum TranscriptionError: LocalizedError, Sendable {
    case missingAPIKey
    case networkError(String)
    case invalidResponse(String)
    case serverError(statusCode: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            "API key is not configured. Please set it in Settings."
        case .networkError(let message):
            "Network error: \(message)"
        case .invalidResponse(let message):
            "Invalid response: \(message)"
        case .serverError(let code, let message):
            if code == 401 {
                "Invalid API key. Open Settings and enter a valid key for the active provider."
            } else if (400..<500).contains(code) {
                "API error (\(code)). Check your key in Settings."
            } else {
                "Server error (\(code)): \(message)"
            }
        }
    }
}

protocol TranscriptionProvider: Sendable {
    var providerID: String { get }
    var displayName: String { get }
    var requiresNetwork: Bool { get }
    var requiresAPIKey: Bool { get }
    var supportedLanguages: [String] { get }
    var availableModels: [String] { get }

    func transcribe(
        audioData: Data,
        model: String,
        language: String
    ) async throws -> TranscriptionResult
}
