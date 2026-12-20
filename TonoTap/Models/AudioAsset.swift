import Foundation

enum AudioSource: String, Codable, Sendable {
    case microphone
    case importedFile
}

struct AudioAsset: Codable, Sendable, Identifiable, Equatable {
    let id: UUID
    let source: AudioSource
    let internalFileName: String
    let originalFileName: String?
    let durationSeconds: TimeInterval?
    let byteSize: Int?
    let createdAt: Date
    let expiresAt: Date?
    var isPendingProtected: Bool
}
