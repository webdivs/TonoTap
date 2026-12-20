import Foundation
import SwiftUI

@MainActor
struct HistoryItemViewModel: Sendable {
    let item: HistoryItem
    let store: any AudioAssetStoreProtocol
    let whisperAvailable: Bool

    init(item: HistoryItem, store: any AudioAssetStoreProtocol, whisperAvailable: Bool) {
        self.item = item
        self.store = store
        self.whisperAvailable = whisperAvailable
    }

    var isAudioAvailable: Bool {
        guard let asset = item.audioAsset else { return false }
        return store.exists(asset)
    }

    var audioUnavailableTooltip: String? {
        isAudioAvailable ? nil : L10n.t("Audio unavailable", "الصوت غير متاح")
    }

    var chronologicalAttempts: [TranscriptionAttempt] {
        item.attempts.sorted { $0.createdAt < $1.createdAt }
    }

    var authoritativeAttempt: TranscriptionAttempt? {
        item.authoritativeAttempt()
    }

    var authoritativePreview: String? {
        guard let attempt = authoritativeAttempt else { return nil }
        if let text = attempt.authoritativeText, !text.isEmpty { return text }
        if let raw = attempt.rawText, !raw.isEmpty { return raw }
        return nil
    }

    var statusDescription: String {
        if item.attempts.contains(where: { $0.status == .pending }) {
            return L10n.t("Transcribing…", "جارٍ التفريغ…")
        }
        if let auth = authoritativeAttempt, auth.status == .success {
            return L10n.t("Completed", "مكتمل")
        }
        if item.attempts.contains(where: { $0.status == .success }) {
            return L10n.t("Completed", "مكتمل")
        }
        if item.attempts.contains(where: { $0.status == .failed }) {
            return L10n.t("Failed", "فشل")
        }
        if item.attempts.contains(where: { $0.status == .cancelled }) {
            return L10n.t("Cancelled", "أُلغي")
        }
        if item.attempts.isEmpty {
            return L10n.t("No attempts", "لا محاولات")
        }
        return L10n.t("Pending", "قيد الانتظار")
    }

    var canRetry: Bool {
        guard isAudioAvailable else { return false }
        return item.attempts.contains(where: { $0.status == .failed })
    }

    var canReTranscribe: Bool {
        isAudioAvailable
    }

    func canRetry(attempt: TranscriptionAttempt) -> Bool {
        guard isAudioAvailable else { return false }
        return attempt.status == .failed
    }

    func canReTranscribe(attempt: TranscriptionAttempt) -> Bool {
        isAudioAvailable
    }

    func canUseAsAuthoritative(attempt: TranscriptionAttempt) -> Bool {
        attempt.status == .success && attempt.id != item.authoritativeAttemptID
    }

    var showsOfflineFallback: Bool {
        guard whisperAvailable else { return false }
        guard isAudioAvailable else { return false }
        let hasFailedCloud = item.attempts.contains { attempt in
            attempt.status == .failed && attempt.providerID != "local-whisper"
        }
        return hasFailedCloud
    }

    func showsOfflineFallback(for attempt: TranscriptionAttempt) -> Bool {
        guard whisperAvailable else { return false }
        guard isAudioAvailable else { return false }
        return attempt.status == .failed && attempt.providerID != "local-whisper"
    }

    var statusColor: Color {
        if item.attempts.contains(where: { $0.status == .pending }) { return Color.orange }
        if let auth = authoritativeAttempt, auth.status == .success { return AppColors.brand }
        if item.attempts.contains(where: { $0.status == .success }) { return AppColors.brand }
        if item.attempts.contains(where: { $0.status == .failed }) { return Color.red }
        if item.attempts.contains(where: { $0.status == .cancelled }) { return Color.secondary }
        return Color.secondary
    }
}
