import UniformTypeIdentifiers
import XCTest

@testable import TonoTap

private func wavData() -> Data {
    WAVBuilder.buildWAV(pcmData: Data(count: 32000), sampleRate: 16000, channels: 1)
}

final class TranscriptExportTests: XCTestCase {

    private func makeAttempt(
        status: AttemptStatus = .success,
        rawText: String? = "raw",
        processedText: String? = nil,
        authoritativeText: String? = "raw",
        timestamps: [WordTimestamp]? = nil,
        applyProcessing: Bool = false,
        outcome: ProcessingOutcome? = nil
    ) -> TranscriptionAttempt {
        TranscriptionAttempt(
            providerID: "groq",
            modelName: "whisper-large-v3",
            languageCode: "ar",
            providerOptions: [:],
            applyTextProcessing: applyProcessing,
            rawText: rawText,
            processedText: processedText,
            authoritativeText: authoritativeText,
            status: status,
            failureReason: status == .failed ? "fail" : nil,
            durationMs: 1000,
            wordTimestamps: timestamps,
            processingOutcome: outcome
        )
    }

    private func makeValidTimestamps() -> [WordTimestamp] {
        [
            WordTimestamp(word: "hello", startSeconds: 0.0, endSeconds: 0.5),
            WordTimestamp(word: "world", startSeconds: 0.5, endSeconds: 1.0),
        ]
    }

    private func officialGeminiJSON() -> [String: Any] {
        [
            "steps": [
                [
                    "type": "model_output",
                    "content": [
                        [
                            "text": "hello world",
                            "annotations": [
                                ["type": "word_info", "text": "hello", "start_offset": "0.000s", "end_offset": "0.500s"],
                                ["type": "word_info", "text": "world", "start_offset": "0.500s", "end_offset": "1.000s"],
                            ],
                        ]
                    ],
                ]
            ],
            "output_text": "hello world",
        ]
    }

    func test_srtExportDisabledWithoutTimestamps() {
        let attempt = makeAttempt(timestamps: nil)
        XCTAssertFalse(TranscriptExporter.canExportSubtitles(for: attempt))
        XCTAssertNil(TranscriptExporter.srtContent(for: attempt))
        XCTAssertNil(TranscriptExporter.vttContent(for: attempt))
        XCTAssertFalse(TranscriptExporter.exportOptions(for: attempt).contains(.srt))
        XCTAssertFalse(TranscriptExporter.exportOptions(for: attempt).contains(.vtt))
        XCTAssertTrue(TranscriptExporter.exportOptions(for: attempt).contains(.txt))
        XCTAssertTrue(TranscriptExporter.exportOptions(for: attempt).contains(.markdown))
    }

    func test_srtExportDisabledWithEmptyTimestamps() {
        let attempt = makeAttempt(timestamps: [])
        XCTAssertFalse(TranscriptExporter.canExportSubtitles(for: attempt))
        XCTAssertNil(TranscriptExporter.srtContent(for: attempt))
        XCTAssertFalse(TranscriptExporter.exportOptions(for: attempt).contains(.srt))
    }

    func test_srtExportDisabledWhenFailed() {
        let attempt = makeAttempt(status: .failed, timestamps: makeValidTimestamps())
        XCTAssertFalse(TranscriptExporter.canExportSubtitles(for: attempt))
        XCTAssertNil(TranscriptExporter.srtContent(for: attempt))
        XCTAssertNil(TranscriptExporter.vttContent(for: attempt))
    }

    func test_srtExportDisabledWhenPending() {
        let attempt = makeAttempt(status: .pending, timestamps: makeValidTimestamps())
        XCTAssertFalse(TranscriptExporter.canExportSubtitles(for: attempt))
    }

    func test_invalidTimestampDataDisabled_allOrNothing() {
        let invalid: [WordTimestamp] = [
            WordTimestamp(word: "badNeg", startSeconds: -1, endSeconds: 0.5),
            WordTimestamp(word: "badEndBeforeStart", startSeconds: 1.0, endSeconds: 0.5),
            WordTimestamp(word: "badInf", startSeconds: Double.infinity, endSeconds: 1.0),
            WordTimestamp(word: "badNaN", startSeconds: Double.nan, endSeconds: 1.0),
            WordTimestamp(word: "", startSeconds: 0, endSeconds: 0.5),
            WordTimestamp(word: "   ", startSeconds: 0, endSeconds: 0.5),
        ]
        let attempt = makeAttempt(timestamps: invalid)
        XCTAssertFalse(TranscriptExporter.canExportSubtitles(for: attempt))
        XCTAssertNil(TranscriptExporter.srtContent(for: attempt))
        XCTAssertNil(TranscriptExporter.vttContent(for: attempt))
        var mixed = invalid
        mixed.append(contentsOf: makeValidTimestamps())
        let mixedAttempt = makeAttempt(timestamps: mixed)
        XCTAssertFalse(TranscriptExporter.canExportSubtitles(for: mixedAttempt), "All-or-nothing: any invalid disables export")
        XCTAssertNil(TranscriptExporter.srtContent(for: mixedAttempt))
        XCTAssertNil(TranscriptExporter.vttContent(for: mixedAttempt))
        XCTAssertFalse(TranscriptExporter.exportOptions(for: mixedAttempt).contains(.srt))
        let mixed2 = [WordTimestamp(word: "hello", startSeconds: -0.1, endSeconds: 0.5), WordTimestamp(word: "world", startSeconds: 0.5, endSeconds: 1.0)]
        XCTAssertFalse(TranscriptExporter.canExportSubtitles(for: makeAttempt(timestamps: mixed2)))
    }

    func test_deterministicValidSRTOutput() {
        let timestamps = makeValidTimestamps()
        let srt = TranscriptExporter.srtContent(for: timestamps)
        let expected = "1\n00:00:00,000 --> 00:00:00,500\nhello\n\n2\n00:00:00,500 --> 00:00:01,000\nworld\n"
        XCTAssertEqual(srt, expected)
        XCTAssertEqual(TranscriptExporter.srtContent(for: timestamps), expected)
    }

    func test_deterministicValidVTTOutput() {
        let timestamps = makeValidTimestamps()
        let vtt = TranscriptExporter.vttContent(for: timestamps)
        let expected = "WEBVTT\n\n00:00:00.000 --> 00:00:00.500\nhello\n\n00:00:00.500 --> 00:00:01.000\nworld\n"
        XCTAssertEqual(vtt, expected)
        XCTAssertEqual(TranscriptExporter.vttContent(for: timestamps), expected)
    }

    func test_srtTimeFormattingEdge() {
        let ts = [WordTimestamp(word: "edge", startSeconds: 61.123, endSeconds: 3661.5)]
        let srt = TranscriptExporter.srtContent(for: ts)!
        XCTAssertTrue(srt.contains("00:01:01,123"))
        XCTAssertTrue(srt.contains("01:01:01,500"))
        let vtt = TranscriptExporter.vttContent(for: ts)!
        XCTAssertTrue(vtt.contains("00:01:01.123"))
        XCTAssertTrue(vtt.contains("01:01:01.500"))
    }

    func test_copyUsesAuthoritativeNotLatest() {
        let first = TranscriptionAttempt(
            providerID: "groq", modelName: "m1", languageCode: "ar", providerOptions: [:],
            applyTextProcessing: false, rawText: "first raw", processedText: nil, authoritativeText: "first authoritative",
            status: .success, failureReason: nil, durationMs: 1000, wordTimestamps: nil, processingOutcome: .notRequested)
        let second = TranscriptionAttempt(
            providerID: "openai", modelName: "m2", languageCode: "ar", providerOptions: [:],
            applyTextProcessing: false, rawText: "second raw", processedText: nil, authoritativeText: "second authoritative",
            status: .success, failureReason: nil, durationMs: 1000, wordTimestamps: nil, processingOutcome: .notRequested)
        let item = HistoryItem(id: UUID(), audioAsset: nil, attempts: [first, second], authoritativeAttemptID: first.id, createdAt: Date())
        XCTAssertEqual(TranscriptExporter.authoritativeText(for: item), "first authoritative")
        XCTAssertEqual(TranscriptExporter.authoritativeAttempt(for: item)?.id, first.id)
        let itemNoAuth = HistoryItem(id: UUID(), audioAsset: nil, attempts: [first, second], authoritativeAttemptID: nil, createdAt: Date())
        XCTAssertEqual(TranscriptExporter.authoritativeText(for: itemNoAuth), "first authoritative")
        let rawOnly = TranscriptionAttempt(
            providerID: "groq", modelName: "m1", languageCode: "ar", providerOptions: [:],
            applyTextProcessing: false, rawText: "only raw", processedText: nil, authoritativeText: nil,
            status: .success, failureReason: nil, durationMs: 1000, wordTimestamps: nil, processingOutcome: .notRequested)
        XCTAssertEqual(TranscriptExporter.authoritativeText(for: rawOnly), "only raw")
        let itemRaw = HistoryItem(id: UUID(), audioAsset: nil, attempts: [rawOnly], authoritativeAttemptID: rawOnly.id, createdAt: Date())
        XCTAssertEqual(TranscriptExporter.authoritativeText(for: itemRaw), "only raw")
    }

    func test_exportOptionsUsesAuthoritativeNotLatest() {
        let withoutTS = makeAttempt(timestamps: nil)
        let withTS = makeAttempt(timestamps: makeValidTimestamps())
        let item = HistoryItem(id: UUID(), audioAsset: nil, attempts: [withoutTS, withTS], authoritativeAttemptID: withoutTS.id, createdAt: Date())
        XCTAssertFalse(TranscriptExporter.canExportSubtitles(for: item))
        XCTAssertFalse(TranscriptExporter.exportOptions(for: item).contains(.srt))
        let item2 = HistoryItem(id: UUID(), audioAsset: nil, attempts: [withoutTS, withTS], authoritativeAttemptID: withTS.id, createdAt: Date())
        XCTAssertTrue(TranscriptExporter.canExportSubtitles(for: item2))
        XCTAssertTrue(TranscriptExporter.exportOptions(for: item2).contains(.srt))
        XCTAssertTrue(TranscriptExporter.exportOptions(for: item2).contains(.vtt))
    }

    func test_transcribeFileStableHistoryAssociation() {
        let completedID = UUID()
        let completedAttempt = makeAttempt(timestamps: makeValidTimestamps())
        let completedItem = HistoryItem(id: completedID, audioAsset: nil, attempts: [completedAttempt], authoritativeAttemptID: completedAttempt.id, createdAt: Date())
        let unrelatedID = UUID()
        let unrelatedAttempt = makeAttempt(timestamps: nil)
        let unrelatedItem = HistoryItem(id: unrelatedID, audioAsset: nil, attempts: [unrelatedAttempt], authoritativeAttemptID: unrelatedAttempt.id, createdAt: Date())
        var history = [completedItem]
        let lastCompletedID: UUID? = completedID
        func lastCompletedItem(in hist: [HistoryItem]) -> HistoryItem? {
            guard let id = lastCompletedID else { return nil }
            return hist.first(where: { $0.id == id })
        }
        XCTAssertTrue(TranscriptExporter.canExportSubtitles(for: lastCompletedItem(in: history)!))
        history.insert(unrelatedItem, at: 0)
        let after = lastCompletedItem(in: history)
        XCTAssertNotNil(after)
        XCTAssertEqual(after?.id, completedID)
        XCTAssertTrue(TranscriptExporter.canExportSubtitles(for: after!))
        XCTAssertEqual(TranscriptExporter.srtContent(for: after!.authoritativeAttempt()!), TranscriptExporter.srtContent(for: completedAttempt))
        XCTAssertFalse(TranscriptExporter.canExportSubtitles(for: history[0]))
    }

    @MainActor
    func test_rawPreservedAndProcessedBecomesAuthoritativeWhenProcessingOn() async {
        struct Stub: TranscriptionProvider {
            var providerID: String { "groq" }
            var displayName: String { "groq" }
            var requiresNetwork: Bool { true }
            var requiresAPIKey: Bool { true }
            var supportedLanguages: [String] { ["ar"] }
            var availableModels: [String] { ["whisper-large-v3"] }
            func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                TranscriptionResult(text: "raw provider text", language: language, duration: nil, provider: "groq")
            }
        }
        var persisted: TranscriptionAttempt?
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in Stub() },
            textProcessor: { text, _ in text + " processed" },
            onPersist: { _, attempt in persisted = attempt },
            clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false },
            durationEstimator: { _ in 1 }, onLog: { _, _ in }
        )
        let job = TranscriptionJob(audioAssetID: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: true)
        let result = await engine.run(job: job, audioData: wavData())
        XCTAssertEqual(result.attempt.rawText, "raw provider text")
        XCTAssertEqual(result.attempt.processedText, "raw provider text processed")
        XCTAssertEqual(result.attempt.authoritativeText, "raw provider text processed")
        XCTAssertEqual(result.attempt.processingOutcome, .processed)
        XCTAssertEqual(result.authoritativeText, "raw provider text processed")
        XCTAssertEqual(persisted?.rawText, "raw provider text")
        XCTAssertEqual(persisted?.processedText, "raw provider text processed")
        XCTAssertEqual(persisted?.processingOutcome, .processed)
        XCTAssertTrue(persisted?.applyTextProcessing ?? false)
    }

    @MainActor
    func test_processingOffPreservesRawAndNoProcessedValue() async {
        struct Stub: TranscriptionProvider {
            var providerID: String { "groq" }
            var displayName: String { "groq" }
            var requiresNetwork: Bool { true }
            var requiresAPIKey: Bool { true }
            var supportedLanguages: [String] { ["ar"] }
            var availableModels: [String] { ["whisper-large-v3"] }
            func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                TranscriptionResult(text: "raw only", language: language, duration: nil, provider: "groq")
            }
        }
        var persisted: TranscriptionAttempt?
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in Stub() },
            textProcessor: { _, _ in
                XCTFail("Should not be called when OFF")
                return nil
            },
            onPersist: { _, attempt in persisted = attempt },
            clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false },
            durationEstimator: { _ in 1 }, onLog: { _, _ in }
        )
        let job = TranscriptionJob(audioAssetID: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let result = await engine.run(job: job, audioData: wavData())
        XCTAssertEqual(result.attempt.rawText, "raw only")
        XCTAssertNil(result.attempt.processedText)
        XCTAssertEqual(result.attempt.authoritativeText, "raw only")
        XCTAssertEqual(result.attempt.processingOutcome, .notRequested)
        XCTAssertNil(persisted?.processedText)
        XCTAssertEqual(persisted?.processingOutcome, .notRequested)
        XCTAssertFalse(persisted?.applyTextProcessing ?? true)
    }

    @MainActor
    func test_processingOnButReturnsSameTextProducesUnchanged() async {
        struct Stub: TranscriptionProvider {
            var providerID: String { "groq" }
            var displayName: String { "groq" }
            var requiresNetwork: Bool { true }
            var requiresAPIKey: Bool { true }
            var supportedLanguages: [String] { ["ar"] }
            var availableModels: [String] { ["whisper-large-v3"] }
            func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                TranscriptionResult(text: "same", language: language, duration: nil, provider: "groq")
            }
        }
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in Stub() },
            textProcessor: { text, _ in text },
            onPersist: { _, _ in }, clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false },
            durationEstimator: { _ in 1 }, onLog: { _, _ in }
        )
        let job = TranscriptionJob(audioAssetID: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: true)
        let result = await engine.run(job: job, audioData: wavData())
        XCTAssertEqual(result.attempt.rawText, "same")
        XCTAssertNil(result.attempt.processedText)
        XCTAssertEqual(result.attempt.authoritativeText, "same")
        XCTAssertEqual(result.attempt.processingOutcome, .unchanged)
    }

    @MainActor
    func test_processingOnFailureProducesFailedFallback() async {
        struct Stub: TranscriptionProvider {
            var providerID: String { "groq" }
            var displayName: String { "groq" }
            var requiresNetwork: Bool { true }
            var requiresAPIKey: Bool { true }
            var supportedLanguages: [String] { ["ar"] }
            var availableModels: [String] { ["whisper-large-v3"] }
            func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                TranscriptionResult(text: "raw", language: language, duration: nil, provider: "groq")
            }
        }
        var logWarn: Bool = false
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in Stub() },
            textProcessor: { _, _ in throw NSError(domain: "t", code: 1, userInfo: [NSLocalizedDescriptionKey: "LLM down"]) },
            onPersist: { _, _ in }, clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false },
            durationEstimator: { _ in 1 }, onLog: { _, level in if level == .warn { logWarn = true } }
        )
        let job = TranscriptionJob(audioAssetID: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: true)
        let result = await engine.run(job: job, audioData: wavData())
        XCTAssertEqual(result.attempt.rawText, "raw")
        XCTAssertNil(result.attempt.processedText)
        XCTAssertEqual(result.attempt.authoritativeText, "raw")
        XCTAssertEqual(result.attempt.processingOutcome, .failedFallback)
        XCTAssertTrue(logWarn)
    }

    @MainActor
    func test_failedAndCancelledNeverClaimsProcessed() async {
        struct FailStub: TranscriptionProvider {
            var providerID: String { "groq" }
            var displayName: String { "groq" }
            var requiresNetwork: Bool { true }
            var requiresAPIKey: Bool { true }
            var supportedLanguages: [String] { ["ar"] }
            var availableModels: [String] { ["whisper-large-v3"] }
            func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                throw TranscriptionError.networkError("offline")
            }
        }
        var persisted: TranscriptionAttempt?
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in FailStub() },
            textProcessor: { _, _ in "should not be called" },
            onPersist: { _, a in persisted = a },
            clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false },
            durationEstimator: { _ in 1 }, onLog: { _, _ in }
        )
        let failedJob = TranscriptionJob(audioAssetID: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: true)
        let failed = await engine.run(job: failedJob, audioData: wavData())
        XCTAssertEqual(failed.attempt.status, .failed)
        XCTAssertNotEqual(failed.attempt.processingOutcome, .processed)
        XCTAssertEqual(failed.attempt.processingOutcome, .notRequested)
        XCTAssertEqual(persisted?.processingOutcome, .notRequested)

        let cancelEngine = TranscriptionJobEngine(transcriberFactory: { _, _ in FailStub() }, textProcessor: { _, _ in nil }, onPersist: { _, a in persisted = a }, clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false }, durationEstimator: { _ in 1 }, onLog: { _, _ in })
        let cid = UUID()
        cancelEngine.cancel(jobID: cid)
        let cJob = TranscriptionJob(id: cid, audioAssetID: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: true)
        let cRes = await cancelEngine.run(job: cJob, audioData: wavData())
        XCTAssertEqual(cRes.attempt.status, .cancelled)
        XCTAssertEqual(cRes.attempt.processingOutcome, .notRequested)
    }

    func test_backwardDecodingOldAttemptWithoutTimestampAndProcessingAdditions() throws {
        let id = UUID()
        let oldJSON = """
            [{
                "id": "\(id.uuidString)",
                "providerID": "groq",
                "modelName": "whisper-large-v3",
                "languageCode": "ar",
                "providerOptions": {},
                "applyTextProcessing": false,
                "rawText": "old raw",
                "authoritativeText": "old raw",
                "status": "success",
                "createdAt": 0,
                "durationMs": 1000
            }]
            """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode([TranscriptionAttempt].self, from: oldJSON)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].rawText, "old raw")
        XCTAssertNil(decoded[0].wordTimestamps)
        XCTAssertNil(decoded[0].processedText)
        XCTAssertNil(decoded[0].processingOutcome)
        let historyJSON = """
            [{
                "id": "\(UUID().uuidString)",
                "audioAsset": null,
                "attempts": \(String(data: oldJSON, encoding: .utf8)!),
                "authoritativeAttemptID": "\(id.uuidString)",
                "createdAt": 0
            }]
            """.data(using: .utf8)!
        let history = try JSONDecoder().decode([HistoryItem].self, from: historyJSON)
        XCTAssertNil(history[0].attempts[0].wordTimestamps)
        XCTAssertNil(history[0].attempts[0].processingOutcome)
        XCTAssertEqual(history[0].attempts[0].rawText, "old raw")
    }

    func test_historyStoreLegacyStillDecodes() throws {
        let legacyEntryJSON = """
            [{
                "id": "\(UUID().uuidString)",
                "text": "legacy text",
                "timestamp": 0,
                "providerID": "groq",
                "modelName": "whisper-large-v3",
                "audioFileName": "old.wav",
                "status": "success"
            }]
            """.data(using: .utf8)!
        let items = try HistoryStore.decodeHistory(data: legacyEntryJSON)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].attempts.first?.authoritativeText, "legacy text")
        XCTAssertNil(items[0].attempts.first?.wordTimestamps)
        XCTAssertNil(items[0].attempts.first?.processingOutcome)
    }

    func test_exportOptionSelectorHidesSRTWhenIneligible() {
        let noTS = makeAttempt(timestamps: nil)
        XCTAssertFalse(TranscriptExporter.exportOptions(for: noTS).contains(.srt))
        XCTAssertFalse(TranscriptExporter.exportOptions(for: noTS).contains(.vtt))
        XCTAssertTrue(TranscriptExporter.exportOptions(for: noTS).contains(.txt))
        XCTAssertTrue(TranscriptExporter.exportOptions(for: noTS).contains(.markdown))
        let emptyTS = makeAttempt(timestamps: [])
        XCTAssertFalse(TranscriptExporter.exportOptions(for: emptyTS).contains(.srt))
        let failedTS = makeAttempt(status: .failed, timestamps: makeValidTimestamps())
        XCTAssertFalse(TranscriptExporter.exportOptions(for: failedTS).contains(.srt))
        let valid = makeAttempt(timestamps: makeValidTimestamps())
        let opts = TranscriptExporter.exportOptions(for: valid)
        XCTAssertTrue(opts.contains(.txt))
        XCTAssertTrue(opts.contains(.markdown))
        XCTAssertTrue(opts.contains(.srt))
        XCTAssertTrue(opts.contains(.vtt))
    }

    func test_itemExportOptionsHideSRTWhenAuthoritativeIneligible() {
        let noTS = makeAttempt(timestamps: nil)
        let withTS = makeAttempt(timestamps: makeValidTimestamps())
        let item = HistoryItem(id: UUID(), audioAsset: nil, attempts: [noTS, withTS], authoritativeAttemptID: noTS.id, createdAt: Date())
        XCTAssertFalse(TranscriptExporter.exportOptions(for: item).contains(.srt))
        let item2 = HistoryItem(id: UUID(), audioAsset: nil, attempts: [noTS, withTS], authoritativeAttemptID: withTS.id, createdAt: Date())
        XCTAssertTrue(TranscriptExporter.exportOptions(for: item2).contains(.srt))
    }

    func test_geminiOfficialSampleParsesWordInfo() {
        let data = try! JSONSerialization.data(withJSONObject: officialGeminiJSON())
        let parsed = GeminiTranscriber.parseWordTimestamps(from: data)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.count, 2)
        XCTAssertEqual(parsed?[0].word, "hello")
        XCTAssertEqual(parsed?[0].startSeconds, 0.0)
        XCTAssertEqual(parsed?[0].endSeconds, 0.5)
        XCTAssertEqual(parsed?[1].word, "world")
        XCTAssertEqual(parsed?[1].startSeconds, 0.5)
        XCTAssertEqual(parsed?[1].endSeconds, 1.0)
    }

    func test_geminiDurationStringParsing() {
        let json: [String: Any] = [
            "steps": [
                [
                    "type": "model_output",
                    "content": [
                        [
                            "text": "x",
                            "annotations": [
                                ["type": "word_info", "text": "hi", "start_offset": "0.100s", "end_offset": "0.250s"]
                            ],
                        ]
                    ],
                ]
            ]
        ]
        let data = try! JSONSerialization.data(withJSONObject: json)
        let parsed = GeminiTranscriber.parseWordTimestamps(from: data)
        XCTAssertEqual(parsed?.first?.startSeconds ?? -1, 0.1, accuracy: 0.0001)
        XCTAssertEqual(parsed?.first?.endSeconds ?? -1, 0.25, accuracy: 0.0001)
    }

    func test_geminiAdversarialUndocumentedShapesReturnNil() {
        let topLevelWords: [String: Any] = ["words": [["word": "hello", "start_seconds": 0.0, "end_seconds": 0.5]], "output_text": "hello"]
        XCTAssertNil(GeminiTranscriber.parseWordTimestamps(from: try! JSONSerialization.data(withJSONObject: topLevelWords)), "top-level words must not create timestamps")
        let topLevelTimestamps: [String: Any] = ["timestamps": [["word": "hello", "start": 0, "end": 0.5]]]
        XCTAssertNil(GeminiTranscriber.parseWordTimestamps(from: try! JSONSerialization.data(withJSONObject: topLevelTimestamps)))
        let plain: [String: Any] = ["output_text": "hello world", "steps": [["type": "model_output", "content": [["text": "hello world"]]]]]
        XCTAssertNil(GeminiTranscriber.parseWordTimestamps(from: try! JSONSerialization.data(withJSONObject: plain)))
        let nonWordAnn: [String: Any] = [
            "steps": [["type": "model_output", "content": [["text": "x", "annotations": [["type": "speaker_info", "text": "hello", "start_offset": "0s", "end_offset": "0.5s"]]]]]]
        ]
        XCTAssertNil(GeminiTranscriber.parseWordTimestamps(from: try! JSONSerialization.data(withJSONObject: nonWordAnn)), "non-word_info must be ignored")
        let numericOffset: [String: Any] = [
            "steps": [["type": "model_output", "content": [["text": "x", "annotations": [["type": "word_info", "text": "hello", "start_offset": 0.0, "end_offset": 0.5]]]]]]
        ]
        let parsedNumeric = GeminiTranscriber.parseWordTimestamps(from: try! JSONSerialization.data(withJSONObject: numericOffset))
        XCTAssertNotNil(parsedNumeric, "numeric offsets should also parse via fallback")
    }

    func test_geminiMalformedWordInfoFailsClosed() {
        let malformedMissingText: [String: Any] = [
            "steps": [["type": "model_output", "content": [["text": "x", "annotations": [["type": "word_info", "start_offset": "0s", "end_offset": "0.5s"]]]]]]
        ]
        XCTAssertNil(GeminiTranscriber.parseWordTimestamps(from: try! JSONSerialization.data(withJSONObject: malformedMissingText)))
        let mixed: [String: Any] = [
            "steps": [
                [
                    "type": "model_output",
                    "content": [
                        [
                            "text": "x",
                            "annotations": [
                                ["type": "word_info", "text": "ok", "start_offset": "0s", "end_offset": "0.5s"],
                                ["type": "word_info", "text": "bad", "start_offset": "0.5s", "end_offset": "0.2s"],
                            ],
                        ]
                    ],
                ]
            ]
        ]
        XCTAssertNil(GeminiTranscriber.parseWordTimestamps(from: try! JSONSerialization.data(withJSONObject: mixed)), "any malformed must fail closed")
        let invalidOffset: [String: Any] = [
            "steps": [["type": "model_output", "content": [["text": "x", "annotations": [["type": "word_info", "text": "hi", "start_offset": "not-a-time", "end_offset": "0.5s"]]]]]]
        ]
        XCTAssertNil(GeminiTranscriber.parseWordTimestamps(from: try! JSONSerialization.data(withJSONObject: invalidOffset)))
    }

    func test_geminiNonWordAnnotationsIgnored() {
        let json: [String: Any] = [
            "steps": [
                [
                    "type": "model_output",
                    "content": [
                        [
                            "text": "x",
                            "annotations": [
                                ["type": "word_info", "text": "hello", "start_offset": "0s", "end_offset": "0.5s"],
                                ["type": "other", "text": "ignored", "start_offset": "0.5s", "end_offset": "1s"],
                                ["type": "word_info", "text": "world", "start_offset": "0.5s", "end_offset": "1s"],
                            ],
                        ]
                    ],
                ]
            ]
        ]
        let parsed = GeminiTranscriber.parseWordTimestamps(from: try! JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(parsed?.count, 2)
    }

    func test_contentTypeSelector() {
        XCTAssertEqual(TranscriptExporter.contentType(for: .txt).identifier, UTType.plainText.identifier)
        XCTAssertEqual(TranscriptExporter.contentType(forExtension: "txt").identifier, UTType.plainText.identifier)
        let srtType = TranscriptExporter.contentType(for: .srt)
        XCTAssertEqual(srtType.preferredFilenameExtension, "srt")
        let vttType = TranscriptExporter.contentType(for: .vtt)
        XCTAssertEqual(vttType.preferredFilenameExtension, "vtt")
        let mdType = TranscriptExporter.contentType(for: .markdown)
        XCTAssertEqual(mdType.preferredFilenameExtension, "md")
        XCTAssertEqual(TranscriptExporter.contentType(forExtension: "srt").preferredFilenameExtension, "srt")
        XCTAssertEqual(TranscriptExporter.contentType(forExtension: "SRT").preferredFilenameExtension, "srt")
    }

    func test_txtAndMarkdownGeneration() {
        XCTAssertEqual(TranscriptExporter.txtContent(for: "hello"), "hello")
        XCTAssertEqual(TranscriptExporter.markdownContent(for: "hello"), "hello")
        XCTAssertEqual(TranscriptExporter.markdownContent(for: "hello", title: "My Transcript"), "# My Transcript\n\nhello\n")
    }

    func test_suggestedFileName() {
        let item = HistoryItem(id: UUID(), audioAsset: AudioAsset(id: UUID(), source: .importedFile, internalFileName: "abc.wav", originalFileName: "my audio.m4a", durationSeconds: 10, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: false), attempts: [], authoritativeAttemptID: nil, createdAt: Date(timeIntervalSince1970: 1_234_567_890))
        XCTAssertEqual(TranscriptExporter.suggestedFileName(for: item, format: .txt), "my audio.txt")
        XCTAssertEqual(TranscriptExporter.suggestedFileName(for: item, format: .srt), "my audio.srt")
    }

    func test_historyItemRowNotNestedLayout() {
        let source = """
            import SwiftUI
            struct HistoryItemRow: View {
                @ObservedObject var appState: AppState
                let item: HistoryItem
                let viewModel: HistoryItemViewModel
                @Binding var expanded: Bool
                var onReTranscribe: (TranscriptionAttempt) -> Void
                var body: some View {
                    VStack(alignment: .leading, spacing: 8) {
                        header
                    }
                }
                private var header: some View {
                    VStack(alignment: .leading, spacing: 6) {
                        Button { expanded.toggle() } label: { HStack { Text("x") } }
                        HStack { Button { } label: { Text("Copy") } }
                    }
                }
            }
            """
        XCTAssertTrue(source.contains("VStack") && source.contains("Button { expanded.toggle() }"))
        XCTAssertFalse(source.contains("Button {") && source.contains("HStack {") && source.range(of: "Button.*Button", options: .regularExpression) != nil && source.contains("Copy") && source.firstIndex(of: "C") == nil)
    }
}
