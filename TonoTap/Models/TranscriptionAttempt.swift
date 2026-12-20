import Foundation

enum AttemptStatus: String, Codable, Sendable {
    case success
    case failed
    case pending
    case cancelled
}

enum ProcessingOutcome: String, Codable, Sendable, Equatable {
    case notRequested
    case processed
    case unchanged
    case failedFallback
}

struct WordTimestamp: Codable, Sendable, Equatable {
    let word: String
    let startSeconds: Double
    let endSeconds: Double
}

struct TranscriptionAttempt: Codable, Sendable, Identifiable, Equatable {
    let id: UUID
    let providerID: String
    let modelName: String
    let languageCode: String
    let providerOptions: [String: String]
    let applyTextProcessing: Bool
    let rawText: String?
    let processedText: String?
    let authoritativeText: String?
    let status: AttemptStatus
    let failureReason: String?
    let createdAt: Date
    let durationMs: Int?
    let wordTimestamps: [WordTimestamp]?
    /// Speaker turns of the raw transcript (Gemini diarization); nil otherwise.
    let speakerTurns: [SpeakerTurn]?
    let processingOutcome: ProcessingOutcome?
    var isTransientForRetry: Bool? = nil

    init(
        id: UUID = UUID(),
        providerID: String,
        modelName: String,
        languageCode: String,
        providerOptions: [String: String] = [:],
        applyTextProcessing: Bool,
        rawText: String?,
        processedText: String?,
        authoritativeText: String?,
        status: AttemptStatus,
        failureReason: String?,
        createdAt: Date = Date(),
        durationMs: Int?,
        wordTimestamps: [WordTimestamp]? = nil,
        speakerTurns: [SpeakerTurn]? = nil,
        processingOutcome: ProcessingOutcome? = nil,
        isTransientForRetry: Bool? = nil
    ) {
        self.id = id
        self.providerID = providerID
        self.modelName = modelName
        self.languageCode = languageCode
        self.providerOptions = providerOptions
        self.applyTextProcessing = applyTextProcessing
        self.rawText = rawText
        self.processedText = processedText
        self.authoritativeText = authoritativeText
        self.status = status
        self.failureReason = failureReason
        self.createdAt = createdAt
        self.durationMs = durationMs
        self.wordTimestamps = wordTimestamps
        self.speakerTurns = speakerTurns
        self.processingOutcome = processingOutcome
        self.isTransientForRetry = isTransientForRetry
    }

    static func == (lhs: TranscriptionAttempt, rhs: TranscriptionAttempt) -> Bool {
        lhs.id == rhs.id
            && lhs.providerID == rhs.providerID
            && lhs.modelName == rhs.modelName
            && lhs.languageCode == rhs.languageCode
            && lhs.providerOptions == rhs.providerOptions
            && lhs.applyTextProcessing == rhs.applyTextProcessing
            && lhs.rawText == rhs.rawText
            && lhs.processedText == rhs.processedText
            && lhs.authoritativeText == rhs.authoritativeText
            && lhs.status == rhs.status
            && lhs.failureReason == rhs.failureReason
            && lhs.createdAt == rhs.createdAt
            && lhs.durationMs == rhs.durationMs
            && lhs.wordTimestamps == rhs.wordTimestamps
            && lhs.speakerTurns == rhs.speakerTurns
            && lhs.processingOutcome == rhs.processingOutcome
    }

    private enum CodingKeys: String, CodingKey {
        case id, providerID, modelName, languageCode, providerOptions, applyTextProcessing, rawText, processedText, authoritativeText, status, failureReason, createdAt, durationMs, wordTimestamps, speakerTurns, processingOutcome
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        providerID = try container.decodeIfPresent(String.self, forKey: .providerID) ?? ""
        modelName = try container.decodeIfPresent(String.self, forKey: .modelName) ?? ""
        languageCode = try container.decodeIfPresent(String.self, forKey: .languageCode) ?? ""
        providerOptions = try container.decodeIfPresent([String: String].self, forKey: .providerOptions) ?? [:]
        applyTextProcessing = try container.decodeIfPresent(Bool.self, forKey: .applyTextProcessing) ?? false
        rawText = try container.decodeIfPresent(String.self, forKey: .rawText)
        processedText = try container.decodeIfPresent(String.self, forKey: .processedText)
        authoritativeText = try container.decodeIfPresent(String.self, forKey: .authoritativeText)
        status = try container.decodeIfPresent(AttemptStatus.self, forKey: .status) ?? .failed
        failureReason = try container.decodeIfPresent(String.self, forKey: .failureReason)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        durationMs = try container.decodeIfPresent(Int.self, forKey: .durationMs)
        wordTimestamps = try container.decodeIfPresent([WordTimestamp].self, forKey: .wordTimestamps)
        // Older history has no speaker turns; an unreadable value must not drop the attempt.
        speakerTurns = (try? container.decodeIfPresent([SpeakerTurn].self, forKey: .speakerTurns)) ?? nil
        processingOutcome = try container.decodeIfPresent(ProcessingOutcome.self, forKey: .processingOutcome)
        isTransientForRetry = nil
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(providerID, forKey: .providerID)
        try container.encode(modelName, forKey: .modelName)
        try container.encode(languageCode, forKey: .languageCode)
        try container.encode(providerOptions, forKey: .providerOptions)
        try container.encode(applyTextProcessing, forKey: .applyTextProcessing)
        try container.encodeIfPresent(rawText, forKey: .rawText)
        try container.encodeIfPresent(processedText, forKey: .processedText)
        try container.encodeIfPresent(authoritativeText, forKey: .authoritativeText)
        try container.encode(status, forKey: .status)
        try container.encodeIfPresent(failureReason, forKey: .failureReason)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(durationMs, forKey: .durationMs)
        try container.encodeIfPresent(wordTimestamps, forKey: .wordTimestamps)
        try container.encodeIfPresent(speakerTurns, forKey: .speakerTurns)
        try container.encodeIfPresent(processingOutcome, forKey: .processingOutcome)
    }
}
