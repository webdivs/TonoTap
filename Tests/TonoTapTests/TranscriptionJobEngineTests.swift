import XCTest

@testable import TonoTap

private struct MockTranscriber: TranscriptionProvider {
    var providerID: String
    var displayName: String { providerID }
    var requiresNetwork: Bool { true }
    var requiresAPIKey: Bool { true }
    var supportedLanguages: [String] { ["ar", "en"] }
    var availableModels: [String] { ["whisper-large-v3"] }
    var resultText: String
    var shouldThrow: Error?
    var callCount: Box<Int>

    final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
        callCount.value += 1
        if let err = shouldThrow { throw err }
        return TranscriptionResult(text: resultText, language: language, duration: nil, provider: providerID)
    }
}

private func makeWAVData(durationSeconds: TimeInterval) -> Data {
    let sampleRate: UInt32 = 16000
    let channels: UInt16 = 1
    let bitsPerSample: UInt16 = 16
    let bytesPerSecond = Int(sampleRate) * Int(channels) * Int(bitsPerSample) / 8
    let pcmBytes = Int(durationSeconds * Double(bytesPerSecond))
    let pcm = Data(count: pcmBytes)
    return WAVBuilder.buildWAV(pcmData: pcm, sampleRate: sampleRate, channels: channels)
}

@MainActor
final class TranscriptionJobEngineTests: XCTestCase {

    func test_jobSnapshotIsImmutableAfterSettingsChange() async {
        var currentProviderID = "groq"
        let mock = MockTranscriber(providerID: "groq", resultText: "hello", callCount: .init(0))
        var factoryCallID: String?
        let engine = TranscriptionJobEngine(
            transcriberFactory: { id, _ in
                factoryCallID = id
                return mock
            },
            textProcessor: { _, _ in nil },
            onPersist: { _, _ in },
            clipboardWriter: { _ in },
            notifier: { _ in },
            isDelayed: { false },
            durationEstimator: { _ in 1 },
            onLog: { _, _ in }
        )
        let job = TranscriptionJob(
            audioAssetID: UUID(),
            providerID: "groq",
            modelName: "whisper-large-v3",
            languageCode: "ar",
            providerOptions: [:],
            applyTextProcessing: false
        )
        currentProviderID = "openai"
        let result = await engine.run(job: job, audioData: makeWAVData(durationSeconds: 1))
        XCTAssertEqual(factoryCallID, "groq", "Engine must use job snapshot, not mutated global setting \(currentProviderID)")
        XCTAssertEqual(result.attempt.providerID, "groq")
        XCTAssertEqual(result.attempt.modelName, "whisper-large-v3")
        _ = currentProviderID
    }

    func test_engineDoesNotAutoPasteOnDelayedCompletion() async {
        let mock = MockTranscriber(providerID: "groq", resultText: "delayed text", callCount: .init(0))
        var clipboardText: String?
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in mock },
            textProcessor: { _, _ in nil },
            onPersist: { _, _ in },
            clipboardWriter: { text in clipboardText = text },
            notifier: { _ in },
            isDelayed: { true },
            durationEstimator: { _ in 1 },
            onLog: { _, _ in }
        )
        let job = TranscriptionJob(
            audioAssetID: UUID(),
            providerID: "groq",
            modelName: "whisper-large-v3",
            languageCode: "ar",
            providerOptions: [:],
            applyTextProcessing: false
        )
        let result = await engine.run(job: job, audioData: makeWAVData(durationSeconds: 1))
        XCTAssertEqual(clipboardText, "delayed text")
        XCTAssertEqual(result.authoritativeText, "delayed text")
    }

    func test_textProcessingOffPersistsProviderRaw() async {
        let mock = MockTranscriber(providerID: "groq", resultText: "provider raw", callCount: .init(0))
        var persisted: TranscriptionAttempt?
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in mock },
            textProcessor: { _, _ in
                XCTFail("Processor must not be called when applyTextProcessing is false")
                return nil
            },
            onPersist: { _, attempt in persisted = attempt },
            clipboardWriter: { _ in },
            notifier: { _ in },
            isDelayed: { false },
            durationEstimator: { _ in 1 },
            onLog: { _, _ in }
        )
        let job = TranscriptionJob(
            audioAssetID: UUID(),
            providerID: "groq",
            modelName: "whisper-large-v3",
            languageCode: "ar",
            providerOptions: [:],
            applyTextProcessing: false
        )
        let result = await engine.run(job: job, audioData: makeWAVData(durationSeconds: 1))
        XCTAssertEqual(result.attempt.rawText, "provider raw")
        XCTAssertNil(result.attempt.processedText)
        XCTAssertEqual(result.attempt.authoritativeText, "provider raw")
        XCTAssertEqual(result.authoritativeText, "provider raw")
        XCTAssertEqual(persisted?.rawText, "provider raw")
        XCTAssertNil(persisted?.processedText)
        XCTAssertEqual(persisted?.authoritativeText, "provider raw")
        XCTAssertEqual(persisted?.status, .success)
    }

    func test_textProcessingOnPreservesBothValues() async {
        let mock = MockTranscriber(providerID: "groq", resultText: "raw text", callCount: .init(0))
        var persisted: TranscriptionAttempt?
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in mock },
            textProcessor: { text, apply in
                XCTAssertTrue(apply)
                return text + " processed"
            },
            onPersist: { _, attempt in persisted = attempt },
            clipboardWriter: { _ in },
            notifier: { _ in },
            isDelayed: { false },
            durationEstimator: { _ in 1 },
            onLog: { _, _ in }
        )
        let job = TranscriptionJob(
            audioAssetID: UUID(),
            providerID: "groq",
            modelName: "whisper-large-v3",
            languageCode: "ar",
            providerOptions: [:],
            applyTextProcessing: true
        )
        let result = await engine.run(job: job, audioData: makeWAVData(durationSeconds: 1))
        XCTAssertEqual(result.attempt.rawText, "raw text")
        XCTAssertEqual(result.attempt.processedText, "raw text processed")
        XCTAssertEqual(result.attempt.authoritativeText, "raw text processed")
        XCTAssertEqual(result.authoritativeText, "raw text processed")
        XCTAssertEqual(persisted?.rawText, "raw text")
        XCTAssertEqual(persisted?.processedText, "raw text processed")
    }

    func test_failedValidationDoesNotHitNetwork() async {
        let mock = MockTranscriber(providerID: "google", resultText: "should not be called", callCount: .init(0))
        var persisted: TranscriptionAttempt?
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in mock },
            textProcessor: { _, _ in nil },
            onPersist: { _, attempt in persisted = attempt },
            clipboardWriter: { _ in },
            notifier: { _ in },
            isDelayed: { false },
            durationEstimator: { _ in 61 },
            onLog: { _, _ in }
        )
        let job = TranscriptionJob(
            audioAssetID: UUID(),
            providerID: "google",
            modelName: "latest_long",
            languageCode: "ar-SA",
            providerOptions: [:],
            applyTextProcessing: false
        )
        let result = await engine.run(job: job, audioData: makeWAVData(durationSeconds: 61))
        XCTAssertEqual(mock.callCount.value, 0, "Provider must not be called when validation fails")
        XCTAssertEqual(result.attempt.status, .failed)
        XCTAssertNotNil(result.attempt.failureReason)
        XCTAssertTrue(result.attempt.failureReason!.contains("60") || result.attempt.failureReason!.contains("supports up to"))
        XCTAssertEqual(persisted?.status, .failed)
    }

    func test_cancellationPersistsCancelledAttempt() async {
        let mock = MockTranscriber(providerID: "groq", resultText: "hello", callCount: .init(0))
        var persisted: TranscriptionAttempt?
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in mock },
            textProcessor: { _, _ in nil },
            onPersist: { _, attempt in persisted = attempt },
            clipboardWriter: { _ in },
            notifier: { _ in },
            isDelayed: { false },
            durationEstimator: { _ in 1 },
            onLog: { _, _ in }
        )
        let jobID = UUID()
        let job = TranscriptionJob(
            id: jobID,
            audioAssetID: UUID(),
            providerID: "groq",
            modelName: "whisper-large-v3",
            languageCode: "ar",
            providerOptions: [:],
            applyTextProcessing: false
        )
        engine.cancel(jobID: jobID)
        let result = await engine.run(job: job, audioData: makeWAVData(durationSeconds: 1))
        XCTAssertEqual(result.attempt.status, .cancelled)
        XCTAssertEqual(persisted?.status, .cancelled)
        XCTAssertEqual(mock.callCount.value, 0, "Cancelled job must not hit network")
        XCTAssertEqual(engine.pendingCancelledCountForTesting, 0, "Cancelled set must be cleaned after run")
    }

    func test_delayedSuccessCopiesButNeverPastesForBackground() async {
        let mock = MockTranscriber(providerID: "groq", resultText: "bg text", callCount: .init(0))
        var clipboardCalls: [String] = []
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in mock },
            textProcessor: { _, _ in nil },
            onPersist: { _, _ in },
            clipboardWriter: { text in clipboardCalls.append(text) },
            notifier: { _ in },
            isDelayed: { true },
            durationEstimator: { _ in 1 },
            onLog: { _, _ in }
        )
        let job = TranscriptionJob(
            audioAssetID: UUID(),
            providerID: "groq",
            modelName: "whisper-large-v3",
            languageCode: "ar",
            providerOptions: [:],
            applyTextProcessing: false
        )
        let result = await engine.run(job: job, audioData: makeWAVData(durationSeconds: 1))
        XCTAssertEqual(clipboardCalls, ["bg text"])
        XCTAssertEqual(result.authoritativeText, "bg text")
    }

    func test_immediateSuccessDoesNotAutoCopyWhenNotDelayed() async {
        let mock = MockTranscriber(providerID: "groq", resultText: "immediate", callCount: .init(0))
        var clipboardCalls: [String] = []
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in mock },
            textProcessor: { _, _ in nil },
            onPersist: { _, _ in },
            clipboardWriter: { text in clipboardCalls.append(text) },
            notifier: { _ in },
            isDelayed: { false },
            durationEstimator: { _ in 1 },
            onLog: { _, _ in }
        )
        let job = TranscriptionJob(
            audioAssetID: UUID(),
            providerID: "groq",
            modelName: "whisper-large-v3",
            languageCode: "ar",
            providerOptions: [:],
            applyTextProcessing: false
        )
        _ = await engine.run(job: job, audioData: makeWAVData(durationSeconds: 1))
        XCTAssertTrue(clipboardCalls.isEmpty, "Immediate completion must not auto-copy; AppState/pipeline handles it")
    }

    func test_persistenceCorrelatesStrictlyOutOfOrder() async {
        let assetA = UUID()
        let assetB = UUID()
        var history: [HistoryItem] = [
            HistoryItem(id: UUID(), audioAsset: AudioAsset(id: assetA, source: .microphone, internalFileName: "a.wav", originalFileName: nil, durationSeconds: 1, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: true), attempts: [], authoritativeAttemptID: nil, createdAt: Date()),
            HistoryItem(id: UUID(), audioAsset: AudioAsset(id: assetB, source: .microphone, internalFileName: "b.wav", originalFileName: nil, durationSeconds: 1, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: true), attempts: [], authoritativeAttemptID: nil, createdAt: Date()),
        ]
        let mockA = MockTranscriber(providerID: "groq", resultText: "text A", callCount: .init(0))
        let mockB = MockTranscriber(providerID: "groq", resultText: "text B", callCount: .init(0))
        func makeEngine(for text: String, assetID: UUID) -> TranscriptionJobEngine {
            TranscriptionJobEngine(
                transcriberFactory: { _, _ in text == "text A" ? mockA : mockB },
                textProcessor: { _, _ in nil },
                onPersist: { job, attempt in
                    guard let idx = history.firstIndex(where: { $0.audioAsset?.id == job.audioAssetID }) else {
                        XCTFail("No matching HistoryItem for \(job.audioAssetID)")
                        return
                    }
                    history[idx].attempts.append(attempt)
                },
                clipboardWriter: { _ in },
                notifier: { _ in },
                isDelayed: { false },
                durationEstimator: { _ in 1 },
                onLog: { _, _ in }
            )
        }
        let jobA = TranscriptionJob(audioAssetID: assetA, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let jobB = TranscriptionJob(audioAssetID: assetB, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let engineB = makeEngine(for: "text B", assetID: assetB)
        let engineA = makeEngine(for: "text A", assetID: assetA)
        _ = await engineB.run(job: jobB, audioData: makeWAVData(durationSeconds: 1))
        _ = await engineA.run(job: jobA, audioData: makeWAVData(durationSeconds: 1))
        XCTAssertEqual(history.first(where: { $0.audioAsset?.id == assetA })?.attempts.first?.authoritativeText, "text A")
        XCTAssertEqual(history.first(where: { $0.audioAsset?.id == assetB })?.attempts.first?.authoritativeText, "text B")
        XCTAssertFalse(history.contains(where: { $0.attempts.count > 1 }), "Attempts must not spill to unrelated item")
    }

    func test_pendingProtectionSuccessClearsAndFailureKeeps() async {
        let assetID = UUID()
        var history = [HistoryItem(id: UUID(), audioAsset: AudioAsset(id: assetID, source: .microphone, internalFileName: "mic.wav", originalFileName: nil, durationSeconds: 1, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: true), attempts: [], authoritativeAttemptID: nil, createdAt: Date())]
        let successEngine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in MockTranscriber(providerID: "groq", resultText: "ok", callCount: .init(0)) },
            textProcessor: { _, _ in nil },
            onPersist: { job, attempt in
                guard let idx = history.firstIndex(where: { $0.audioAsset?.id == job.audioAssetID }) else { return }
                var item = history[idx]
                if var asset = item.audioAsset {
                    if attempt.status == .success || attempt.status == .cancelled { asset.isPendingProtected = false } else if attempt.status == .failed { asset.isPendingProtected = true }
                    item.audioAsset = asset
                }
                item.attempts.append(attempt)
                history[idx] = item
            },
            clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false }, durationEstimator: { _ in 1 }, onLog: { _, _ in }
        )
        let job = TranscriptionJob(audioAssetID: assetID, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        _ = await successEngine.run(job: job, audioData: makeWAVData(durationSeconds: 1))
        XCTAssertEqual(history.first?.audioAsset?.isPendingProtected, false, "Success must clear protection")

        var history2 = [HistoryItem(id: UUID(), audioAsset: AudioAsset(id: assetID, source: .microphone, internalFileName: "mic2.wav", originalFileName: nil, durationSeconds: 1, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: true), attempts: [], authoritativeAttemptID: nil, createdAt: Date())]
        struct FailError: LocalizedError { var errorDescription: String? { "network timeout" } }
        let failEngine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in MockTranscriber(providerID: "groq", resultText: "", shouldThrow: FailError(), callCount: .init(0)) },
            textProcessor: { _, _ in nil },
            onPersist: { job, attempt in
                guard let idx = history2.firstIndex(where: { $0.audioAsset?.id == job.audioAssetID }) else { return }
                var item = history2[idx]
                if var asset = item.audioAsset {
                    if attempt.status == .success || attempt.status == .cancelled { asset.isPendingProtected = false } else if attempt.status == .failed { asset.isPendingProtected = true }
                    item.audioAsset = asset
                }
                item.attempts.append(attempt)
                history2[idx] = item
            },
            clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false }, durationEstimator: { _ in 1 }, onLog: { _, _ in }
        )
        let job2 = TranscriptionJob(audioAssetID: assetID, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        _ = await failEngine.run(job: job2, audioData: makeWAVData(durationSeconds: 1))
        XCTAssertEqual(history2.first?.audioAsset?.isPendingProtected, true, "Ordinary provider failure must keep protected")
    }

    func test_defaultDurationEstimatorHandlesUnalignedData() {
        let wav = makeWAVData(durationSeconds: 2)
        let baseDuration = TranscriptionJobEngine.defaultDurationEstimator(data: wav)
        XCTAssertEqual(baseDuration, 2.0, accuracy: 0.02)
        var unaligned = Data([0xFF])
        unaligned.append(wav)
        let slice = unaligned.dropFirst(1)
        let sliceData = Data(slice)
        let sliceDuration = TranscriptionJobEngine.defaultDurationEstimator(data: sliceData)
        XCTAssertEqual(sliceDuration, 2.0, accuracy: 0.02, "Unaligned slice must still parse correctly without trapping")
        let garbage = Data([0x00, 0x01, 0x02, 0x03, 0x04])
        let fallback = TranscriptionJobEngine.defaultDurationEstimator(data: garbage)
        XCTAssertGreaterThanOrEqual(fallback, 0)
    }

    func test_processingFailureEmitsWarningAndPreservesRaw() async {
        let mock = MockTranscriber(providerID: "groq", resultText: "raw text", callCount: .init(0))
        var persisted: TranscriptionAttempt?
        var logMessages: [(String, LogEntry.Level)] = []
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in mock },
            textProcessor: { _, _ in throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "LLM down"]) },
            onPersist: { _, attempt in persisted = attempt },
            clipboardWriter: { _ in },
            notifier: { _ in },
            isDelayed: { false },
            durationEstimator: { _ in 1 },
            onLog: { msg, level in logMessages.append((msg, level)) }
        )
        let job = TranscriptionJob(audioAssetID: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: true)
        let result = await engine.run(job: job, audioData: makeWAVData(durationSeconds: 1))
        XCTAssertEqual(result.attempt.rawText, "raw text")
        XCTAssertNil(result.attempt.processedText)
        XCTAssertEqual(result.attempt.authoritativeText, "raw text")
        XCTAssertEqual(result.authoritativeText, "raw text")
        XCTAssertEqual(persisted?.rawText, "raw text")
        XCTAssertTrue(logMessages.contains(where: { $0.1 == .warn && $0.0.lowercased().contains("post-processing") }), "Processing failure must emit warn log")
    }

    func test_cancelledJobsRemovedAfterRun() async {
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in MockTranscriber(providerID: "groq", resultText: "x", callCount: .init(0)) },
            textProcessor: { _, _ in nil },
            onPersist: { _, _ in },
            clipboardWriter: { _ in },
            notifier: { _ in },
            isDelayed: { false },
            durationEstimator: { _ in 1 },
            onLog: { _, _ in }
        )
        let jobID = UUID()
        let job = TranscriptionJob(id: jobID, audioAssetID: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        engine.cancel(jobID: jobID)
        XCTAssertEqual(engine.pendingCancelledCountForTesting, 1)
        _ = await engine.run(job: job, audioData: makeWAVData(durationSeconds: 1))
        XCTAssertEqual(engine.pendingCancelledCountForTesting, 0, "Cancelled set must be cleaned after run")
        let job2 = TranscriptionJob(id: jobID, audioAssetID: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let result2 = await engine.run(job: job2, audioData: makeWAVData(durationSeconds: 1))
        XCTAssertEqual(result2.attempt.status, .success, "Reused ID must not be poisoned after cleanup")
    }

    func test_appStateIsDelayedHelper() {
        XCTAssertFalse(AppState.isDelayed(for: .recording, forceDelayed: false), "Recording + force false => not delayed")
        XCTAssertTrue(AppState.isDelayed(for: .recording, forceDelayed: true), "Recording + force true => delayed")
        XCTAssertTrue(AppState.isDelayed(for: .idle, forceDelayed: false), "Idle + force false => delayed")
        XCTAssertTrue(AppState.isDelayed(for: .idle, forceDelayed: true), "Idle + force true => delayed")
        XCTAssertFalse(AppState.isDelayed(for: nil, forceDelayed: false), "Nil pipeline + force false => not delayed")
        XCTAssertTrue(AppState.isDelayed(for: nil, forceDelayed: true), "Nil pipeline + force true => delayed")
        XCTAssertFalse(AppState.isDelayed(for: .processing, forceDelayed: false))
        XCTAssertTrue(AppState.isDelayed(for: .processing, forceDelayed: true))
    }

    func test_retryEngineIsAlwaysDelayedEvenWhenPipelineRecording() async {
        XCTAssertFalse(AppState.isDelayed(for: .recording, forceDelayed: false), "Normal engine during recording must not be delayed")
        XCTAssertTrue(AppState.isDelayed(for: .recording, forceDelayed: true), "Retry engine must be delayed even when pipeline is recording")

        let mock = MockTranscriber(providerID: "groq", resultText: "retry delayed text", callCount: .init(0))
        var clipboardCalls: [String] = []
        var notifierCalls = 0
        let retryEngine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in mock },
            textProcessor: { _, _ in nil },
            onPersist: { _, _ in },
            clipboardWriter: { text in clipboardCalls.append(text) },
            notifier: { _ in notifierCalls += 1 },
            isDelayed: { AppState.isDelayed(for: .recording, forceDelayed: true) },
            durationEstimator: { _ in 1 },
            onLog: { _, _ in }
        )
        let job = TranscriptionJob(audioAssetID: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let result = await retryEngine.run(job: job, audioData: makeWAVData(durationSeconds: 1))
        XCTAssertEqual(clipboardCalls, ["retry delayed text"])
        XCTAssertEqual(notifierCalls, 1)
        XCTAssertEqual(result.authoritativeText, "retry delayed text")
    }
}
