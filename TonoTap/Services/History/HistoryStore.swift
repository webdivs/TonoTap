import Foundation

enum HistoryStore {

    static func decodeHistory(data: Data) throws -> [HistoryItem] {
        let decoder = JSONDecoder()
        if let items = try? decoder.decode([HistoryItem].self, from: data) {
            return items
        }
        let legacyEntries = try decoder.decode([TranscriptionEntry].self, from: data)
        return legacyEntries.map { entry in
            let audioAsset: AudioAsset?
            if let name = entry.audioFileName, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                audioAsset = AudioAsset(
                    id: UUID(),
                    source: .microphone,
                    internalFileName: name,
                    originalFileName: nil,
                    durationSeconds: entry.duration,
                    byteSize: nil,
                    createdAt: entry.timestamp,
                    expiresAt: nil,
                    isPendingProtected: false
                )
            } else {
                audioAsset = nil
            }

            let status: AttemptStatus = entry.status == .failed ? .failed : .success
            let attempt = TranscriptionAttempt(
                id: UUID(),
                providerID: entry.providerID,
                modelName: entry.modelName,
                languageCode: "",
                providerOptions: [:],
                applyTextProcessing: entry.rawText != nil,
                rawText: entry.rawText,
                processedText: entry.rawText != nil ? entry.text : nil,
                authoritativeText: entry.text,
                status: status,
                failureReason: nil,
                createdAt: entry.timestamp,
                durationMs: entry.duration.map { Int($0 * 1000) }
            )

            let authoritativeID = attempt.id
            return HistoryItem(
                id: entry.id,
                audioAsset: audioAsset,
                attempts: [attempt],
                authoritativeAttemptID: authoritativeID,
                createdAt: entry.timestamp
            )
        }
    }
}
