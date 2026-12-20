import Foundation
import XCTest

@testable import TonoTap

actor TestBarrier {
    private var entered = false
    private var enteredContinuation: CheckedContinuation<Void, Never>?
    private var resumeRequested = false
    private var resumeContinuation: CheckedContinuation<Void, Never>?

    func waitForEntered() async {
        if entered { return }
        await withCheckedContinuation { c in enteredContinuation = c }
    }

    func signalEntered() {
        entered = true
        enteredContinuation?.resume()
        enteredContinuation = nil
    }

    func waitForResume() async {
        if resumeRequested { return }
        await withCheckedContinuation { c in resumeContinuation = c }
    }

    func signalResume() {
        resumeRequested = true
        resumeContinuation?.resume()
        resumeContinuation = nil
    }
}

@MainActor
final class HistoryGroupingTests: XCTestCase {

    private var tmpDir: URL!
    private var historyFile: URL!
    private var pendingFile: URL!

    override func setUp() async throws {
        try await super.setUp()
        tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        historyFile = tmpDir.appendingPathComponent("history.json")
        pendingFile = tmpDir.appendingPathComponent("pending_jobs.json")
        AppState.historyFileOverride = historyFile
        AppState.pendingJobsFileOverride = pendingFile
        AppState.disablePathMonitorForTesting = true
        AppState._resetHistoryOverridesForTesting()
        // Ensure no real history interferes
        AppState.historyFileOverride = historyFile
        // Create empty history file
        try? Data("[]".utf8).write(to: historyFile)
    }

    override func tearDown() async throws {
        AppState.historyFileOverride = nil
        AppState.pendingJobsFileOverride = nil
        AppState.disablePathMonitorForTesting = false
        AppState._resetHistoryOverridesForTesting()
        if let tmpDir { try? FileManager.default.removeItem(at: tmpDir) }
        try await super.tearDown()
    }

    private func makeWAVData() -> Data {
        let pcm = Data(count: 3200)
        return WAVBuilder.buildWAV(pcmData: pcm, sampleRate: 16000, channels: 1)
    }

    private func makeRealAsset() throws -> AudioAsset {
        let data = makeWAVData()
        let asset = try AudioAssetStore.shared.saveWAVData(data, originalFileName: nil, source: .microphone)
        return asset
    }

    private func makeAttempt(provider: String = "groq", model: String = "whisper-large-v3", lang: String = "ar", status: AttemptStatus, options: [String: String] = [:], text: String? = "hello", failedReason: String? = nil) -> TranscriptionAttempt {
        TranscriptionAttempt(id: UUID(), providerID: provider, modelName: model, languageCode: lang, providerOptions: options, applyTextProcessing: false, rawText: text, processedText: nil, authoritativeText: text, status: status, failureReason: status == .failed ? (failedReason ?? "network timeout") : nil, createdAt: Date(), durationMs: 1200)
    }

    func test_retryReusesExactSnapshotDespiteChangedSettings() async {
        // Arrange: failed attempt with groq/ar, settings later changed to openai/en
        let asset = try! makeRealAsset()
        let failed = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: ["custom": "1"], applyTextProcessing: true, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "timeout", createdAt: Date(timeIntervalSince1970: 1000), durationMs: 1200)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        // Change global settings to different provider after failure
        appState.settings.activeProviderID = "openai"
        appState.settings.openAI.language = "en"
        appState.settings.openAI.model = "gpt-4o-transcribe"
        // Mock engine to capture snapshot
        var captured: TranscriptionJob?
        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        AppState.historyEngineRunnerOverride = { job, data in
            captured = job
            let attempt = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "retried", processedText: nil, authoritativeText: "retried", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "retried")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        await appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)

        XCTAssertEqual(captured?.providerID, "groq", "Retry must use exact snapshot provider")
        XCTAssertEqual(captured?.modelName, "whisper-large-v3")
        XCTAssertEqual(captured?.languageCode, "ar")
        XCTAssertEqual(captured?.providerOptions, ["custom": "1"])
        XCTAssertEqual(captured?.applyTextProcessing, true)
        // Verify history preserved source
        let updated = appState.transcriptionHistory.first(where: { $0.id == item.id })!
        XCTAssertTrue(updated.attempts.contains(where: { $0.id == failed.id && $0.status == .failed }), "Source failed attempt must remain")
        XCTAssertEqual(updated.attempts.count, 2)
        XCTAssertEqual(updated.attempts.last?.authoritativeText, "retried")

        AppState._resetHistoryOverridesForTesting()
    }

    func test_reTranscribeAddsNewAttemptWithoutReplacingAuthoritative() async {
        let asset = try! makeRealAsset()
        let success = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "first", processedText: nil, authoritativeText: "first", status: .success, failureReason: nil, createdAt: Date(timeIntervalSince1970: 1000), durationMs: 1200)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [success], authoritativeAttemptID: success.id, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        AppState.historyEngineRunnerOverride = { job, _ in
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "second", processedText: nil, authoritativeText: "second", status: .success, failureReason: nil, createdAt: Date(timeIntervalSince1970: 2000), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "second")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        await appState.reTranscribe(historyID: item.id, attemptID: success.id, providerID: "openai", model: "gpt-4o-transcribe", language: "en", options: [:], applyTextProcessing: false)

        let updated = appState.transcriptionHistory.first(where: { $0.id == item.id })!
        XCTAssertEqual(updated.attempts.count, 2, "Re-transcribe must append exactly one")
        XCTAssertEqual(updated.authoritativeAttemptID, success.id, "Authoritative must not auto-switch")
        XCTAssertEqual(updated.attempts[0].id, success.id)
        XCTAssertEqual(updated.attempts[1].authoritativeText, "second")

        // Explicit set
        let newID = updated.attempts[1].id
        appState.setAuthoritativeResult(historyID: item.id, attemptID: newID)
        let after = appState.transcriptionHistory.first(where: { $0.id == item.id })!
        XCTAssertEqual(after.authoritativeAttemptID, newID)
        XCTAssertEqual(after.authoritativeAttempt()?.authoritativeText, "second")

        AppState._resetHistoryOverridesForTesting()
    }

    func test_pendingPersistedBeforeEngine() async {
        let asset = try! makeRealAsset()
        let failed = makeAttempt(status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        var engineCalled = false
        var pendingExistsWhenEngineCalled = false
        AppState.historyEngineRunnerOverride = { job, data in
            engineCalled = true
            // Check that pending attempt already persisted in history file
            let fileData = try? Data(contentsOf: self.historyFile)
            if let data = fileData, let decoded = try? HistoryStore.decodeHistory(data: data) {
                if let it = decoded.first(where: { $0.id == item.id }) {
                    pendingExistsWhenEngineCalled = it.attempts.contains(where: { $0.status == .pending })
                }
            }
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "ok", processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "ok")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        await appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)

        XCTAssertTrue(engineCalled)
        XCTAssertTrue(pendingExistsWhenEngineCalled, "Pending must be persisted before engine call")
        AppState._resetHistoryOverridesForTesting()
    }

    func test_sourceAttemptPreservedAndChronological() async {
        let asset = try! makeRealAsset()
        let failed = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "x", createdAt: Date(timeIntervalSince1970: 1000), durationMs: 1200)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date(timeIntervalSince1970: 900))
        let appState = AppState()
        appState._setHistoryForTesting([item])
        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        AppState.historyEngineRunnerOverride = { job, _ in
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "new", processedText: nil, authoritativeText: "new", status: .success, failureReason: nil, createdAt: Date(timeIntervalSince1970: 2000), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "new")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        await appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)

        let updated = appState.transcriptionHistory.first(where: { $0.id == item.id })!
        XCTAssertEqual(updated.attempts.count, 2)
        XCTAssertEqual(updated.attempts[0].id, failed.id, "Original must stay first (chronological)")
        XCTAssertTrue(updated.attempts[0].status == .failed)
        XCTAssertTrue(updated.attempts[1].createdAt > updated.attempts[0].createdAt)
        XCTAssertEqual(updated.attempts[1].status, .success)
        AppState._resetHistoryOverridesForTesting()
    }

    func test_exactPendingReplacementNoDuplicate() async {
        let asset = try! makeRealAsset()
        let failed = makeAttempt(status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        AppState.historyEngineRunnerOverride = { job, _ in
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: [:], applyTextProcessing: false, rawText: "done", processedText: nil, authoritativeText: "done", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "done")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        await appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)
        let after = appState.transcriptionHistory.first(where: { $0.id == item.id })!
        XCTAssertEqual(after.attempts.count, 2, "Must replace pending, not append duplicate")
        XCTAssertFalse(after.attempts.contains(where: { $0.status == .pending }), "No pending should remain")

        AppState._resetHistoryOverridesForTesting()
    }

    func test_providerCapabilityPreflightNoEngine() async {
        let asset = try! makeRealAsset()
        // asset duration 1.2s, google with 60s limit would pass, but we use google with 61s to force failure via manual duration override?
        // Instead set asset duration to 61s to trigger google validation
        let longAsset = AudioAsset(id: asset.id, source: asset.source, internalFileName: asset.internalFileName, originalFileName: asset.originalFileName, durationSeconds: 61, byteSize: asset.byteSize, createdAt: asset.createdAt, expiresAt: asset.expiresAt, isPendingProtected: false)
        let failed = TranscriptionAttempt(id: UUID(), providerID: "google", modelName: "latest_long", languageCode: "ar-SA", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "x", createdAt: Date(), durationMs: 61000)
        let item = HistoryItem(id: UUID(), audioAsset: longAsset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        var engineCalled = false
        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        AppState.historyEngineRunnerOverride = { _, _ in
            engineCalled = true
            fatalError("should not be called")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        await appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)
        XCTAssertFalse(engineCalled, "Engine must not be called when capability validation fails")
        XCTAssertEqual(appState.transcriptionHistory.first(where: { $0.id == item.id })!.attempts.count, 1, "No pending should be created")
        XCTAssertNotNil(appState.lastError)

        AppState._resetHistoryOverridesForTesting()
        // Cleanup asset file
        try? AudioAssetStore.shared.deleteAsset(asset)
    }

    func test_missingKeyPreflightNoEngine() async {
        let asset = try! makeRealAsset()
        let failed = makeAttempt(provider: "groq", status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        var engineCalled = false
        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        AppState.historyEngineRunnerOverride = { _, _ in
            engineCalled = true
            fatalError()
        }
        AppState.providerAvailabilityOverride = { _, _ in false }

        await appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)
        XCTAssertFalse(engineCalled)
        XCTAssertEqual(appState.transcriptionHistory.first(where: { $0.id == item.id })!.attempts.count, 1)

        AppState._resetHistoryOverridesForTesting()
    }

    func test_audioUnavailablePreflightNoEngine() async {
        let fakeAsset = AudioAsset(id: UUID(), source: .microphone, internalFileName: "nonexistent_\(UUID().uuidString).wav", originalFileName: nil, durationSeconds: 1, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: false)
        let failed = makeAttempt(status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: fakeAsset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        var engineCalled = false
        AppState.historyEngineRunnerOverride = { _, _ in
            engineCalled = true
            fatalError()
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        await appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)
        XCTAssertFalse(engineCalled)
        XCTAssertEqual(appState.transcriptionHistory.first(where: { $0.id == item.id })!.attempts.count, 1)
        XCTAssertEqual(appState.lastError, L10n.t("Audio unavailable", "الصوت غير متاح"))

        AppState._resetHistoryOverridesForTesting()
    }

    func test_nilAudioDisables() async {
        let failed = makeAttempt(status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: nil, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        var engineCalled = false
        AppState.historyEngineRunnerOverride = { _, _ in
            engineCalled = true
            fatalError()
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        await appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)
        XCTAssertFalse(engineCalled)
        XCTAssertEqual(appState.lastError, L10n.t("Audio unavailable", "الصوت غير متاح"))
        // Also reTranscribe should fail
        await appState.reTranscribe(historyID: item.id, attemptID: failed.id, providerID: "groq", model: "whisper-large-v3", language: "ar", options: [:], applyTextProcessing: false)
        XCTAssertFalse(engineCalled)

        AppState._resetHistoryOverridesForTesting()
    }

    func test_concurrentDuplicateBlocked() async {
        let asset = try! makeRealAsset()
        let failed = makeAttempt(status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        AppState.historyAudioLoaderOverride = { _ in
            try await Task.sleep(for: .milliseconds(200))
            return self.makeWAVData()
        }
        var callCount = 0
        AppState.historyEngineRunnerOverride = { job, _ in
            callCount += 1
            try? await Task.sleep(for: .milliseconds(200))
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: [:], applyTextProcessing: false, rawText: "ok", processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "ok")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        async let a: Void = appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)
        async let b: Void = appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)
        await a
        await b

        XCTAssertEqual(callCount, 1, "Concurrent duplicate must be blocked")
        let updated = appState.transcriptionHistory.first(where: { $0.id == item.id })!
        XCTAssertEqual(updated.attempts.count, 2, "Only one retry should add one attempt")

        AppState._resetHistoryOverridesForTesting()
    }

    func test_persistenceInsertionRollbackNoEngine() async {
        let asset = try! makeRealAsset()
        let failed = makeAttempt(status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        // Make history file path unwritable (parent is file)
        let badParent = tmpDir.appendingPathComponent("badParentFile")
        FileManager.default.createFile(atPath: badParent.path, contents: Data("x".utf8))
        let badHistoryFile = badParent.appendingPathComponent("history.json")
        let original = AppState.historyFileOverride
        AppState.historyFileOverride = badHistoryFile
        var engineCalled = false
        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        AppState.historyEngineRunnerOverride = { _, _ in
            engineCalled = true
            fatalError()
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        await appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)

        XCTAssertFalse(engineCalled, "Engine must not be called when persistence fails")
        XCTAssertEqual(appState.transcriptionHistory.first(where: { $0.id == item.id })!.attempts.count, 1, "Rollback must keep original count")
        AppState.historyFileOverride = original
        AppState._resetHistoryOverridesForTesting()
    }

    func test_transientProtectionAndCoordinator() async {
        let asset = try! makeRealAsset()
        let failed = makeAttempt(status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        appState.retryCoordinator = RetryCoordinator(storageURL: pendingFile, isAutoRetryEnabled: false, engineRunner: { _, _ in nil }, audioLoader: { _ in self.makeWAVData() }, onLog: { _, _ in })
        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        AppState.historyEngineRunnerOverride = { job, _ in
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "timeout", createdAt: Date(), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        await appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)

        let updated = appState.transcriptionHistory.first(where: { $0.id == item.id })!
        XCTAssertEqual(updated.attempts.count, 2)
        XCTAssertTrue(updated.audioAsset?.isPendingProtected == true, "Transient failure must keep protected")
        XCTAssertEqual(appState.retryCoordinator?.pendingJobIDs().count, 1)

        AppState._resetHistoryOverridesForTesting()
    }

    func test_successfulRetryClearsOldPending() async {
        let asset = try! makeRealAsset()
        let failed = makeAttempt(status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        let coordinator = RetryCoordinator(storageURL: pendingFile, isAutoRetryEnabled: false, engineRunner: { _, _ in nil }, audioLoader: { _ in self.makeWAVData() }, onLog: { _, _ in })
        appState.retryCoordinator = coordinator
        // Simulate old pending for same asset
        let oldJob = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let fakeError = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [NSLocalizedDescriptionKey: "timeout"])
        coordinator.registerFailedJob(oldJob, error: fakeError, audioAsset: asset)
        XCTAssertEqual(coordinator.pendingJobIDs().count, 1)

        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        AppState.historyEngineRunnerOverride = { job, _ in
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: [:], applyTextProcessing: false, rawText: "ok", processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "ok")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        await appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)

        XCTAssertEqual(coordinator.pendingJobIDs().count, 0, "Successful manual retry must clear old pending for same asset")
        AppState._resetHistoryOverridesForTesting()
    }

    func test_setAuthoritativeRejectsFailedAndUnknown() {
        let asset = try! makeRealAsset()
        let success = makeAttempt(status: .success)
        let failed = makeAttempt(status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [success, failed], authoritativeAttemptID: success.id, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])

        appState.setAuthoritativeResult(historyID: item.id, attemptID: failed.id)
        XCTAssertEqual(appState.transcriptionHistory.first(where: { $0.id == item.id })!.authoritativeAttemptID, success.id, "Failed attempt must not become authoritative")

        appState.setAuthoritativeResult(historyID: item.id, attemptID: UUID())
        XCTAssertEqual(appState.transcriptionHistory.first(where: { $0.id == item.id })!.authoritativeAttemptID, success.id, "Unknown attempt must not change authoritative")
    }

    func test_setAuthoritativePersistsSuccess() {
        let asset = try! makeRealAsset()
        let s1 = makeAttempt(status: .success)
        let s2 = TranscriptionAttempt(id: UUID(), providerID: "openai", modelName: "gpt-4o-transcribe", languageCode: "en", providerOptions: [:], applyTextProcessing: false, rawText: "second", processedText: nil, authoritativeText: "second", status: .success, failureReason: nil, createdAt: Date(timeIntervalSince1970: 2000), durationMs: 1200)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [s1, s2], authoritativeAttemptID: s1.id, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])

        appState.setAuthoritativeResult(historyID: item.id, attemptID: s2.id)
        XCTAssertEqual(appState.transcriptionHistory.first(where: { $0.id == item.id })!.authoritativeAttemptID, s2.id)
        // Verify persisted
        let data = try? Data(contentsOf: historyFile)
        let decoded = try? HistoryStore.decodeHistory(data: data!)
        XCTAssertEqual(decoded?.first(where: { $0.id == item.id })?.authoritativeAttemptID, s2.id)
    }

    func test_transcribeOfflineUsesLocalWhisper() async {
        let asset = try! makeRealAsset()
        let failed = makeAttempt(provider: "groq", status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        appState.settings.localWhisper.selectedModelID = "large-v3-v20240930"
        AppState.whisperAvailabilityOverride = true
        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        var capturedProvider: String?
        var capturedModel: String?
        AppState.historyEngineRunnerOverride = { job, _ in
            capturedProvider = job.providerID
            capturedModel = job.modelName
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: [:], applyTextProcessing: false, rawText: "offline", processedText: nil, authoritativeText: "offline", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "offline")
        }
        // Even if provider availability override would block groq, offline should use local-whisper which we mock as available
        AppState.providerAvailabilityOverride = { id, _ in id == "local-whisper" ? true : true }

        await appState.transcribeOfflineWithWhisperKit(historyID: item.id)

        XCTAssertEqual(capturedProvider, "local-whisper")
        XCTAssertEqual(capturedModel, "large-v3-v20240930")
        let updated = appState.transcriptionHistory.first(where: { $0.id == item.id })!
        XCTAssertEqual(updated.attempts.count, 2)
        // offline must not auto become authoritative per spec (reTranscribe semantics)
        XCTAssertNil(updated.authoritativeAttemptID, "Offline re-transcribe must not auto-set authoritative when none existed? Actually if no authoritative before, reTranscribe keeps nil, retry would set. Offline uses reTranscribe path which does not auto-set.")

        AppState._resetHistoryOverridesForTesting()
    }

    func test_reTranscribeGeminiOptionsCaptured() async {
        let asset = try! makeRealAsset()
        let success = makeAttempt(status: .success)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [success], authoritativeAttemptID: success.id, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        let geminiOpts = GeminiProviderSettings(language: "ar-EG", mode: .verbatim, customVocabulary: ["term1", "term2"], enableDiarization: true, enableTimestamps: true).toProviderOptions()
        var capturedOpts: [String: String]?
        AppState.historyEngineRunnerOverride = { job, _ in
            capturedOpts = job.providerOptions
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "gemini", processedText: nil, authoritativeText: "gemini", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "gemini")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        await appState.reTranscribe(historyID: item.id, attemptID: success.id, providerID: "google-gemini", model: "gemini-3.5-transcribe", language: "ar-EG", options: geminiOpts, applyTextProcessing: false)

        XCTAssertEqual(capturedOpts?["language"], "ar-EG")
        XCTAssertEqual(capturedOpts?["mode"], "verbatim")
        XCTAssertEqual(capturedOpts?["enableDiarization"], "true")
        XCTAssertEqual(capturedOpts?["enableTimestamps"], "true")
        XCTAssertEqual(capturedOpts?["customVocabulary"]?.contains("term1"), true)

        AppState._resetHistoryOverridesForTesting()
    }

    func test_itemWideConcurrencyBlocksSecondActionOnSameItem() async {
        let asset = try! makeRealAsset()
        let failed = makeAttempt(status: .failed)
        let success = makeAttempt(status: .success)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed, success], authoritativeAttemptID: success.id, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        AppState.historyAudioLoaderOverride = { _ in
            try await Task.sleep(for: .milliseconds(200))
            return self.makeWAVData()
        }
        var callCount = 0
        AppState.historyEngineRunnerOverride = { job, _ in
            callCount += 1
            try? await Task.sleep(for: .milliseconds(200))
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "ok", processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "ok")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        async let a: Void = appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)
        async let b: Void = appState.reTranscribe(historyID: item.id, attemptID: success.id, providerID: "openai", model: "gpt-4o-transcribe", language: "en", options: [:], applyTextProcessing: false)
        await a
        await b

        XCTAssertEqual(callCount, 1, "Second action on same item must be blocked (item-wide concurrency)")
        let updated = appState.transcriptionHistory.first(where: { $0.id == item.id })!
        XCTAssertEqual(updated.attempts.count, 3, "Only one of the two concurrent actions should append")
        XCTAssertTrue(appState.inFlightHistoryItemIDs.isEmpty, "In-flight must be cleared after unwind")
        AppState._resetHistoryOverridesForTesting()
        try? AudioAssetStore.shared.deleteAsset(asset)
    }

    func test_differentItemsCanRunConcurrently() async {
        let asset1 = try! makeRealAsset()
        let asset2 = try! makeRealAsset()
        let failed1 = makeAttempt(status: .failed)
        let failed2 = makeAttempt(status: .failed)
        let item1 = HistoryItem(id: UUID(), audioAsset: asset1, attempts: [failed1], authoritativeAttemptID: nil, createdAt: Date())
        let item2 = HistoryItem(id: UUID(), audioAsset: asset2, attempts: [failed2], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item1, item2])
        AppState.historyAudioLoaderOverride = { _ in
            try await Task.sleep(for: .milliseconds(150))
            return self.makeWAVData()
        }
        var callCount = 0
        AppState.historyEngineRunnerOverride = { job, _ in
            callCount += 1
            try? await Task.sleep(for: .milliseconds(150))
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "ok", processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "ok")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        async let a: Void = appState.retryFailedAttempt(historyID: item1.id, attemptID: failed1.id)
        async let b: Void = appState.retryFailedAttempt(historyID: item2.id, attemptID: failed2.id)
        await a
        await b

        XCTAssertEqual(callCount, 2, "Different items must run concurrently")
        XCTAssertEqual(appState.transcriptionHistory.first(where: { $0.id == item1.id })!.attempts.count, 2)
        XCTAssertEqual(appState.transcriptionHistory.first(where: { $0.id == item2.id })!.attempts.count, 2)
        AppState._resetHistoryOverridesForTesting()
        try? AudioAssetStore.shared.deleteAsset(asset1)
        try? AudioAssetStore.shared.deleteAsset(asset2)
    }

    func test_historyActionErrorVisibleAndClearedOnSuccess() async {
        let asset = try! makeRealAsset()
        let failed = makeAttempt(status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        AppState.providerAvailabilityOverride = { _, _ in false }

        await appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)
        XCTAssertNotNil(appState.historyActionError, "Preflight failure must set visible historyActionError")
        XCTAssertNotNil(appState.lastError)

        AppState.providerAvailabilityOverride = { _, _ in true }
        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        AppState.historyEngineRunnerOverride = { job, _ in
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "ok", processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "ok")
        }
        await appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)
        XCTAssertNil(appState.historyActionError, "Success must clear historyActionError")
        AppState._resetHistoryOverridesForTesting()
        try? AudioAssetStore.shared.deleteAsset(asset)
    }

    func test_terminalSaveFailureDoesNotClaimSuccess() async {
        let asset = try! makeRealAsset()
        let failed = makeAttempt(status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        AppState.historyEngineRunnerOverride = { job, _ in
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "transcript", processedText: nil, authoritativeText: "transcript", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "transcript")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }
        AppState.historyFinalSaveShouldFailForTesting = true

        await appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)

        XCTAssertNotNil(appState.historyActionError)
        XCTAssertTrue(appState.historyActionError!.contains("Failed to save history"))
        // Memory should still have the new attempt (kept) but UI shows error, not success log
        let updated = appState.transcriptionHistory.first(where: { $0.id == item.id })!
        XCTAssertEqual(updated.attempts.count, 2)
        XCTAssertEqual(updated.attempts.last?.status, .success)
        AppState.historyFinalSaveShouldFailForTesting = false
        AppState._resetHistoryOverridesForTesting()
        try? AudioAssetStore.shared.deleteAsset(asset)
    }

    func test_setAuthoritativeAtomicRollbackOnSaveFailure() {
        let asset = try! makeRealAsset()
        let s1 = makeAttempt(status: .success)
        let s2 = TranscriptionAttempt(id: UUID(), providerID: "openai", modelName: "gpt-4o-transcribe", languageCode: "en", providerOptions: [:], applyTextProcessing: false, rawText: "second", processedText: nil, authoritativeText: "second", status: .success, failureReason: nil, createdAt: Date(timeIntervalSince1970: 2000), durationMs: 1200)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [s1, s2], authoritativeAttemptID: s1.id, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        AppState.historyFinalSaveShouldFailForTesting = true

        appState.setAuthoritativeResult(historyID: item.id, attemptID: s2.id)

        let after = appState.transcriptionHistory.first(where: { $0.id == item.id })!
        XCTAssertEqual(after.authoritativeAttemptID, s1.id, "On save failure must remain on old authoritative")
        XCTAssertNotNil(appState.historyActionError)
        XCTAssertTrue(appState.historyActionError!.contains("Failed to save history"))
        AppState.historyFinalSaveShouldFailForTesting = false
        AppState._resetHistoryOverridesForTesting()
        try? AudioAssetStore.shared.deleteAsset(asset)
    }

    func test_pendingPrecisionExactMatchOnly() async {
        let asset = try! makeRealAsset()
        let base = makeAttempt(status: .success)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [base], authoritativeAttemptID: base.id, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        let coordinator = RetryCoordinator(storageURL: pendingFile, isAutoRetryEnabled: false, engineRunner: { _, _ in nil }, audioLoader: { _ in self.makeWAVData() }, onLog: { _, _ in })
        appState.retryCoordinator = coordinator

        let jobA = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let jobB = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: "openai", modelName: "gpt-4o-transcribe", languageCode: "en", providerOptions: [:], applyTextProcessing: false)
        let err = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [NSLocalizedDescriptionKey: "timeout"])
        coordinator.registerFailedJob(jobA, error: err, audioAsset: asset)
        coordinator.registerFailedJob(jobB, error: err, audioAsset: asset)
        XCTAssertEqual(coordinator.pendingJobIDs().count, 2)

        // Create a failed attempt matching jobA
        let failedA = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "timeout", createdAt: Date(), durationMs: 1200)
        let item2 = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failedA], authoritativeAttemptID: nil, createdAt: Date())
        appState._setHistoryForTesting([item2])
        // Also keep pending queue as is (2)
        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        AppState.historyEngineRunnerOverride = { job, _ in
            XCTAssertEqual(job.providerID, "groq")
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "ok", processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "ok")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }

        await appState.retryFailedAttempt(historyID: item2.id, attemptID: failedA.id)

        XCTAssertEqual(coordinator.pendingJobIDs().count, 1, "Exact retry must clear only matching snapshot, preserve unrelated")
        XCTAssertTrue(coordinator.pendingRecords().contains(where: { $0.job.providerID == "openai" }))
        XCTAssertFalse(coordinator.pendingRecords().contains(where: { $0.job.providerID == "groq" }))
        AppState._resetHistoryOverridesForTesting()
        try? AudioAssetStore.shared.deleteAsset(asset)
    }

    func test_retryConcurrentClearPreventsStaleReinsertion() async {
        let asset = try! makeRealAsset()
        let barrier = TestBarrier()
        let job = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let coordinator = RetryCoordinator(
            storageURL: pendingFile,
            isAutoRetryEnabled: false,
            engineRunner: { _, _ in
                await barrier.signalEntered()
                await barrier.waitForResume()
                let att = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "timeout", createdAt: Date(), durationMs: 1200)
                return JobResult(jobID: job.id, attempt: att, authoritativeText: "")
            },
            audioLoader: { _ in self.makeWAVData() },
            onLog: { _, _ in }
        )
        let err = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [NSLocalizedDescriptionKey: "timeout"])
        coordinator.registerFailedJob(job, error: err, audioAsset: asset)
        XCTAssertEqual(coordinator.pendingJobIDs().count, 1)

        let retryTask = Task { await coordinator.retry(jobID: job.id) }
        await barrier.waitForEntered()
        coordinator.clearPending(exactMatchFor: job)
        XCTAssertEqual(coordinator.pendingJobIDs().count, 0)
        await barrier.signalResume()
        _ = await retryTask.value
        XCTAssertEqual(coordinator.pendingJobIDs().count, 0, "Concurrent clear must prevent stale re-insertion after transient failure")

        AppState._resetHistoryOverridesForTesting()
        try? AudioAssetStore.shared.deleteAsset(asset)
    }

    func test_laterLegitimateRegisterAcceptedAfterClear() async {
        let asset = try! makeRealAsset()
        let coordinator = RetryCoordinator(storageURL: pendingFile, isAutoRetryEnabled: false, engineRunner: { _, _ in nil }, audioLoader: { _ in self.makeWAVData() }, onLog: { _, _ in })
        let job = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let err = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [NSLocalizedDescriptionKey: "timeout"])
        coordinator.registerFailedJob(job, error: err, audioAsset: asset)
        XCTAssertEqual(coordinator.pendingJobIDs().count, 1)
        coordinator.clearPending(exactMatchFor: job)
        XCTAssertEqual(coordinator.pendingJobIDs().count, 0)

        let job2 = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        coordinator.registerFailedJob(job2, error: err, audioAsset: asset)
        XCTAssertEqual(coordinator.pendingJobIDs().count, 1, "Later legitimate failure with same snapshot must be accepted")

        AppState._resetHistoryOverridesForTesting()
        try? AudioAssetStore.shared.deleteAsset(asset)
    }

    func test_autoRetryConcurrentClearPreventsStaleReinsertion() async {
        let asset = try! makeRealAsset()
        let barrier = TestBarrier()
        let job = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let coordinator = RetryCoordinator(
            storageURL: pendingFile,
            isAutoRetryEnabled: true,
            engineRunner: { _, _ in
                await barrier.signalEntered()
                await barrier.waitForResume()
                let att = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "timeout", createdAt: Date(), durationMs: 1200)
                return JobResult(jobID: job.id, attempt: att, authoritativeText: "")
            },
            audioLoader: { _ in self.makeWAVData() },
            onLog: { _, _ in }
        )
        let err = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [NSLocalizedDescriptionKey: "timeout"])
        coordinator.registerFailedJob(job, error: err, audioAsset: asset)
        XCTAssertEqual(coordinator.pendingJobIDs().count, 1)

        let autoTask = Task { await coordinator.handleConnectivityRestored() }
        await barrier.waitForEntered()
        coordinator.clearPending(exactMatchFor: job)
        XCTAssertEqual(coordinator.pendingJobIDs().count, 0)
        await barrier.signalResume()
        await autoTask.value
        XCTAssertEqual(coordinator.pendingJobIDs().count, 0, "Auto-retry concurrent clear must prevent resurrection")

        AppState._resetHistoryOverridesForTesting()
        try? AudioAssetStore.shared.deleteAsset(asset)
    }

    func test_finalSaveFailureRetainsPending() async {
        let asset = try! makeRealAsset()
        let failed = makeAttempt(status: .failed)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let appState = AppState()
        appState._setHistoryForTesting([item])
        let coordinator = RetryCoordinator(storageURL: pendingFile, isAutoRetryEnabled: false, engineRunner: { _, _ in nil }, audioLoader: { _ in self.makeWAVData() }, onLog: { _, _ in })
        appState.retryCoordinator = coordinator
        let oldJob = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        coordinator.registerFailedJob(oldJob, error: NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [NSLocalizedDescriptionKey: "timeout"]), audioAsset: asset)
        XCTAssertEqual(coordinator.pendingJobIDs().count, 1)

        AppState.historyAudioLoaderOverride = { _ in self.makeWAVData() }
        AppState.historyEngineRunnerOverride = { job, _ in
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "ok", processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1200)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "ok")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }
        AppState.historyFinalSaveShouldFailForTesting = true

        await appState.retryFailedAttempt(historyID: item.id, attemptID: failed.id)

        XCTAssertEqual(coordinator.pendingJobIDs().count, 1, "On final save failure, matching pending must be retained")
        XCTAssertNotNil(appState.historyActionError)
        AppState.historyFinalSaveShouldFailForTesting = false
        AppState._resetHistoryOverridesForTesting()
        try? AudioAssetStore.shared.deleteAsset(asset)
    }

    func test_delayedSuccessCopiesAndNotifiesWithoutPaste() async {
        var clipboardText: String?
        var notifierText: String?
        struct Stub: TranscriptionProvider {
            var providerID: String { "groq" }
            var displayName: String { "g" }
            var requiresNetwork: Bool { true }
            var requiresAPIKey: Bool { true }
            var supportedLanguages: [String] { ["ar"] }
            var availableModels: [String] { ["m"] }
            func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                TranscriptionResult(text: "delayed via history", language: language, duration: nil, provider: providerID)
            }
        }
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in Stub() },
            textProcessor: { _, _ in nil },
            onPersist: { _, _ in },
            clipboardWriter: { t in clipboardText = t },
            notifier: { t in notifierText = t },
            isDelayed: { true },
            durationEstimator: { _ in 1 },
            onLog: { _, _ in }
        )
        let job = TranscriptionJob(audioAssetID: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let result = await engine.run(job: job, audioData: makeWAVData())
        XCTAssertEqual(clipboardText, "delayed via history")
        XCTAssertEqual(notifierText, "delayed via history")
        XCTAssertEqual(result.authoritativeText, "delayed via history")
        var pasteCount = 0
        let mockPaste: () -> Void = { pasteCount += 1 }
        XCTAssertFalse(DictationPipeline.shouldPaste(isDelayed: true, afterTranscription: .pasteViaCmdV))
        if DictationPipeline.shouldPaste(isDelayed: true, afterTranscription: .pasteViaCmdV) { mockPaste() }
        XCTAssertEqual(pasteCount, 0, "Delayed completion must never invoke PasteService.pasteViaCmdV via production gate")
        pasteCount = 0
        XCTAssertTrue(DictationPipeline.shouldPaste(isDelayed: false, afterTranscription: .pasteViaCmdV))
        if DictationPipeline.shouldPaste(isDelayed: false, afterTranscription: .pasteViaCmdV) { mockPaste() }
        XCTAssertEqual(pasteCount, 1)
        pasteCount = 0
        XCTAssertFalse(DictationPipeline.shouldPaste(isDelayed: false, afterTranscription: .copyToClipboard))
        if DictationPipeline.shouldPaste(isDelayed: false, afterTranscription: .copyToClipboard) { mockPaste() }
        XCTAssertEqual(pasteCount, 0)
        let engineImmediate = TranscriptionJobEngine(
            transcriberFactory: { _, _ in Stub() },
            textProcessor: { _, _ in nil },
            onPersist: { _, _ in },
            clipboardWriter: { t in clipboardText = t },
            notifier: { t in notifierText = t },
            isDelayed: { false },
            durationEstimator: { _ in 1 },
            onLog: { _, _ in }
        )
        clipboardText = nil
        notifierText = nil
        _ = await engineImmediate.run(job: job, audioData: makeWAVData())
        XCTAssertNil(clipboardText, "Immediate must not auto-copy")
        XCTAssertEqual(AppState.isDelayed(for: .idle, forceDelayed: false), true)
        XCTAssertEqual(AppState.isDelayed(for: .recording, forceDelayed: true), true)
        XCTAssertEqual(AppState.isDelayed(for: .recording, forceDelayed: false), false)
    }
}
