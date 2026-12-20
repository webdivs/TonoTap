import Foundation

struct HistoryItem: Codable, Sendable, Identifiable, Equatable {
    let id: UUID
    var audioAsset: AudioAsset?
    var attempts: [TranscriptionAttempt]
    var authoritativeAttemptID: UUID?
    var createdAt: Date

    func authoritativeAttempt() -> TranscriptionAttempt? {
        guard let authoritativeAttemptID else {
            return attempts.first
        }
        return attempts.first(where: { $0.id == authoritativeAttemptID }) ?? attempts.first
    }

    mutating func setAuthoritativeAttempt(id: UUID) {
        guard attempts.contains(where: { $0.id == id }) else { return }
        authoritativeAttemptID = id
    }
}
