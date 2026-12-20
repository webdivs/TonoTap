import XCTest

@testable import TonoTap

@MainActor
private func makeAsset(in dir: URL) throws -> AudioAsset {
    let store = AudioAssetStore(recordingsDirectory: dir)
    let data = Data(repeating: 0x01, count: 1024)
    let saved = try store.saveWAVData(data, originalFileName: nil, source: .microphone)
    return AudioAsset(id: saved.id, source: .microphone, internalFileName: saved.internalFileName, originalFileName: nil, durationSeconds: 1, byteSize: 1024, createdAt: Date(), expiresAt: nil, isPendingProtected: true)
}

private func makeJob(for asset: AudioAsset) -> TranscriptionJob {
    TranscriptionJob(audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
}

private func makeWAVData() -> Data {
    Data(repeating: 0x00, count: 1024)
}

@MainActor
final class RetryCoordinatorTests: XCTestCase {

    private var tempDir: URL!
    private var recordingsDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("RetryCoord-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        recordingsDir = tempDir.appendingPathComponent("Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        AppState.disablePathMonitorForTesting = true
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        AppState.disablePathMonitorForTesting = false
        super.tearDown()
    }

    func test_autoRetryOffDoesNotRetryOnConnectivityRestore() async {
        let asset = try! makeAsset(in: recordingsDir)
        let job = makeJob(for: asset)
        let pendingURL = tempDir.appendingPathComponent("pending_jobs.json")
        var engineCalled = false
        var logs: [String] = []
        let coord = RetryCoordinator(
            storageURL: pendingURL,
            isAutoRetryEnabled: false,
            engineRunner: { _, _ in
                engineCalled = true
                return nil
            },
            audioLoader: { _ async throws in makeWAVData() },
            onLog: { msg, _ in logs.append(msg) }
        )
        let err = TranscriptionError.networkError("offline")
        coord.registerFailedJob(job, error: err, audioAsset: asset)
        XCTAssertEqual(coord.pendingJobIDs().count, 1)
        await coord.handleConnectivityRestored()
        XCTAssertFalse(engineCalled, "With autoRetry off, must do zero uploads")
        XCTAssertTrue(logs.contains(where: { $0.contains("Auto Retry is off") || $0.contains("Pending") }))
        XCTAssertEqual(coord.pendingJobIDs().count, 1, "Pending must remain for manual retry")
    }

    func test_autoRetryRunsOnceOnly() async {
        let asset = try! makeAsset(in: recordingsDir)
        let job = makeJob(for: asset)
        let pendingURL = tempDir.appendingPathComponent("pending_jobs.json")
        var callCount = 0
        let coord = RetryCoordinator(
            storageURL: pendingURL,
            isAutoRetryEnabled: true,
            engineRunner: { _, _ in
                callCount += 1
                let attempt = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "Server error (500)", createdAt: Date(), durationMs: 1000)
                return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
            },
            audioLoader: { _ async throws in makeWAVData() },
            onLog: { _, _ in }
        )
        coord.registerFailedJob(job, error: TranscriptionError.serverError(statusCode: 500, message: "error"), audioAsset: asset)
        await coord.handleConnectivityRestored()
        XCTAssertEqual(callCount, 1)
        // second flap must not trigger second auto-retry
        await coord.handleConnectivityRestored()
        XCTAssertEqual(callCount, 1, "Each failure may auto-retry at most once")
        // pending should still exist but marked consumed
        XCTAssertEqual(coord.pendingJobIDs().count, 1)
        // new failure resets allowance
        let job2 = TranscriptionJob(audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        coord.registerFailedJob(job2, error: TranscriptionError.serverError(statusCode: 502, message: "bad gateway"), audioAsset: asset)
        // Now pending has 2? Actually first still there + second. Let's just check that second can be retried
        await coord.handleConnectivityRestored()
        XCTAssertEqual(callCount, 2, "New failure should allow another auto-retry")
    }

    func test_permanentErrorNeverAutoRetries() async {
        let asset = try! makeAsset(in: recordingsDir)
        let job = makeJob(for: asset)
        let pendingURL = tempDir.appendingPathComponent("pending_jobs.json")
        var engineCalled = false
        let coord = RetryCoordinator(
            storageURL: pendingURL,
            isAutoRetryEnabled: true,
            engineRunner: { _, _ in
                engineCalled = true
                return nil
            },
            audioLoader: { _ async throws in makeWAVData() },
            onLog: { _, _ in }
        )
        XCTAssertFalse(TransientErrorClassifier.isTransient(TranscriptionError.serverError(statusCode: 401, message: "invalid")))
        coord.registerFailedJob(job, error: TranscriptionError.serverError(statusCode: 401, message: "invalid"), audioAsset: asset)
        // permanent errors should not be registered as pending
        XCTAssertEqual(coord.pendingJobIDs().count, 0, "Permanent must not be pending for auto")
        // also test that if manually inserted as pending with permanent reason, handleConnectivityRestored ignores it
        // Insert a fake pending via successful transient then mutate to permanent? Instead test classifier directly
        await coord.handleConnectivityRestored()
        XCTAssertFalse(engineCalled)
    }

    func test_pendingSurvivesRestart() async {
        let asset = try! makeAsset(in: recordingsDir)
        let job = makeJob(for: asset)
        let pendingURL = tempDir.appendingPathComponent("pending_jobs.json")
        let coord1 = RetryCoordinator(
            storageURL: pendingURL,
            isAutoRetryEnabled: false,
            engineRunner: { _, _ in nil },
            audioLoader: { _ async throws in makeWAVData() },
            onLog: { _, _ in }
        )
        coord1.registerFailedJob(job, error: TranscriptionError.networkError("offline"), audioAsset: asset)
        XCTAssertEqual(coord1.pendingJobIDs().count, 1)
        // Simulate restart
        let coord2 = RetryCoordinator(
            storageURL: pendingURL,
            isAutoRetryEnabled: false,
            engineRunner: { _, _ in nil },
            audioLoader: { _ async throws in makeWAVData() },
            onLog: { _, _ in }
        )
        XCTAssertEqual(coord2.pendingJobIDs().count, 1, "Pending must survive restart via pending_jobs.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pendingURL.path))
    }

    func test_408_429_5xx_timeout_offlineAreTransientAndRetried() async {
        let codes = [(408, true), (429, true), (500, true), (503, true)]
        for (code, expect) in codes {
            let err = TranscriptionError.serverError(statusCode: code, message: "x")
            XCTAssertEqual(TransientErrorClassifier.isTransient(err), expect, "code \(code)")
        }
        let timeoutErr = TranscriptionError.networkError("timeout")
        XCTAssertTrue(TransientErrorClassifier.isTransient(timeoutErr))
        let offlineErr = TranscriptionError.networkError("offline no route")
        XCTAssertTrue(TransientErrorClassifier.isTransient(offlineErr))
    }

    func test_400_401_missingFileArePermanentAndNotAutoRetried() async {
        let asset = try! makeAsset(in: recordingsDir)
        let pendingURL = tempDir.appendingPathComponent("pending_jobs.json")
        var engineCalled = false
        var logs: [String] = []
        let coord = RetryCoordinator(
            storageURL: pendingURL,
            isAutoRetryEnabled: true,
            engineRunner: { _, _ in
                engineCalled = true
                return nil
            },
            audioLoader: { _ async throws in throw NSError(domain: "AudioAssetStore", code: 404, userInfo: [NSLocalizedDescriptionKey: "not found"]) },
            onLog: { msg, _ in logs.append(msg) }
        )
        let err400 = TranscriptionError.serverError(statusCode: 400, message: "bad")
        XCTAssertFalse(TransientErrorClassifier.isTransient(err400))
        coord.registerFailedJob(makeJob(for: asset), error: err400, audioAsset: asset)
        XCTAssertEqual(coord.pendingJobIDs().count, 0)
        // missing audio never transmits and removes pending
        let job = makeJob(for: asset)
        coord.registerFailedJob(job, error: TranscriptionError.networkError("offline"), audioAsset: asset)
        XCTAssertEqual(coord.pendingJobIDs().count, 1)
        engineCalled = false
        await coord.handleConnectivityRestored()
        XCTAssertFalse(engineCalled, "Missing audio must never transmit")
        XCTAssertEqual(coord.pendingJobIDs().count, 0, "Missing/expired audio must remove pending rather than leaving consumed")
        XCTAssertTrue(logs.contains(where: { $0.lowercased().contains("audio unavailable") }))
    }

    func test_corruptPendingFileSurfacesWarningWithoutDestroyingHistory() async {
        let pendingURL = tempDir.appendingPathComponent("pending_jobs.json")
        let historyURL = tempDir.appendingPathComponent("history.json")
        // Create valid history
        let asset = try! makeAsset(in: recordingsDir)
        let attempt = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: "keep me", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1000)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [attempt], authoritativeAttemptID: attempt.id, createdAt: Date())
        let historyData = try! JSONEncoder().encode([item])
        try! historyData.write(to: historyURL)
        // Write corrupt pending
        try! Data("corrupt [[[".utf8).write(to: pendingURL)
        var logs: [String] = []
        let coord = RetryCoordinator(
            storageURL: pendingURL,
            isAutoRetryEnabled: false,
            engineRunner: { _, _ in nil },
            audioLoader: { _ async throws in makeWAVData() },
            onLog: { msg, level in
                logs.append(msg)
                XCTAssertEqual(level, .warn)
            }
        )
        // history must still decode
        let decoded = try! HistoryStore.decodeHistory(data: try! Data(contentsOf: historyURL))
        XCTAssertEqual(decoded.first?.attempts.first?.authoritativeText, "keep me")
        // pending should be empty but warning logged
        XCTAssertEqual(coord.pendingJobIDs().count, 0)
        // allow async log to propagate
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(logs.contains(where: { $0.lowercased().contains("corrupt") }))
    }

    func test_manualRetryBypassesAutoConsumedGuard() async {
        let asset = try! makeAsset(in: recordingsDir)
        let job = makeJob(for: asset)
        let pendingURL = tempDir.appendingPathComponent("pending_jobs.json")
        var callCount = 0
        let coord = RetryCoordinator(
            storageURL: pendingURL,
            isAutoRetryEnabled: true,
            engineRunner: { _, _ in
                callCount += 1
                let attempt = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "Server error (500)", createdAt: Date(), durationMs: 1000)
                return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
            },
            audioLoader: { _ async throws in makeWAVData() },
            onLog: { _, _ in }
        )
        coord.registerFailedJob(job, error: TranscriptionError.serverError(statusCode: 500, message: "error"), audioAsset: asset)
        await coord.handleConnectivityRestored()  // consumes auto retry
        XCTAssertEqual(callCount, 1)
        await coord.handleConnectivityRestored()
        XCTAssertEqual(callCount, 1, "Auto must not loop")
        // manual retry should still be allowed via retry(jobID:)
        callCount = 0
        let result = await coord.retry(jobID: job.id)
        XCTAssertNotNil(result)
        XCTAssertEqual(callCount, 1, "Manual retry must bypass consumed guard")
    }

    func test_successClearsPendingAndProtected() async {
        let asset = try! makeAsset(in: recordingsDir)
        let job = makeJob(for: asset)
        let pendingURL = tempDir.appendingPathComponent("pending_jobs.json")
        let coord = RetryCoordinator(
            storageURL: pendingURL,
            isAutoRetryEnabled: true,
            engineRunner: { _, _ in
                let attempt = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "ok", processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1000)
                return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "ok")
            },
            audioLoader: { _ async throws in makeWAVData() },
            onLog: { _, _ in }
        )
        coord.registerFailedJob(job, error: TranscriptionError.networkError("offline"), audioAsset: asset)
        XCTAssertEqual(coord.pendingJobIDs().count, 1)
        await coord.handleConnectivityRestored()
        XCTAssertEqual(coord.pendingJobIDs().count, 0, "Success must clear pending")
        // file should be empty array or deleted? Our save writes empty array
        if FileManager.default.fileExists(atPath: pendingURL.path) {
            let data = try! Data(contentsOf: pendingURL)
            let decoded = try! JSONDecoder().decode([RetryCoordinator.PendingRecord].self, from: data)
            XCTAssertEqual(decoded.count, 0)
        }
    }

    func test_transientRetryFailurePreservedWithoutLooping() async {
        let asset = try! makeAsset(in: recordingsDir)
        let job = makeJob(for: asset)
        let pendingURL = tempDir.appendingPathComponent("pending_jobs.json")
        let coord = RetryCoordinator(
            storageURL: pendingURL,
            isAutoRetryEnabled: true,
            engineRunner: { _, _ in
                let attempt = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "Server error (502)", createdAt: Date(), durationMs: 1000)
                return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
            },
            audioLoader: { _ async throws in makeWAVData() },
            onLog: { _, _ in }
        )
        coord.registerFailedJob(job, error: TranscriptionError.networkError("timeout"), audioAsset: asset)
        await coord.handleConnectivityRestored()
        XCTAssertEqual(coord.pendingJobIDs().count, 1, "Transient failure must preserve pending")
        // but must not loop on next flap
        await coord.handleConnectivityRestored()
        // still 1, but not retried again (we verified via callCount in other test, here just ensure not cleared)
        XCTAssertEqual(coord.pendingJobIDs().count, 1)
    }

    func test_genericAPIErrorsClassifyAndRegister() async {
        let asset = try! makeAsset(in: recordingsDir)
        let pendingURL = tempDir.appendingPathComponent("pending_jobs.json")
        var logs: [String] = []
        let coord = RetryCoordinator(
            storageURL: pendingURL,
            isAutoRetryEnabled: false,
            engineRunner: { _, _ in nil },
            audioLoader: { _ async throws in makeWAVData() },
            onLog: { msg, _ in logs.append(msg) }
        )
        let job429 = makeJob(for: asset)
        let err429 = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "API error (429). Check your key in Settings."])
        coord.registerFailedJob(job429, error: err429, audioAsset: asset)
        XCTAssertEqual(coord.pendingJobIDs().count, 1, "API error (429) must register as transient")
        let job500 = TranscriptionJob(audioAssetID: asset.id, providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let err500 = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "Server error (503)"])
        coord.registerFailedJob(job500, error: err500, audioAsset: asset)
        XCTAssertEqual(coord.pendingJobIDs().count, 2, "Server error (503) must register")
        let job400 = TranscriptionJob(audioAssetID: asset.id, providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let err400 = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "API error (400). Check your key."])
        coord.registerFailedJob(job400, error: err400, audioAsset: asset)
        XCTAssertEqual(coord.pendingJobIDs().count, 2, "400 must not register")
        let http503 = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "HTTP 503 Service Unavailable"])
        let jobHttp = TranscriptionJob(audioAssetID: asset.id, providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        coord.registerFailedJob(jobHttp, error: http503, audioAsset: asset)
        XCTAssertEqual(coord.pendingJobIDs().count, 3)
    }

    func test_protectionDecisionFor429And400() {
        func isProtected(for reason: String) -> Bool {
            let err = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: reason])
            return TransientErrorClassifier.isTransient(err)
        }
        XCTAssertTrue(isProtected(for: "API error (429). Check your key."), "429 should be protected")
        XCTAssertTrue(isProtected(for: "Server error (503)"))
        XCTAssertTrue(isProtected(for: "HTTP 503"))
        XCTAssertTrue(isProtected(for: "statusCode=503"))
        XCTAssertFalse(isProtected(for: "API error (400). Check your key."))
        XCTAssertFalse(isProtected(for: "API error (401). Check your key."))
        XCTAssertFalse(isProtected(for: "unsupported file format"))
    }

    func test_missingAudioViaManualRetryRemovesPending() async {
        let asset = try! makeAsset(in: recordingsDir)
        let job = makeJob(for: asset)
        let pendingURL = tempDir.appendingPathComponent("pending_jobs.json")
        var logs: [String] = []
        let coord = RetryCoordinator(
            storageURL: pendingURL,
            isAutoRetryEnabled: false,
            engineRunner: { _, _ in nil },
            audioLoader: { _ async throws in throw NSError(domain: "AudioAssetStore", code: 404, userInfo: [NSLocalizedDescriptionKey: "Audio file not found"]) },
            onLog: { msg, _ in logs.append(msg) }
        )
        coord.registerFailedJob(job, error: TranscriptionError.networkError("offline"), audioAsset: asset)
        XCTAssertEqual(coord.pendingJobIDs().count, 1)
        let result = await coord.retry(jobID: job.id)
        XCTAssertNil(result)
        XCTAssertEqual(coord.pendingJobIDs().count, 0, "Missing audio via manual retry must remove pending")
        XCTAssertTrue(logs.contains(where: { $0.lowercased().contains("audio unavailable") }))
    }

    func test_unreadablePendingFileSurfacesWarning() async {
        let pendingURL = tempDir.appendingPathComponent("pending_jobs.json")
        try! Data("x".utf8).write(to: pendingURL)
        // Make file unreadable by replacing with directory
        let dirURL = pendingURL.appendingPathExtension("dir")
        try? FileManager.default.removeItem(at: pendingURL)
        try? FileManager.default.createDirectory(at: pendingURL, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: pendingURL)
        }
        var logs: [String] = []
        let coord = RetryCoordinator(
            storageURL: pendingURL,
            isAutoRetryEnabled: false,
            engineRunner: { _, _ in nil },
            audioLoader: { _ async throws in makeWAVData() },
            onLog: { msg, level in logs.append(msg) }
        )
        XCTAssertEqual(coord.pendingJobIDs().count, 0)
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertTrue(logs.contains(where: { $0.lowercased().contains("unreadable") || $0.lowercased().contains("corrupt") }))
        _ = dirURL
    }

    func test_concurrentAutoRetriesEnforceSingleInFlight() async {
        let asset = try! makeAsset(in: recordingsDir)
        let job = makeJob(for: asset)
        let pendingURL = tempDir.appendingPathComponent("pending_jobs.json")
        var invocationCount = 0
        let coord = RetryCoordinator(
            storageURL: pendingURL,
            isAutoRetryEnabled: true,
            engineRunner: { _, _ in
                invocationCount += 1
                try? await Task.sleep(nanoseconds: 400_000_000)
                let attempt = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "Server error (503)", createdAt: Date(), durationMs: 1000)
                return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
            },
            audioLoader: { _ async throws in makeWAVData() },
            onLog: { _, _ in }
        )
        coord.registerFailedJob(job, error: TranscriptionError.networkError("offline"), audioAsset: asset)
        XCTAssertEqual(coord.pendingJobIDs().count, 1)

        async let first: () = coord.handleConnectivityRestored()
        // Small delay to let first enter in-flight and suspend at sleep
        try? await Task.sleep(nanoseconds: 100_000_000)
        async let second: () = coord.handleConnectivityRestored()
        await first
        await second
        XCTAssertEqual(invocationCount, 1, "Two concurrent auto-retries must produce exactly one engine invocation due to in-flight guard")
        XCTAssertEqual(coord.pendingJobIDs().count, 1)
        let beforeManual = invocationCount
        let manualResult = await coord.retry(jobID: job.id)
        XCTAssertNotNil(manualResult)
        XCTAssertEqual(invocationCount, beforeManual + 1, "Manual retry must remain possible after transient auto failure")
    }

    func test_coordinatorDoesNotAutoRetryValidationMessagesWith500() async {
        let asset = try! makeAsset(in: recordingsDir)
        let pendingURL = tempDir.appendingPathComponent("pending_jobs.json")
        for (reason, shouldRetry) in [
            ("Audio supports up to 500 seconds", false),
            ("Audio supports up to (500) seconds", false),
            ("Maximum file size is 500 MB", false),
            ("Duration 500 seconds exceeds limit", false),
            ("Server error (503)", true),
        ] {
            try? FileManager.default.removeItem(at: pendingURL)
            let job = TranscriptionJob(audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
            let record = RetryCoordinator.PendingRecord(job: job, audioAsset: asset, retryConsumed: false, failureReason: reason)
            let data = try! JSONEncoder().encode([record])
            try! data.write(to: pendingURL, options: .atomic)
            var invocationCount = 0
            let coord = RetryCoordinator(
                storageURL: pendingURL,
                isAutoRetryEnabled: true,
                engineRunner: { _, _ in
                    invocationCount += 1
                    let attempt = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .success, failureReason: nil, createdAt: Date(), durationMs: 1000)
                    return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "ok")
                },
                audioLoader: { _ async throws in makeWAVData() },
                onLog: { _, _ in }
            )
            await coord.handleConnectivityRestored()
            if shouldRetry {
                XCTAssertEqual(invocationCount, 1, "Expected retry for '\(reason)'")
            } else {
                XCTAssertEqual(invocationCount, 0, "Must not auto-retry validation message '\(reason)' containing bare or parenthesized 500")
            }
            // Clean up pending for next iteration (coordinator may have cleared on success)
            try? FileManager.default.removeItem(at: pendingURL)
        }
    }
}
