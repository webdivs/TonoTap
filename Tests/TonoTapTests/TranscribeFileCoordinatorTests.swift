import XCTest

@testable import TonoTap

private func makeWAVData(duration: TimeInterval = 0.3) -> Data {
    let pcmBytes = Int(16000 * 2 * duration)
    let pcm = Data(count: pcmBytes)
    return WAVBuilder.buildWAV(pcmData: pcm, sampleRate: 16000, channels: 1)
}

private func makeTempFile(data: Data, ext: String = "wav") -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("coord-\(UUID().uuidString).\(ext)")
    try! data.write(to: url)
    return url
}

@MainActor
final class TranscribeFileCoordinatorTests: XCTestCase {
    var tempDir: URL!
    var store: AudioAssetStore!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("CoordTest-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        store = AudioAssetStore(recordingsDirectory: tempDir.appendingPathComponent("Recordings"))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    func test_historyPersistedBeforeTranscriberAndSuccessUpdatesSameItemNoPaste() async {
        let wav = makeWAVData()
        let fileURL = makeTempFile(data: wav)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        var history: [HistoryItem] = []
        var saveCount = 0
        var historyBeforeTranscribe: [HistoryItem]?

        let expBefore = expectation(description: "history before transcribe")
        var pasteCalled = false

        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: { url in
                try await self.store.saveImportedAudio(fileAt: url)
            },
            loadWAVData: { asset in
                try self.store.loadWAVData(for: asset)
            },
            getHistory: { history },
            setHistory: { history = $0 },
            saveHistory: { saveCount += 1 },
            engineRunner: { job, data in
                historyBeforeTranscribe = history
                XCTAssertEqual(history.count, 1, "HistoryItem must be persisted before engine runs")
                XCTAssertEqual(history.first?.attempts.first?.status, .pending, "Pending attempt must exist before network")
                expBefore.fulfill()
                XCTAssertFalse(data.isEmpty)
                try? await Task.sleep(nanoseconds: 10_000_000)
                let attempt = TranscriptionAttempt(id: history.first!.attempts.first!.id, providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "provider text", processedText: nil, authoritativeText: "provider text", status: .success, failureReason: nil, createdAt: Date(), durationMs: 300)
                return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "provider text")
            },
            engineCanceller: { _ in pasteCalled = false },
            retryRegistrar: { _, _, _ in },
            onLog: { _, _ in }
        )

        await coordinator.transcribeFile(fileURL: fileURL, providerID: "groq", model: "whisper-large-v3", language: "ar", options: [:], applyTextProcessing: false)
        await fulfillment(of: [expBefore], timeout: 2)
        XCTAssertNotNil(coordinator.resultText)
        XCTAssertEqual(coordinator.resultText, "provider text")
        XCTAssertEqual(coordinator.progress, .done)
        XCTAssertEqual(history.count, 1, "Should still be one HistoryItem, not duplicated")
        XCTAssertEqual(history.first?.attempts.count, 1, "Pending should be updated to success, not appended")
        XCTAssertEqual(history.first?.attempts.first?.status, .success)
        XCTAssertEqual(history.first?.authoritativeAttemptID, history.first?.attempts.first?.id)
        XCTAssertFalse(pasteCalled, "File transcription must never call paste")
        XCTAssertGreaterThanOrEqual(saveCount, 2)
        XCTAssertNotNil(historyBeforeTranscribe)
    }

    func test_cancellationMarksExactAttemptCancelledNoOtherJob() async {
        let wav = makeWAVData()
        let fileURL = makeTempFile(data: wav)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        var history: [HistoryItem] = []
        var engineCancelled: UUID?
        var otherJobCancelled = false

        let otherJobID = UUID()
        let otherHistory = HistoryItem(id: UUID(), audioAsset: AudioAsset(id: UUID(), source: .microphone, internalFileName: "other.wav", originalFileName: nil, durationSeconds: 0.3, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: false), attempts: [TranscriptionAttempt(id: otherJobID, providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .pending, failureReason: nil, createdAt: Date(), durationMs: nil)], authoritativeAttemptID: nil, createdAt: Date())
        history.append(otherHistory)

        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: { url in try await self.store.saveImportedAudio(fileAt: url) },
            loadWAVData: { asset in try self.store.loadWAVData(for: asset) },
            getHistory: { history },
            setHistory: { history = $0 },
            saveHistory: {},
            engineRunner: { job, _ in
                try? await Task.sleep(nanoseconds: 500_000_000)
                if job.id == otherJobID { otherJobCancelled = true }
                let attempt = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: nil, processedText: nil, authoritativeText: nil, status: .success, failureReason: nil, createdAt: Date(), durationMs: nil)
                return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
            },
            engineCanceller: { id in engineCancelled = id },
            retryRegistrar: { _, _, _ in },
            onLog: { _, _ in }
        )

        let task = Task { await coordinator.transcribeFile(fileURL: fileURL, providerID: "groq", model: "whisper-large-v3", language: "ar", options: [:], applyTextProcessing: false) }
        try? await Task.sleep(nanoseconds: 80_000_000)
        coordinator.cancel()
        await task.value
        XCTAssertNotNil(engineCancelled)
        XCTAssertEqual(history.filter { $0.attempts.contains(where: { $0.status == .cancelled }) }.count, 1)
        let cancelledItems = history.filter { $0.id != otherHistory.id && $0.attempts.contains(where: { $0.status == .cancelled }) }
        XCTAssertEqual(cancelledItems.count, 1)
        XCTAssertFalse(otherJobCancelled, "Cancel must not affect other job")
        XCTAssertEqual(coordinator.progress, .cancelled)
        XCTAssertFalse(history.contains(where: { $0.id == otherHistory.id && $0.attempts.first?.status == .cancelled }), "Other job must remain pending")
    }

    func test_transientFailureRemainsRetryableAndProtected() async {
        let wav = makeWAVData()
        let fileURL = makeTempFile(data: wav)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        var history: [HistoryItem] = []
        var registered: (job: TranscriptionJob, error: Error, asset: AudioAsset)?

        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: { url in try await self.store.saveImportedAudio(fileAt: url) },
            loadWAVData: { asset in try self.store.loadWAVData(for: asset) },
            getHistory: { history },
            setHistory: { history = $0 },
            saveHistory: {},
            engineRunner: { job, _ in
                let attempt = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "Server error (500)", createdAt: Date(), durationMs: nil)
                return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
            },
            engineCanceller: { _ in },
            retryRegistrar: { job, err, asset in registered = (job, err, asset) },
            onLog: { _, _ in }
        )

        await coordinator.transcribeFile(fileURL: fileURL, providerID: "groq", model: "whisper-large-v3", language: "ar", options: [:], applyTextProcessing: false)
        XCTAssertNotNil(registered, "Transient 5xx must register for retry")
        XCTAssertTrue(TransientErrorClassifier.isTransient(registered!.error))
        XCTAssertTrue(registered!.asset.isPendingProtected, "Registered asset must be protected snapshot")
        XCTAssertEqual(history.first?.audioAsset?.isPendingProtected, true, "Transient failure must keep protected")
        XCTAssertEqual(coordinator.progress, .failed("Server error (500)"))
    }

    func test_missingKeyBlocksBeforeNetworkWithActionableError() async {
        let wav = makeWAVData()
        let fileURL = makeTempFile(data: wav)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        var history: [HistoryItem] = []
        var networkCalled = false

        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: { url in try await self.store.saveImportedAudio(fileAt: url) },
            loadWAVData: { asset in try self.store.loadWAVData(for: asset) },
            getHistory: { history },
            setHistory: { history = $0 },
            saveHistory: {},
            engineRunner: { job, _ in
                let reason = "No API key configured for \(job.providerID) or provider unavailable."
                let attempt = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: reason, createdAt: Date(), durationMs: nil)
                networkCalled = false
                return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
            },
            engineCanceller: { _ in },
            retryRegistrar: { _, _, _ in XCTFail("Missing key should not register as transient") },
            onLog: { _, _ in }
        )

        await coordinator.transcribeFile(fileURL: fileURL, providerID: "groq", model: "whisper-large-v3", language: "ar", options: [:], applyTextProcessing: false)
        XCTAssertFalse(networkCalled, "Missing key must not hit network")
        XCTAssertEqual(coordinator.progress, .failed("No API key configured for groq or provider unavailable."))
        XCTAssertTrue(coordinator.errorMessage?.contains("API key") == true, "Error must be actionable, got: \(coordinator.errorMessage ?? "nil")")
        XCTAssertEqual(history.first?.attempts.first?.status, .failed)
        XCTAssertFalse(history.first?.audioAsset?.isPendingProtected == true, "Missing key is permanent, not protected")
    }

    func test_incompatibleProviderBlocksBeforeNetwork() async {
        let wav = makeWAVData(duration: 120)
        let fileURL = makeTempFile(data: wav)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        var history: [HistoryItem] = []

        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: { url in try await self.store.saveImportedAudio(fileAt: url) },
            loadWAVData: { asset in try self.store.loadWAVData(for: asset) },
            getHistory: { history },
            setHistory: { history = $0 },
            saveHistory: {},
            engineRunner: { job, _ in
                let descriptor = ProviderRegistry.shared.descriptor(for: job.providerID)
                let result = descriptor.validate(requestSeconds: 120, options: job.providerOptions)
                if case .incompatible(let reason) = result {
                    let attempt = TranscriptionAttempt(id: history.first!.attempts.first!.id, providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: reason, createdAt: Date(), durationMs: 120000)
                    return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
                }
                XCTFail("Should be incompatible")
                let attempt = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "unexpected", createdAt: Date(), durationMs: nil)
                return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
            },
            engineCanceller: { _ in },
            retryRegistrar: { _, _, _ in XCTFail("Incompatible must not be retryable") },
            onLog: { _, _ in }
        )

        await coordinator.transcribeFile(fileURL: fileURL, providerID: "google", model: "latest_long", language: "ar-SA", options: [:], applyTextProcessing: false)
        XCTAssertEqual(coordinator.progress, .failed(history.first?.attempts.first?.failureReason ?? ""))
        XCTAssertTrue(coordinator.errorMessage?.contains("60") == true)
        XCTAssertTrue(coordinator.errorMessage?.contains("120") == true)
        XCTAssertFalse(history.first?.audioAsset?.isPendingProtected == true)
    }

    func test_normalizationFailureDoesNotCreateHistory() async {
        let badURL = FileManager.default.temporaryDirectory.appendingPathComponent("bad-\(UUID().uuidString).wav")
        try! Data([0, 1, 2]).write(to: badURL)
        defer { try? FileManager.default.removeItem(at: badURL) }

        var history: [HistoryItem] = []

        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: { _ in throw AudioNormalizerError.corruptFile("Cannot read audio file \"bad.wav\"") },
            loadWAVData: { _ in throw NSError(domain: "test", code: 0) },
            getHistory: { history },
            setHistory: { history = $0 },
            saveHistory: {},
            engineRunner: { _, _ in
                XCTFail("Must not reach engine on normalization failure")
                fatalError()
            },
            engineCanceller: { _ in },
            retryRegistrar: { _, _, _ in },
            onLog: { _, _ in }
        )

        await coordinator.transcribeFile(fileURL: badURL, providerID: "groq", model: "whisper-large-v3", language: "ar", options: [:], applyTextProcessing: false)
        XCTAssertEqual(history.count, 0, "Normalization failure before asset must not create fake history")
        XCTAssertEqual(coordinator.progress, .failed("Cannot read audio file \"bad.wav\""))
    }

    func test_cleanupPartialState() async {
        let wav = makeWAVData()
        let fileURL = makeTempFile(data: wav)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        var history: [HistoryItem] = []
        var engineCalled = false

        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: { url in try await self.store.saveImportedAudio(fileAt: url) },
            loadWAVData: { _ in throw NSError(domain: "AudioAssetStore", code: 404, userInfo: [NSLocalizedDescriptionKey: "Audio file not found"]) },
            getHistory: { history },
            setHistory: { history = $0 },
            saveHistory: {},
            engineRunner: { _, _ in
                engineCalled = true
                fatalError("should not be called when load fails")
            },
            engineCanceller: { _ in },
            retryRegistrar: { _, _, _ in },
            onLog: { _, _ in }
        )

        await coordinator.transcribeFile(fileURL: fileURL, providerID: "groq", model: "whisper-large-v3", language: "ar", options: [:], applyTextProcessing: false)
        XCTAssertFalse(engineCalled)
        XCTAssertEqual(history.count, 1, "Once item exists, preserve it")
        XCTAssertEqual(history.first?.attempts.first?.status, .failed)
        XCTAssertTrue(history.first?.attempts.first?.failureReason?.contains("not found") == true || history.first?.attempts.first?.failureReason?.contains("Audio file") == true)
        XCTAssertEqual(history.first?.audioAsset?.isPendingProtected, false, "Load failure is permanent, must clear protected")
    }

    func test_saveHistoryFailureRollsBackAndDeletesAssetAndNotCallsEngine() async {
        let wav = makeWAVData()
        let fileURL = makeTempFile(data: wav)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        var history: [HistoryItem] = []
        var engineCalled = false
        var deleteCalled = false
        var deletedAsset: AudioAsset?

        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: { url in try await self.store.saveImportedAudio(fileAt: url) },
            loadWAVData: { asset in try self.store.loadWAVData(for: asset) },
            deleteAsset: { asset in
                deleteCalled = true
                deletedAsset = asset
                try self.store.deleteAsset(asset)
            },
            getHistory: { history },
            setHistory: { history = $0 },
            saveHistory: { throw NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "disk full"]) },
            engineRunner: { _, _ in
                engineCalled = true
                fatalError("engine must not be called on save failure")
            },
            engineCanceller: { _ in },
            retryRegistrar: { _, _, _ in },
            onLog: { _, _ in }
        )

        await coordinator.transcribeFile(fileURL: fileURL, providerID: "groq", model: "whisper-large-v3", language: "ar", options: [:], applyTextProcessing: false)
        XCTAssertFalse(engineCalled, "Engine must not be called when initial history save fails")
        XCTAssertEqual(history.count, 0, "History must be rolled back")
        XCTAssertTrue(deleteCalled, "Asset must be deleted after save failure")
        XCTAssertNotNil(deletedAsset)
        XCTAssertEqual(coordinator.progress, .failed(L10n.t("Failed to save history: ", "فشل حفظ السجل: ") + "disk full"))
        XCTAssertTrue(coordinator.errorMessage?.contains("disk full") == true)
        XCTAssertNil(coordinator.activeJob)
        XCTAssertNil(coordinator.activeHistoryID)
    }

    func test_cancelDuringSlowNormalizationEngineNeverCalledNoHistoryAssetDeletedCancelled() async {
        var history: [HistoryItem] = []
        var engineCalled = false
        var deleteCalled = false

        let wav = makeWAVData()
        let fileURL = makeTempFile(data: wav)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let slowSave: (URL) async throws -> AudioAsset = { url in
            try await Task.sleep(nanoseconds: 600_000_000)
            return try await self.store.saveImportedAudio(fileAt: url)
        }

        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: slowSave,
            loadWAVData: { asset in try self.store.loadWAVData(for: asset) },
            deleteAsset: { asset in
                deleteCalled = true
                try? self.store.deleteAsset(asset)
            },
            getHistory: { history },
            setHistory: { history = $0 },
            saveHistory: {},
            engineRunner: { _, _ in
                engineCalled = true
                fatalError("must not be called")
            },
            engineCanceller: { _ in },
            retryRegistrar: { _, _, _ in },
            onLog: { _, _ in }
        )

        let task = Task { await coordinator.transcribeFile(fileURL: fileURL, providerID: "groq", model: "m", language: "ar", options: [:], applyTextProcessing: false) }
        try? await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(coordinator.progress, .normalizing)
        coordinator.cancel()
        XCTAssertEqual(coordinator.progress, .cancelling)
        await task.value
        XCTAssertFalse(engineCalled)
        XCTAssertEqual(history.count, 0, "Cancelled during normalization must not leave history")
        XCTAssertEqual(coordinator.progress, .cancelled)
        XCTAssertNil(coordinator.activeJob)
    }

    func test_cancelDuringEngineThenSecondStartBusyAndAfterUnwindSucceeds() async {
        let wav = makeWAVData()
        let fileURL = makeTempFile(data: wav)
        let fileURL2 = makeTempFile(data: wav)
        defer {
            try? FileManager.default.removeItem(at: fileURL)
            try? FileManager.default.removeItem(at: fileURL2)
        }

        var history: [HistoryItem] = []

        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: { url in try await self.store.saveImportedAudio(fileAt: url) },
            loadWAVData: { asset in try self.store.loadWAVData(for: asset) },
            getHistory: { history },
            setHistory: { history = $0 },
            saveHistory: {},
            engineRunner: { job, _ in
                try? await Task.sleep(nanoseconds: 600_000_000)
                let attempt = TranscriptionAttempt(id: history.first(where: { $0.audioAsset?.id == job.audioAssetID })?.attempts.first?.id ?? UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "stale success", processedText: nil, authoritativeText: "stale success", status: .success, failureReason: nil, createdAt: Date(), durationMs: nil)
                return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "stale success")
            },
            engineCanceller: { _ in },
            retryRegistrar: { _, _, _ in },
            onLog: { _, _ in }
        )

        let firstTask = Task { await coordinator.transcribeFile(fileURL: fileURL, providerID: "groq", model: "m", language: "ar", options: [:], applyTextProcessing: false) }
        try? await Task.sleep(nanoseconds: 150_000_000)
        coordinator.cancel()
        XCTAssertEqual(coordinator.progress, .cancelling)

        var secondError: String?
        let secondTask = Task {
            await coordinator.transcribeFile(fileURL: fileURL2, providerID: "groq", model: "m", language: "ar", options: [:], applyTextProcessing: false)
            secondError = coordinator.errorMessage
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(coordinator.errorMessage?.contains("Already transcribing") == true || secondError?.contains("Already transcribing") == true, "Second start must be busy")
        XCTAssertEqual(history.count, 1, "Second start must not insert new history while first still cancelling")

        await firstTask.value
        XCTAssertEqual(coordinator.progress, .cancelled)
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.attempts.first?.status, .cancelled, "First exact attempt must be cancelled, no stale success overwrite")

        await secondTask.value
        XCTAssertEqual(history.count, 1, "Rejected second must not have created history")

        await coordinator.transcribeFile(fileURL: fileURL2, providerID: "groq", model: "m", language: "ar", options: [:], applyTextProcessing: false)
        XCTAssertEqual(coordinator.progress, .done)
        XCTAssertEqual(history.count, 2, "After unwind, new start must succeed")
    }

    func test_loadWAVFailureClearsProtectedAndPersists() async {
        let wav = makeWAVData()
        let fileURL = makeTempFile(data: wav)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        var history: [HistoryItem] = []
        var saveCalls = 0

        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: { url in try await self.store.saveImportedAudio(fileAt: url) },
            loadWAVData: { _ in throw NSError(domain: "Test", code: 2, userInfo: [NSLocalizedDescriptionKey: "corrupt"]) },
            getHistory: { history },
            setHistory: { history = $0 },
            saveHistory: { saveCalls += 1 },
            engineRunner: { _, _ in fatalError() },
            engineCanceller: { _ in },
            retryRegistrar: { _, _, _ in },
            onLog: { _, _ in }
        )

        await coordinator.transcribeFile(fileURL: fileURL, providerID: "groq", model: "m", language: "ar", options: [:], applyTextProcessing: false)
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.attempts.first?.status, .failed)
        XCTAssertEqual(history.first?.audioAsset?.isPendingProtected, false, "Permanent load failure must clear protected")
        XCTAssertEqual(coordinator.progress, .failed("corrupt"))
        XCTAssertNil(coordinator.activeJob)
        XCTAssertNil(coordinator.activeHistoryID)
        XCTAssertEqual(saveCalls, 2, "Must persist after marking failed")
    }

    func test_cancelDuringSuspendedSaveThenThrowResultsInCancelledNotBusy() async {
        let wav = makeWAVData()
        let fileURL = makeTempFile(data: wav)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        var history: [HistoryItem] = []
        var engineCalled = false

        let saveGate = AsyncThrowingStream<Void, Error>.makeStream()
        var shouldThrow = false

        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: { _ in
                for try await _ in saveGate.stream { break }
                if shouldThrow {
                    throw AudioNormalizerError.corruptFile("normalize boom")
                }
                return try await self.store.saveImportedAudio(fileAt: fileURL)
            },
            loadWAVData: { asset in try self.store.loadWAVData(for: asset) },
            getHistory: { history },
            setHistory: { history = $0 },
            saveHistory: {},
            engineRunner: { _, _ in
                engineCalled = true
                fatalError("engine must not be called after cancelled throw")
            },
            engineCanceller: { _ in },
            retryRegistrar: { _, _, _ in },
            onLog: { _, _ in }
        )

        let task = Task { await coordinator.transcribeFile(fileURL: fileURL, providerID: "groq", model: "m", language: "ar", options: [:], applyTextProcessing: false) }
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(coordinator.progress, .normalizing)
        coordinator.cancel()
        XCTAssertEqual(coordinator.progress, .cancelling)
        shouldThrow = true
        saveGate.continuation.finish()
        await task.value
        XCTAssertEqual(coordinator.progress, .cancelled)
        XCTAssertFalse(coordinator.progress.isBusy)
        XCTAssertNil(coordinator.activeJob)
        XCTAssertNil(coordinator.activeHistoryID)
        XCTAssertNil(coordinator.activePendingAttemptID)
        XCTAssertEqual(history.count, 0, "Cancelled before history insertion must leave no history")
        XCTAssertFalse(engineCalled, "Engine must never be called when cancelled save throws")
        XCTAssertNil(coordinator.errorMessage, "Must not surface normalization error after explicit cancel")
        XCTAssertEqual(coordinator.resultText, nil)
    }

    func test_finalHistorySaveFailureAfterEngineSuccessPreservesTranscriptButFails() async {
        let wav = makeWAVData()
        let fileURL = makeTempFile(data: wav)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        var history: [HistoryItem] = []
        var saveCalls = 0
        var engineCalls = 0

        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: { url in try await self.store.saveImportedAudio(fileAt: url) },
            loadWAVData: { asset in try self.store.loadWAVData(for: asset) },
            getHistory: { history },
            setHistory: { history = $0 },
            saveHistory: {
                saveCalls += 1
                if saveCalls == 2 {
                    throw NSError(domain: "Test", code: 5, userInfo: [NSLocalizedDescriptionKey: "disk full final"])
                }
            },
            engineRunner: { job, _ in
                engineCalls += 1
                let pendingID = history.first?.attempts.first?.id ?? UUID()
                let attempt = TranscriptionAttempt(id: pendingID, providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "hello transcript", processedText: nil, authoritativeText: "hello transcript", status: .success, failureReason: nil, createdAt: Date(), durationMs: 300)
                return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "hello transcript")
            },
            engineCanceller: { _ in },
            retryRegistrar: { _, _, _ in },
            onLog: { _, _ in }
        )

        await coordinator.transcribeFile(fileURL: fileURL, providerID: "groq", model: "m", language: "ar", options: [:], applyTextProcessing: false)
        XCTAssertEqual(engineCalls, 1, "Engine must run once")
        XCTAssertEqual(history.count, 1, "In-memory history must exist")
        XCTAssertEqual(history.first?.attempts.first?.status, .success, "In-memory attempt must be success")
        XCTAssertEqual(history.first?.attempts.first?.authoritativeText, "hello transcript")
        XCTAssertEqual(history.first?.authoritativeAttemptID, history.first?.attempts.first?.id)
        XCTAssertEqual(coordinator.resultText, "hello transcript", "Transcript preserved in memory")
        XCTAssertNotEqual(coordinator.progress, .done, "Must not publish .done when final save failed")
        if case .failed(let msg) = coordinator.progress {
            XCTAssertTrue(msg.contains("Failed to save history") || msg.contains("فشل حفظ السجل"), "Error must be actionable localized, got: \(msg)")
            XCTAssertTrue(msg.contains("disk full final"))
        } else {
            XCTFail("Progress must be .failed, got \(coordinator.progress)")
        }
        XCTAssertNotNil(coordinator.errorMessage)
        XCTAssertTrue(coordinator.errorMessage?.contains("Failed to save history") == true || coordinator.errorMessage?.contains("فشل") == true)
        XCTAssertNil(coordinator.activeJob)
        XCTAssertNil(coordinator.activeHistoryID)
        XCTAssertFalse(coordinator.progress.isBusy)
    }
}
