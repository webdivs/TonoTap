import Foundation

@available(*, deprecated, message: "Legacy decoding shim: use HistoryItem via HistoryStore.decodeHistory(data:)")
struct TranscriptionEntry: Identifiable, Codable, Sendable {
    let id: UUID
    let text: String
    /// Original transcript before replacements/LLM post-processing changed it; nil when identical.
    let rawText: String?
    let timestamp: Date
    let providerID: String
    let modelName: String
    let duration: TimeInterval?

    /// Path relative to the Recordings/ folder in Application Support
    let audioFileName: String?

    let status: Status

    enum Status: String, Codable, Sendable {
        case success, failed
    }

    init(text: String, rawText: String? = nil, providerID: String, modelName: String, duration: TimeInterval? = nil, audioFileName: String? = nil, status: Status = .success) {
        self.id = UUID()
        self.text = text
        self.rawText = rawText
        self.timestamp = Date()
        self.providerID = providerID
        self.modelName = modelName
        self.duration = duration
        self.audioFileName = audioFileName
        self.status = status
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, rawText, timestamp, providerID, modelName, duration, audioFileName, status
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        rawText = try container.decodeIfPresent(String.self, forKey: .rawText)
        timestamp = try container.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date()
        providerID = try container.decodeIfPresent(String.self, forKey: .providerID) ?? ""
        modelName = try container.decodeIfPresent(String.self, forKey: .modelName) ?? ""
        duration = try container.decodeIfPresent(TimeInterval.self, forKey: .duration)
        audioFileName = try container.decodeIfPresent(String.self, forKey: .audioFileName)
        status = try container.decodeIfPresent(Status.self, forKey: .status) ?? .success
    }
}
