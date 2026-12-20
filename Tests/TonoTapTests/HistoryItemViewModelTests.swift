import SwiftUI
import XCTest

@testable import TonoTap

@MainActor
struct MockAudioStore: AudioAssetStoreProtocol {
    var existsResult: Bool
    var urlResult: URL
    init(existsResult: Bool, urlResult: URL = URL(fileURLWithPath: "/tmp/fake.wav")) {
        self.existsResult = existsResult
        self.urlResult = urlResult
    }
    func exists(_ asset: AudioAsset) -> Bool { existsResult }
    func url(for asset: AudioAsset) -> URL { urlResult }
}

@MainActor
final class HistoryItemViewModelTests: XCTestCase {

    private func makeAsset(id: UUID = UUID(), name: String = "rec.wav") -> AudioAsset {
        AudioAsset(id: id, source: .microphone, internalFileName: name, originalFileName: nil, durationSeconds: 1.2, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: false)
    }

    private func makeAttempt(id: UUID = UUID(), provider: String = "groq", model: String = "whisper-large-v3", lang: String = "ar", status: AttemptStatus, options: [String: String] = [:], text: String? = "hello") -> TranscriptionAttempt {
        TranscriptionAttempt(id: id, providerID: provider, modelName: model, languageCode: lang, providerOptions: options, applyTextProcessing: false, rawText: text, processedText: nil, authoritativeText: text, status: status, failureReason: status == .failed ? "network timeout" : nil, createdAt: Date(), durationMs: 1200)
    }

    func test_audioUnavailableWhenNilAsset() {
        let item = HistoryItem(id: UUID(), audioAsset: nil, attempts: [makeAttempt(status: .failed)], authoritativeAttemptID: nil, createdAt: Date())
        let vm = HistoryItemViewModel(item: item, store: MockAudioStore(existsResult: true), whisperAvailable: false)
        XCTAssertFalse(vm.isAudioAvailable)
        XCTAssertEqual(vm.audioUnavailableTooltip, L10n.t("Audio unavailable", "الصوت غير متاح"))
        XCTAssertFalse(vm.canRetry)
        XCTAssertFalse(vm.canReTranscribe)
    }

    func test_audioUnavailableWhenMissingFile() {
        let asset = makeAsset()
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [makeAttempt(status: .failed)], authoritativeAttemptID: nil, createdAt: Date())
        let vm = HistoryItemViewModel(item: item, store: MockAudioStore(existsResult: false), whisperAvailable: false)
        XCTAssertFalse(vm.isAudioAvailable)
        XCTAssertEqual(vm.audioUnavailableTooltip, L10n.t("Audio unavailable", "الصوت غير متاح"))
        XCTAssertFalse(vm.canRetry)
        XCTAssertFalse(vm.canReTranscribe)
        XCTAssertFalse(vm.canRetry(attempt: item.attempts[0]))
        XCTAssertFalse(vm.canReTranscribe(attempt: item.attempts[0]))
    }

    func test_audioAvailableEnablesRetryAndReTranscribe() {
        let asset = makeAsset()
        let failed = makeAttempt(status: .failed)
        let success = makeAttempt(status: .success)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed, success], authoritativeAttemptID: success.id, createdAt: Date())
        let vm = HistoryItemViewModel(item: item, store: MockAudioStore(existsResult: true), whisperAvailable: false)
        XCTAssertTrue(vm.isAudioAvailable)
        XCTAssertNil(vm.audioUnavailableTooltip)
        XCTAssertTrue(vm.canRetry)
        XCTAssertTrue(vm.canReTranscribe)
        XCTAssertTrue(vm.canRetry(attempt: failed))
        XCTAssertFalse(vm.canRetry(attempt: success))
        XCTAssertTrue(vm.canReTranscribe(attempt: success))
        XCTAssertTrue(vm.canReTranscribe(attempt: failed))
    }

    func test_canRetryOnlyFailed() {
        let asset = makeAsset()
        let success = makeAttempt(status: .success)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [success], authoritativeAttemptID: success.id, createdAt: Date())
        let vm = HistoryItemViewModel(item: item, store: MockAudioStore(existsResult: true), whisperAvailable: false)
        XCTAssertFalse(vm.canRetry)
    }

    func test_chronologicalAttemptsSorted() {
        let asset = makeAsset()
        let early = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "a", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "first", processedText: nil, authoritativeText: "first", status: .failed, failureReason: "x", createdAt: Date(timeIntervalSince1970: 1000), durationMs: 1000)
        let later = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "a", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "second", processedText: nil, authoritativeText: "second", status: .success, failureReason: nil, createdAt: Date(timeIntervalSince1970: 2000), durationMs: 1000)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [later, early], authoritativeAttemptID: later.id, createdAt: Date())
        let vm = HistoryItemViewModel(item: item, store: MockAudioStore(existsResult: true), whisperAvailable: false)
        XCTAssertEqual(vm.chronologicalAttempts.map(\.id), [early.id, later.id])
    }

    func test_authoritativePreviewFallback() {
        let asset = makeAsset()
        let attempt = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "raw", processedText: nil, authoritativeText: nil, status: .success, failureReason: nil, createdAt: Date(), durationMs: 1000)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [attempt], authoritativeAttemptID: attempt.id, createdAt: Date())
        let vm = HistoryItemViewModel(item: item, store: MockAudioStore(existsResult: true), whisperAvailable: false)
        XCTAssertEqual(vm.authoritativePreview, "raw")
    }

    func test_authoritativePreviewPrefersAuthoritativeText() {
        let asset = makeAsset()
        let attempt = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: true, rawText: "raw", processedText: "processed", authoritativeText: "auth", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1000)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [attempt], authoritativeAttemptID: attempt.id, createdAt: Date())
        let vm = HistoryItemViewModel(item: item, store: MockAudioStore(existsResult: true), whisperAvailable: false)
        XCTAssertEqual(vm.authoritativePreview, "auth")
    }

    func test_canUseAsAuthoritativeOnlySuccessNonAuthoritative() {
        let asset = makeAsset()
        let success1 = makeAttempt(status: .success)
        let success2 = makeAttempt(status: .success)
        let failed = makeAttempt(status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [success1, success2, failed], authoritativeAttemptID: success1.id, createdAt: Date())
        let vm = HistoryItemViewModel(item: item, store: MockAudioStore(existsResult: true), whisperAvailable: false)
        XCTAssertTrue(vm.canUseAsAuthoritative(attempt: success2))
        XCTAssertFalse(vm.canUseAsAuthoritative(attempt: success1))
        XCTAssertFalse(vm.canUseAsAuthoritative(attempt: failed))
    }

    func test_offlineFallbackFalseWhenNotAvailable() {
        let asset = makeAsset()
        let failedCloud = makeAttempt(provider: "groq", status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failedCloud], authoritativeAttemptID: nil, createdAt: Date())
        let vm = HistoryItemViewModel(item: item, store: MockAudioStore(existsResult: true), whisperAvailable: false)
        XCTAssertFalse(vm.showsOfflineFallback)
        XCTAssertFalse(vm.showsOfflineFallback(for: failedCloud))
    }

    func test_offlineFallbackTrueWhenFailedCloudAndWhisperAvailable() {
        let asset = makeAsset()
        let failedCloud = makeAttempt(provider: "groq", status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failedCloud], authoritativeAttemptID: nil, createdAt: Date())
        let vm = HistoryItemViewModel(item: item, store: MockAudioStore(existsResult: true), whisperAvailable: true)
        XCTAssertTrue(vm.showsOfflineFallback)
        XCTAssertTrue(vm.showsOfflineFallback(for: failedCloud))
    }

    func test_offlineFallbackFalseForLocalFailures() {
        let asset = makeAsset()
        let failedLocal = makeAttempt(provider: "local-whisper", status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failedLocal], authoritativeAttemptID: nil, createdAt: Date())
        let vm = HistoryItemViewModel(item: item, store: MockAudioStore(existsResult: true), whisperAvailable: true)
        XCTAssertFalse(vm.showsOfflineFallback)
        XCTAssertFalse(vm.showsOfflineFallback(for: failedLocal))
    }

    func test_offlineFallbackFalseWhenAudioUnavailable() {
        let asset = makeAsset()
        let failedCloud = makeAttempt(provider: "groq", status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failedCloud], authoritativeAttemptID: nil, createdAt: Date())
        let vm = HistoryItemViewModel(item: item, store: MockAudioStore(existsResult: false), whisperAvailable: true)
        XCTAssertFalse(vm.showsOfflineFallback)
        XCTAssertFalse(vm.showsOfflineFallback(for: failedCloud))
    }

    func test_offlineFallbackFalseWhenSuccessOnly() {
        let asset = makeAsset()
        let success = makeAttempt(provider: "groq", status: .success)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [success], authoritativeAttemptID: success.id, createdAt: Date())
        let vm = HistoryItemViewModel(item: item, store: MockAudioStore(existsResult: true), whisperAvailable: true)
        XCTAssertFalse(vm.showsOfflineFallback)
    }

    func test_statusDescriptionAndColorConsistency() {
        let asset = makeAsset()
        let pending = makeAttempt(status: .pending)
        let success = makeAttempt(status: .success)
        let failed = makeAttempt(status: .failed)

        let pendingItem = HistoryItem(id: UUID(), audioAsset: asset, attempts: [pending], authoritativeAttemptID: nil, createdAt: Date())
        let vmPending = HistoryItemViewModel(item: pendingItem, store: MockAudioStore(existsResult: true), whisperAvailable: false)
        XCTAssertEqual(vmPending.statusDescription, L10n.t("Transcribing…", "جارٍ التفريغ…"))
        XCTAssertEqual(vmPending.statusColor, Color.orange)

        let successItem = HistoryItem(id: UUID(), audioAsset: asset, attempts: [success], authoritativeAttemptID: success.id, createdAt: Date())
        let vmSuccess = HistoryItemViewModel(item: successItem, store: MockAudioStore(existsResult: true), whisperAvailable: false)
        XCTAssertEqual(vmSuccess.statusDescription, L10n.t("Completed", "مكتمل"))
        XCTAssertEqual(vmSuccess.statusColor, AppColors.brand)

        let failedItem = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let vmFailed = HistoryItemViewModel(item: failedItem, store: MockAudioStore(existsResult: true), whisperAvailable: false)
        XCTAssertEqual(vmFailed.statusDescription, L10n.t("Failed", "فشل"))
        XCTAssertEqual(vmFailed.statusColor, Color.red)

        let mixedItem = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed, success], authoritativeAttemptID: success.id, createdAt: Date())
        let vmMixed = HistoryItemViewModel(item: mixedItem, store: MockAudioStore(existsResult: true), whisperAvailable: false)
        XCTAssertEqual(vmMixed.statusDescription, L10n.t("Completed", "مكتمل"))
        XCTAssertEqual(vmMixed.statusColor, AppColors.brand, "Completed should be brand even if old failed exists")
    }

    func test_whisperAvailabilityInjectedNotDefault() {
        let asset = makeAsset()
        let failed = makeAttempt(provider: "groq", status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let vmFalse = HistoryItemViewModel(item: item, store: MockAudioStore(existsResult: true), whisperAvailable: false)
        XCTAssertFalse(vmFalse.showsOfflineFallback)
        let vmTrue = HistoryItemViewModel(item: item, store: MockAudioStore(existsResult: true), whisperAvailable: true)
        XCTAssertTrue(vmTrue.showsOfflineFallback)
    }

    @MainActor
    func test_reTranscribeSnapshotHelper() {
        let item = HistoryItem(id: UUID(), audioAsset: makeAsset(), attempts: [makeAttempt(provider: "groq", model: "whisper-large-v3", lang: "ar", status: .success)], authoritativeAttemptID: nil, createdAt: Date())
        let source = item.attempts[0]
        let appState = AppState()
        let sheet = ReTranscribeSheet(item: item, sourceAttempt: source, appState: appState)
        let snap = sheet.currentSnapshot()
        XCTAssertEqual(snap.providerID, "groq")
        XCTAssertEqual(snap.model, "whisper-large-v3")
        XCTAssertEqual(snap.language, "ar")
        XCTAssertEqual(snap.applyTextProcessing, false)
    }
}
