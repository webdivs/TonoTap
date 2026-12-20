import Foundation

enum JobStatus: String, Codable, Sendable {
    case queued
    case running
    case succeeded
    case failed
    case cancelled
}

struct TranscriptionJob: Codable, Sendable, Identifiable, Equatable {
    let id: UUID
    let audioAssetID: UUID
    let providerID: String
    let modelName: String
    let languageCode: String
    let providerOptions: [String: String]
    let applyTextProcessing: Bool
    let createdAt: Date
    var status: JobStatus

    init(
        id: UUID = UUID(),
        audioAssetID: UUID,
        providerID: String,
        modelName: String,
        languageCode: String,
        providerOptions: [String: String] = [:],
        applyTextProcessing: Bool,
        createdAt: Date = Date(),
        status: JobStatus = .queued
    ) {
        self.id = id
        self.audioAssetID = audioAssetID
        self.providerID = providerID
        self.modelName = modelName
        self.languageCode = languageCode
        self.providerOptions = providerOptions
        self.applyTextProcessing = applyTextProcessing
        self.createdAt = createdAt
        self.status = status
    }
}

struct JobResult: Sendable {
    let jobID: UUID
    let attempt: TranscriptionAttempt
    let authoritativeText: String
}
