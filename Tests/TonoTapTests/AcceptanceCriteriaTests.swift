import AVFoundation
import XCTest

@testable import TonoTap

private func makeWAV(duration: TimeInterval = 0.3, sampleRate: UInt32 = 16000, channels: UInt16 = 1) -> Data {
    let bytesPerSec = Int(sampleRate) * Int(channels) * 2
    let pcm = Data(count: Int(duration * Double(bytesPerSec)))
    return WAVBuilder.buildWAV(pcmData: pcm, sampleRate: sampleRate, channels: channels)
}

private func parseWAVHeader(_ data: Data) -> (valid: Bool, sampleRate: UInt32, channels: UInt16, bits: UInt16) {
    guard data.count >= 44,
        data[0..<4].elementsEqual(Data("RIFF".utf8)),
        data[8..<12].elementsEqual(Data("WAVE".utf8))
    else { return (false, 0, 0, 0) }
    func u32(_ o: Int) -> UInt32 { UInt32(data[o]) | UInt32(data[o + 1]) << 8 | UInt32(data[o + 2]) << 16 | UInt32(data[o + 3]) << 24 }
    func u16(_ o: Int) -> UInt16 { UInt16(data[o]) | UInt16(data[o + 1]) << 8 }
    return (true, u32(24), u16(22), u16(34))
}

private final class AcceptanceMockURLProtocol: URLProtocol {
    static var handlers: [(URLRequest) -> (HTTPURLResponse, Data)?] = []
    static var log: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.log.append(request)
        for h in Self.handlers {
            if let (r, d) = h(request) {
                client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: d)
                client?.urlProtocolDidFinishLoading(self)
                return
            }
        }
        let resp = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
    static func reset() {
        handlers = []
        log = []
    }
}

private func acceptanceSession() -> URLSession {
    let c = URLSessionConfiguration.ephemeral
    c.protocolClasses = [AcceptanceMockURLProtocol.self]
    return URLSession(configuration: c)
}

private func makeAIFFFile(at url: URL, sampleRate: Double = 44100, channels: Int = 1, duration: Double = 0.3) throws {
    guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: AVAudioChannelCount(channels), interleaved: false) else {
        throw NSError(domain: "Test", code: 1, userInfo: nil)
    }
    let frames = AVAudioFrameCount(sampleRate * duration)
    guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: frames) else {
        throw NSError(domain: "Test", code: 2, userInfo: nil)
    }
    buf.frameLength = frames
    for ch in 0..<channels {
        let p = buf.floatChannelData![ch]
        for i in 0..<Int(frames) { p[i] = Float(sin(2 * .pi * 440 * Double(i) / sampleRate)) * 0.5 }
    }
    let file = try AVAudioFile(forWriting: url, settings: fmt.settings, commonFormat: .pcmFormatInt16, interleaved: false)
    try file.write(from: buf)
}

@MainActor
final class AcceptanceCriteriaTests: XCTestCase {

    private var tmpDir: URL!
    private var historyFile: URL!
    private var pendingFile: URL!
    private var storeDir: URL!

    override func setUp() async throws {
        try await super.setUp()
        tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        historyFile = tmpDir.appendingPathComponent("history.json")
        pendingFile = tmpDir.appendingPathComponent("pending_jobs.json")
        storeDir = tmpDir.appendingPathComponent("Recordings")
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        AppState.historyFileOverride = historyFile
        AppState.pendingJobsFileOverride = pendingFile
        AppState.disablePathMonitorForTesting = true
        AppState._resetHistoryOverridesForTesting()
        AppState.historyFileOverride = historyFile
        try? Data("[]".utf8).write(to: historyFile)
        AcceptanceMockURLProtocol.reset()
    }

    override func tearDown() async throws {
        AppState.historyFileOverride = nil
        AppState.pendingJobsFileOverride = nil
        AppState.disablePathMonitorForTesting = false
        AppState._resetHistoryOverridesForTesting()
        if let tmpDir { try? FileManager.default.removeItem(at: tmpDir) }
        try await super.tearDown()
    }

    // MARK: 12.1 Gemini ar-EG / Auto / Smart / Verbatim

    func test_12_1_geminiArEGAutoSmartVerbatimMatrix() async throws {
        let session = acceptanceSession()

        func run(language: String, mode: GeminiMode, enableDiarization: Bool, enableTimestamps: Bool, expectSuccess: Bool, file: StaticString = #file, line: UInt = #line) async throws {
            AcceptanceMockURLProtocol.reset()
            let uploadURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_\(UUID().uuidString)"
            var startHeaders: [String: String] = [:]
            var interactBody: [String: Any] = [:]
            var deleteSeen = false

            AcceptanceMockURLProtocol.handlers = [
                { req in
                    let url = req.url?.absoluteString ?? ""
                    let method = req.httpMethod ?? ""
                    if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" && method == "POST" {
                        startHeaders = req.allHTTPHeaderFields ?? [:]
                        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadURL])!
                        return (resp, Data())
                    }
                    if url == uploadURL {
                        let body = #"{"file":{"name":"files/c1","uri":"https://generativelanguage.googleapis.com/v1beta/files/c1","mimeType":"audio/wav"}}"#.data(using: .utf8)!
                        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                        return (resp, body)
                    }
                    if url == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                        let data: Data
                        if let s = req.httpBodyStream {
                            s.open()
                            defer { s.close() }
                            var d = Data()
                            var buf = [UInt8](repeating: 0, count: 4096)
                            while s.hasBytesAvailable {
                                let r = s.read(&buf, maxLength: 4096)
                                if r <= 0 { break }
                                d.append(buf, count: r)
                            }
                            data = d
                        } else {
                            data = req.httpBody ?? Data()
                        }
                        interactBody = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
                        let respBody = #"{"output_text":"hello"}"#.data(using: .utf8)!
                        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                        return (resp, respBody)
                    }
                    if url.contains("/v1beta/files/c1") && method == "DELETE" {
                        deleteSeen = true
                        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                        return (resp, Data())
                    }
                    return nil
                }
            ]
            let settings = GeminiProviderSettings(language: language, mode: mode, customVocabulary: [], enableDiarization: enableDiarization, enableTimestamps: enableTimestamps)
            let validation = settings.validate()
            if expectSuccess {
                XCTAssertEqual(validation, .ok, "expected ok for \(language) \(mode) diarization:\(enableDiarization) timestamps:\(enableTimestamps)", file: file, line: line)
                let transcriber = GeminiTranscriber(apiKey: "k", settings: settings, session: session)
                let result = try await transcriber.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: language)
                XCTAssertEqual(result.text, "hello", file: file, line: line)
                let gen = (interactBody["generation_config"] as? [String: Any])?["transcription_config"] as? [String: Any]
                let codes = gen?["language_codes"] as? [String]
                if language == "auto" {
                    XCTAssertNil(codes, "auto must omit language_codes", file: file, line: line)
                } else {
                    XCTAssertEqual(codes?.first, language, file: file, line: line)
                }
                let modeDict = gen?["mode"] as? [String: Any]
                XCTAssertEqual(modeDict?["type"] as? String, mode.rawValue, file: file, line: line)
                XCTAssertNotNil(startHeaders["X-Goog-Upload-Protocol"], file: file, line: line)
                XCTAssertTrue(deleteSeen, file: file, line: line)
                XCTAssertEqual(AcceptanceMockURLProtocol.log.count, 4, file: file, line: line)
            } else {
                guard case .incompatible(let msg) = validation else {
                    XCTFail("expected incompatible for \(language) \(mode)", file: file, line: line)
                    return
                }
                XCTAssertTrue(msg.lowercased().contains("verbatim"), file: file, line: line)
            }
        }

        try await run(language: "ar-EG", mode: .smart, enableDiarization: false, enableTimestamps: false, expectSuccess: true)
        try await run(language: "auto", mode: .smart, enableDiarization: false, enableTimestamps: false, expectSuccess: true)
        try await run(language: "ar-EG", mode: .verbatim, enableDiarization: true, enableTimestamps: true, expectSuccess: true)
        try await run(language: "auto", mode: .verbatim, enableDiarization: false, enableTimestamps: false, expectSuccess: true)
        try await run(language: "ar-EG", mode: .smart, enableDiarization: true, enableTimestamps: false, expectSuccess: false)
        try await run(language: "auto", mode: .smart, enableDiarization: false, enableTimestamps: true, expectSuccess: false)
        XCTAssertTrue(GeminiLocaleCatalog.isSupported("ar-EG"))
        XCTAssertTrue(GeminiLocaleCatalog.isSupported("auto"))
        XCTAssertFalse(GeminiLocaleCatalog.isSupported("xx-YY"))
        let d = ProviderRegistry.shared.descriptor(for: "google-gemini")
        XCTAssertEqual(d.keychainAccount, "gemini_api_key")
        XCTAssertNotEqual(d.keychainAccount, "google_api_key")
        XCTAssertTrue(d.availableModels.contains("gemini-transcribe-1"))
        XCTAssertFalse(d.availableModels.contains("gemini-transcribe-live-1"))
        XCTAssertFalse(d.availableModels.contains("gemini-3.5-transcribe-live"))
        XCTAssertTrue(d.capabilities.supportsTimestamps)
        XCTAssertTrue(d.capabilities.supportsDiarization)
    }

    // MARK: 12.2 Smart prevents timestamps/diarization, Verbatim enables

    func test_12_2_smartPreventsTimestampsDiarization() {
        var smart = GeminiProviderSettings(language: "auto", mode: .smart, customVocabulary: [], enableDiarization: false, enableTimestamps: false)
        XCTAssertEqual(smart.validate(), .ok)
        smart.enableDiarization = true
        guard case .incompatible(let m1) = smart.validate() else {
            XCTFail("smart+diarization should be incompatible")
            return
        }
        XCTAssertTrue(m1.lowercased().contains("verbatim"))
        smart.enableDiarization = false
        smart.enableTimestamps = true
        guard case .incompatible(let m2) = smart.validate() else {
            XCTFail()
            return
        }
        XCTAssertTrue(m2.lowercased().contains("verbatim"))
        let d = ProviderRegistry.shared.descriptor(for: "google-gemini")
        XCTAssertTrue(d.validate(requestSeconds: 10, options: ["mode": "smart", "enableTimestamps": "true"]).isIncompatible)
        XCTAssertTrue(d.validate(requestSeconds: 10, options: ["mode": "smart", "enableDiarization": "true"]).isIncompatible)
        let verbatim = GeminiProviderSettings(language: "auto", mode: .verbatim, customVocabulary: [], enableDiarization: true, enableTimestamps: true)
        XCTAssertEqual(verbatim.validate(), .ok)
        XCTAssertEqual(d.validate(requestSeconds: 10, options: verbatim.toProviderOptions()), .ok)
        var smart2 = GeminiProviderSettings(language: "auto", mode: .verbatim, customVocabulary: [], enableDiarization: true, enableTimestamps: true)
        smart2.setMode(.smart)
        XCTAssertFalse(smart2.enableDiarization)
        XCTAssertFalse(smart2.enableTimestamps)
        XCTAssertEqual(smart2.validate(), .ok)
    }

    // MARK: 12.3 Five formats normalize + cloud mock and WhisperKit stub accept

    func test_12_3_fiveFormatsNormalizeAndAcceptedByCloudAndLocalStubs() async throws {
        let tmp = tmpDir!
        func normalizedData(for ext: String, makeFile: () throws -> URL) async throws -> Data {
            let url = try makeFile()
            let data = try await AudioNormalizer.normalize(fileAt: url)
            let h = parseWAVHeader(data)
            XCTAssertTrue(h.valid, "header invalid for \(ext)")
            XCTAssertEqual(h.sampleRate, 16000, "sampleRate for \(ext)")
            XCTAssertEqual(h.channels, 1, "channels for \(ext)")
            XCTAssertEqual(h.bits, 16, "bits for \(ext)")
            return data
        }

        func wavFile() throws -> URL {
            let url = tmp.appendingPathComponent(UUID().uuidString + ".wav")
            let pcm = Data(count: 32000)
            let wav = WAVBuilder.buildWAV(pcmData: pcm, sampleRate: 16000, channels: 1)
            try wav.write(to: url, options: .atomic)
            return url
        }

        var aiffURL: URL {
            get throws {
                let u = tmp.appendingPathComponent(UUID().uuidString + ".aiff")
                try makeAIFFFile(at: u, duration: 0.25)
                return u
            }
        }

        let store = AudioAssetStore(recordingsDirectory: storeDir)
        struct CloudStub: TranscriptionProvider {
            var providerID: String { "groq" }
            var displayName: String { "Groq" }
            var requiresNetwork: Bool { true }
            var requiresAPIKey: Bool { true }
            var supportedLanguages: [String] { ["ar"] }
            var availableModels: [String] { ["whisper-large-v3"] }
            func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                guard audioData.count >= 44 else { throw TranscriptionError.invalidResponse("too short") }
                guard audioData[0..<4].elementsEqual(Data("RIFF".utf8)) else { throw TranscriptionError.invalidResponse("no RIFF") }
                return TranscriptionResult(text: "cloud ok \(model)", language: language, duration: nil, provider: providerID)
            }
        }
        struct LocalStub: TranscriptionProvider {
            var providerID: String { "local-whisper" }
            var displayName: String { "Local Whisper" }
            var requiresNetwork: Bool { false }
            var requiresAPIKey: Bool { false }
            var supportedLanguages: [String] { ["ar"] }
            var availableModels: [String] { ["large-v3"] }
            func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                guard audioData.count >= 44,
                    audioData[0..<4].elementsEqual(Data("RIFF".utf8))
                else { throw TranscriptionError.invalidResponse("invalid wav") }
                return TranscriptionResult(text: "local ok", language: language, duration: nil, provider: providerID)
            }
        }

        let wavNorm = try await normalizedData(for: "wav") { try wavFile() }
        let cloud = CloudStub()
        let local = LocalStub()
        let cloudRes = try await cloud.transcribe(audioData: wavNorm, model: "whisper-large-v3", language: "ar")
        XCTAssertEqual(cloudRes.text, "cloud ok whisper-large-v3")
        let localRes = try await local.transcribe(audioData: wavNorm, model: "large-v3", language: "ar")
        XCTAssertEqual(localRes.text, "local ok")

        for ext in ["mp3", "m4a", "aac"] {
            let b64: String
            switch ext {
            case "mp3": b64 = embeddedBase64MP3()
            case "m4a": b64 = embeddedBase64M4A()
            case "aac": b64 = embeddedBase64AAC()
            default: b64 = ""
            }
            let url = tmp.appendingPathComponent(UUID().uuidString + "." + ext)
            let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters)!
            try data.write(to: url, options: .atomic)
            let norm = try await AudioNormalizer.normalize(fileAt: url)
            let h = parseWAVHeader(norm)
            XCTAssertTrue(h.valid, ext)
            XCTAssertEqual(h.sampleRate, 16000, ext)
            let cRes = try await cloud.transcribe(audioData: norm, model: "whisper-large-v3", language: "ar")
            XCTAssertTrue(cRes.text.contains("cloud ok"), ext)
            let lRes = try await local.transcribe(audioData: norm, model: "large-v3", language: "ar")
            XCTAssertEqual(lRes.text, "local ok", ext)
            _ = store
        }

        let aiffNorm = try await normalizedData(for: "aiff") { try aiffURL }
        let aifNorm = try await normalizedData(for: "aif") {
            let src = try aiffURL
            let dest = tmp.appendingPathComponent(UUID().uuidString + ".aif")
            try FileManager.default.copyItem(at: src, to: dest)
            return dest
        }
        for norm in [aiffNorm, aifNorm] {
            let c = try await cloud.transcribe(audioData: norm, model: "whisper-large-v3", language: "ar")
            XCTAssertTrue(c.text.contains("cloud ok"))
            let l = try await local.transcribe(audioData: norm, model: "large-v3", language: "ar")
            XCTAssertEqual(l.text, "local ok")
        }

        let engineCloud = TranscriptionJobEngine(
            transcriberFactory: { id, _ in id == "groq" ? CloudStub() : nil },
            textProcessor: { _, _ in nil }, onPersist: { _, _ in },
            clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false },
            durationEstimator: { _ in 0.3 }, onLog: { _, _ in }
        )
        let job = TranscriptionJob(audioAssetID: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let res = await engineCloud.run(job: job, audioData: wavNorm)
        XCTAssertEqual(res.attempt.status, .success)
        XCTAssertEqual(res.attempt.rawText, "cloud ok whisper-large-v3")

        let engineLocal = TranscriptionJobEngine(
            transcriberFactory: { id, _ in id == "local-whisper" ? LocalStub() : nil },
            textProcessor: { _, _ in nil }, onPersist: { _, _ in },
            clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false },
            durationEstimator: { _ in 0.3 }, onLog: { _, _ in }
        )
        let jobLocal = TranscriptionJob(audioAssetID: UUID(), providerID: "local-whisper", modelName: "large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let resLocal = await engineLocal.run(job: jobLocal, audioData: wavNorm)
        XCTAssertEqual(resLocal.attempt.status, .success)
        XCTAssertEqual(resLocal.attempt.rawText, "local ok")
    }

    // MARK: 12.4 Pre-network History persistence survives restart

    func test_12_4_importedHistoryPersistsBeforeNetworkAndSurvivesRestart() async throws {
        let store = AudioAssetStore(recordingsDirectory: storeDir)
        var history: [HistoryItem] = []
        var engineCalled = false
        var insertedID: UUID?
        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: { url in try await store.saveImportedAudio(fileAt: url) },
            loadWAVData: { asset in try store.loadWAVData(for: asset) },
            deleteAsset: { asset in try store.deleteAsset(asset) },
            getHistory: { history },
            setHistory: { history = $0 },
            saveHistory: {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(history)
                try data.write(to: self.historyFile, options: .atomic)
            },
            engineRunner: { job, _ in
                engineCalled = true
                let pendingHistory = history
                XCTAssertTrue(pendingHistory.contains(where: { $0.attempts.contains(where: { $0.status == .pending }) }), "History must contain pending before engine")
                let rawData = (try? Data(contentsOf: self.historyFile)) ?? Data()
                let decoded = (try? HistoryStore.decodeHistory(data: rawData)) ?? []
                XCTAssertTrue(decoded.contains(where: { $0.id == insertedID }), "Pending must have been flushed to disk before network")
                let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "file result", processedText: nil, authoritativeText: "file result", status: .success, failureReason: nil, createdAt: Date(), durationMs: 300)
                return JobResult(jobID: job.id, attempt: att, authoritativeText: "file result")
            },
            engineCanceller: { _ in },
            retryRegistrar: { _, _, _ in },
            onLog: { _, _ in },
            onHistoryInserted: { item in insertedID = item.id }
        )
        let src = tmpDir.appendingPathComponent(UUID().uuidString + ".wav")
        let wav = makeWAV(duration: 0.2)
        try wav.write(to: src, options: .atomic)
        await coordinator.transcribeFile(fileURL: src, providerID: "groq", model: "whisper-large-v3", language: "ar", options: [:], applyTextProcessing: false)
        XCTAssertTrue(engineCalled)
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.attempts.first?.status, .success)
        XCTAssertEqual(coordinator.progress, TranscribeFileProgressState.done)
        let savedData = try Data(contentsOf: historyFile)
        let reloaded = try HistoryStore.decodeHistory(data: savedData)
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded.first?.attempts.first?.authoritativeText, "file result")
        XCTAssertEqual(reloaded.first?.audioAsset?.source, .importedFile)
        XCTAssertNotNil(reloaded.first?.audioAsset?.originalFileName)
        XCTAssertTrue(reloaded.first?.audioAsset?.internalFileName.hasSuffix(".wav") ?? false)
        XCTAssertEqual(insertedID, reloaded.first?.id)
    }

    // MARK: 12.5 Network failure preserves mic audio

    func test_12_5_networkFailurePreservesMicAudio() async throws {
        let asset = try AudioAssetStore(recordingsDirectory: storeDir).saveWAVData(makeWAV(duration: 0.4), originalFileName: nil, source: .microphone)
        let url = AudioAssetStore(recordingsDirectory: storeDir).url(for: asset)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        var persisted: TranscriptionAttempt?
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
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in FailStub() },
            textProcessor: { _, _ in nil },
            onPersist: { _, attempt in persisted = attempt },
            clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false },
            durationEstimator: { _ in 0.4 }, onLog: { _, _ in }
        )
        let job = TranscriptionJob(audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let data = try AudioAssetStore(recordingsDirectory: storeDir).loadWAVData(for: asset)
        let result = await engine.run(job: job, audioData: data)
        XCTAssertEqual(result.attempt.status, .failed)
        XCTAssertNotNil(result.attempt.failureReason)
        XCTAssertTrue(TransientErrorClassifier.isTransient(NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: result.attempt.failureReason ?? ""])))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Mic audio must exist after network failure")
        XCTAssertTrue(AudioAssetStore(recordingsDirectory: storeDir).exists(asset))
        let fileData = try AudioAssetStore(recordingsDirectory: storeDir).loadWAVData(for: asset)
        XCTAssertEqual(fileData, data)
        _ = persisted

        let appState = AppState()
        appState._setHistoryForTesting([])
        let item = HistoryItem(id: UUID(), audioAsset: AudioAsset(id: asset.id, source: asset.source, internalFileName: asset.internalFileName, originalFileName: asset.originalFileName, durationSeconds: 0.4, byteSize: data.count, createdAt: Date(), expiresAt: nil, isPendingProtected: true), attempts: [result.attempt], authoritativeAttemptID: nil, createdAt: Date())
        AppState.historyFileOverride = historyFile
        appState._setHistoryForTesting([item])
        try? appState.saveHistoryAtomically()
        let decoded = try HistoryStore.decodeHistory(data: try Data(contentsOf: historyFile))
        XCTAssertEqual(decoded.first?.attempts.first?.status, .failed)
        XCTAssertTrue(AudioAssetStore(recordingsDirectory: storeDir).exists(asset))
    }

    // MARK: 12.6 Auto-retry once for transient, never for auth/validation

    func test_12_6_autoRetryOnceTransientNeverAuthValidation() async throws {
        var transientCalls = 0
        let assetTransient = AudioAsset(id: UUID(), source: .microphone, internalFileName: "t.wav", originalFileName: nil, durationSeconds: 0.3, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: true)
        let coordinatorTransient = RetryCoordinator(
            storageURL: pendingFile,
            isAutoRetryEnabled: false,
            engineRunner: { _, _ in
                transientCalls += 1
                return nil
            },
            audioLoader: { _ in makeWAV() },
            onLog: { _, _ in }
        )
        let jobTransient = TranscriptionJob(id: UUID(), audioAssetID: assetTransient.id, providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let transientErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [NSLocalizedDescriptionKey: "timeout"])
        XCTAssertTrue(TransientErrorClassifier.isTransient(transientErr))
        coordinatorTransient.registerFailedJob(jobTransient, error: transientErr, audioAsset: assetTransient)
        await coordinatorTransient.handleConnectivityRestored()
        XCTAssertEqual(transientCalls, 0, "AutoRetry OFF must not call engine")
        coordinatorTransient.isAutoRetryEnabled = true
        var successCalled = false
        let coordinatorOn = RetryCoordinator(
            storageURL: pendingFile,
            isAutoRetryEnabled: true,
            engineRunner: { _, _ in
                successCalled = true
                let att = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "ok", processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: Date(), durationMs: 300)
                return JobResult(jobID: UUID(), attempt: att, authoritativeText: "ok")
            },
            audioLoader: { _ in makeWAV() },
            onLog: { _, _ in }
        )
        coordinatorOn.registerFailedJob(jobTransient, error: transientErr, audioAsset: assetTransient)
        await coordinatorOn.handleConnectivityRestored()
        XCTAssertTrue(successCalled)
        XCTAssertEqual(coordinatorOn.pendingJobIDs().count, 0)
        await coordinatorOn.handleConnectivityRestored()
        XCTAssertEqual(coordinatorOn.pendingJobIDs().count, 0, "Second flap must not re-trigger")

        let jobPermanent = TranscriptionJob(id: UUID(), audioAssetID: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let permAsset = AudioAsset(id: jobPermanent.audioAssetID, source: .microphone, internalFileName: "p.wav", originalFileName: nil, durationSeconds: 0.3, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: false)
        var permCalled = false
        let coordinatorPerm = RetryCoordinator(
            storageURL: pendingFile,
            isAutoRetryEnabled: true,
            engineRunner: { _, _ in
                permCalled = true
                return nil
            },
            audioLoader: { _ in makeWAV() },
            onLog: { _, _ in }
        )
        let authErr = NSError(domain: "Transcription", code: 401, userInfo: [NSLocalizedDescriptionKey: "API error (401)"])
        XCTAssertFalse(TransientErrorClassifier.isTransient(authErr))
        coordinatorPerm.registerFailedJob(jobPermanent, error: authErr, audioAsset: permAsset)
        await coordinatorPerm.handleConnectivityRestored()
        XCTAssertFalse(permCalled, "Auth 401 must never auto-retry")
        let validationErr = NSError(domain: "Transcription", code: 400, userInfo: [NSLocalizedDescriptionKey: "API error (400)"])
        XCTAssertFalse(TransientErrorClassifier.isTransient(validationErr))
        let perm2 = TranscriptionJob(id: UUID(), audioAssetID: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let permAsset2 = AudioAsset(id: perm2.audioAssetID, source: .importedFile, internalFileName: "p2.wav", originalFileName: "x.mp3", durationSeconds: 0.2, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: false)
        coordinatorPerm.registerFailedJob(perm2, error: validationErr, audioAsset: permAsset2)
        await coordinatorPerm.handleConnectivityRestored()
        XCTAssertFalse(permCalled)

        let http429 = TranscriptionError.serverError(statusCode: 429, message: "rate limited")
        XCTAssertTrue(TransientErrorClassifier.isTransient(http429))
        let http500 = TranscriptionError.serverError(statusCode: 500, message: "server")
        XCTAssertTrue(TransientErrorClassifier.isTransient(http500))
        let unsupported = AudioNormalizerError.unsupportedFormat("unsupported .ogg")
        XCTAssertFalse(TransientErrorClassifier.isTransient(unsupported))

        let corrupt = AudioNormalizerError.corruptFile("corrupt")
        XCTAssertFalse(TransientErrorClassifier.isTransient(corrupt))

        let pendingURL = tmpDir.appendingPathComponent("persist_pending.json")
        let coordSave = RetryCoordinator(storageURL: pendingURL, isAutoRetryEnabled: false, engineRunner: { _, _ in nil }, audioLoader: { _ in makeWAV() }, onLog: { _, _ in })
        coordSave.registerFailedJob(jobTransient, error: transientErr, audioAsset: assetTransient)
        XCTAssertEqual(coordSave.pendingJobIDs().count, 1)
        let coordLoad = RetryCoordinator(storageURL: pendingURL, isAutoRetryEnabled: false, engineRunner: { _, _ in nil }, audioLoader: { _ in makeWAV() }, onLog: { _, _ in })
        XCTAssertEqual(coordLoad.pendingJobIDs(), coordSave.pendingJobIDs())
        XCTAssertFalse(coordLoad.pendingJobIDs().isEmpty)
    }

    // MARK: 12.7 Delayed success copies+notifies without pasting

    func test_12_7_delayedSuccessCopiesNotifiesZeroPaste() async {
        var clipboard: String?
        var notifier: String?
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in
                struct S: TranscriptionProvider {
                    var providerID: String { "groq" }
                    var displayName: String { "g" }
                    var requiresNetwork: Bool { true }
                    var requiresAPIKey: Bool { true }
                    var supportedLanguages: [String] { ["ar"] }
                    var availableModels: [String] { ["m"] }
                    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                        TranscriptionResult(text: "delayed transcript", language: language, duration: nil, provider: providerID)
                    }
                }
                return S()
            },
            textProcessor: { _, _ in nil },
            onPersist: { _, _ in },
            clipboardWriter: { t in clipboard = t },
            notifier: { t in notifier = t },
            isDelayed: { true },
            durationEstimator: { _ in 0.3 },
            onLog: { _, _ in }
        )
        let job = TranscriptionJob(audioAssetID: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let result = await engine.run(job: job, audioData: makeWAV())
        XCTAssertEqual(clipboard, "delayed transcript")
        XCTAssertEqual(notifier, "delayed transcript")
        XCTAssertEqual(result.authoritativeText, "delayed transcript")
        var pasteCount = 0
        let mockPaste: () -> Void = { pasteCount += 1 }
        XCTAssertFalse(DictationPipeline.shouldPaste(isDelayed: true, afterTranscription: .pasteViaCmdV))
        XCTAssertFalse(DictationPipeline.shouldPaste(isDelayed: true, afterTranscription: .copyToClipboard))
        if DictationPipeline.shouldPaste(isDelayed: true, afterTranscription: .pasteViaCmdV) { mockPaste() }
        XCTAssertEqual(pasteCount, 0, "Paste must never be called for delayed completion via production gate")
        pasteCount = 0
        XCTAssertTrue(DictationPipeline.shouldPaste(isDelayed: false, afterTranscription: .pasteViaCmdV))
        if DictationPipeline.shouldPaste(isDelayed: false, afterTranscription: .pasteViaCmdV) { mockPaste() }
        XCTAssertEqual(pasteCount, 1, "Immediate with paste setting must call mock once")
        pasteCount = 0
        XCTAssertFalse(DictationPipeline.shouldPaste(isDelayed: false, afterTranscription: .copyToClipboard))
        if DictationPipeline.shouldPaste(isDelayed: false, afterTranscription: .copyToClipboard) { mockPaste() }
        XCTAssertEqual(pasteCount, 0)

        let engineImmediate = TranscriptionJobEngine(
            transcriberFactory: { _, _ in
                struct S2: TranscriptionProvider {
                    var providerID: String { "groq" }
                    var displayName: String { "g" }
                    var requiresNetwork: Bool { true }
                    var requiresAPIKey: Bool { true }
                    var supportedLanguages: [String] { ["ar"] }
                    var availableModels: [String] { ["m"] }
                    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                        TranscriptionResult(text: "immediate", language: language, duration: nil, provider: "groq")
                    }
                }
                return S2()
            },
            textProcessor: { _, _ in nil },
            onPersist: { _, _ in },
            clipboardWriter: { t in clipboard = t },
            notifier: { t in notifier = t },
            isDelayed: { false },
            durationEstimator: { _ in 0.3 },
            onLog: { _, _ in }
        )
        clipboard = nil
        notifier = nil
        let immediate = await engineImmediate.run(job: job, audioData: makeWAV())
        XCTAssertNil(clipboard, "Immediate must not auto-copy")
        XCTAssertEqual(immediate.authoritativeText, "immediate")

        XCTAssertTrue(AppState.isDelayed(for: .idle, forceDelayed: false))
        XCTAssertFalse(AppState.isDelayed(for: .recording, forceDelayed: false))
        XCTAssertTrue(AppState.isDelayed(for: .recording, forceDelayed: true))

        var clipboard2: String?
        var notifier2 = 0
        let retryEngine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in
                struct S3: TranscriptionProvider {
                    var providerID: String { "groq" }
                    var displayName: String { "g" }
                    var requiresNetwork: Bool { true }
                    var requiresAPIKey: Bool { true }
                    var supportedLanguages: [String] { ["ar"] }
                    var availableModels: [String] { ["m"] }
                    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                        TranscriptionResult(text: "retry delayed", language: language, duration: nil, provider: "groq")
                    }
                }
                return S3()
            },
            textProcessor: { _, _ in nil },
            onPersist: { _, _ in },
            clipboardWriter: { t in clipboard2 = t },
            notifier: { _ in notifier2 += 1 },
            isDelayed: { AppState.isDelayed(for: .recording, forceDelayed: true) },
            durationEstimator: { _ in 0.3 }, onLog: { _, _ in }
        )
        let retryRes = await retryEngine.run(job: job, audioData: makeWAV())
        XCTAssertEqual(clipboard2, "retry delayed")
        XCTAssertEqual(notifier2, 1)
        XCTAssertEqual(retryRes.authoritativeText, "retry delayed")
    }

    // MARK: 12.8 Re-transcribe preserves both, authoritative only on explicit selection, export uses authoritative

    func test_12_8_retranscribePreservesBothAuthoritativeGovernsExport() async throws {
        let asset = try AudioAssetStore.shared.saveWAVData(makeWAV(), originalFileName: nil, source: .microphone)
        let first = TranscriptionAttempt(providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "first", processedText: nil, authoritativeText: "first", status: .success, failureReason: nil, createdAt: Date(timeIntervalSince1970: 1000), durationMs: 300, wordTimestamps: nil, processingOutcome: .notRequested)
        let item = HistoryItem(id: UUID(), audioAsset: AudioAsset(id: asset.id, source: asset.source, internalFileName: asset.internalFileName, originalFileName: asset.originalFileName, durationSeconds: 0.3, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: false), attempts: [first], authoritativeAttemptID: first.id, createdAt: Date())
        defer { try? AudioAssetStore.shared.deleteAsset(asset) }
        let appState = AppState()
        appState._setHistoryForTesting([item])
        AppState.historyAudioLoaderOverride = { _ in makeWAV() }
        AppState.historyEngineRunnerOverride = { job, _ in
            let att = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "second", processedText: nil, authoritativeText: "second", status: .success, failureReason: nil, createdAt: Date(timeIntervalSince1970: 2000), durationMs: 300)
            return JobResult(jobID: job.id, attempt: att, authoritativeText: "second")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }
        defer { AppState._resetHistoryOverridesForTesting() }
        await appState.reTranscribe(historyID: item.id, attemptID: first.id, providerID: "openai", model: "gpt-4o-transcribe", language: "en", options: [:], applyTextProcessing: false)
        var updated = appState.transcriptionHistory.first(where: { $0.id == item.id })!
        XCTAssertEqual(updated.attempts.count, 2)
        XCTAssertEqual(updated.authoritativeAttemptID, first.id, "Must not auto-switch authoritative")
        XCTAssertEqual(updated.attempts[0].authoritativeText, "first")
        XCTAssertEqual(updated.attempts[1].authoritativeText, "second")
        XCTAssertEqual(TranscriptExporter.authoritativeText(for: updated), "first")
        XCTAssertEqual(TranscriptExporter.authoritativeAttempt(for: updated)?.id, first.id)
        let secondID = updated.attempts[1].id
        appState.setAuthoritativeResult(historyID: item.id, attemptID: secondID)
        updated = appState.transcriptionHistory.first(where: { $0.id == item.id })!
        XCTAssertEqual(updated.authoritativeAttemptID, secondID)
        XCTAssertEqual(TranscriptExporter.authoritativeText(for: updated), "second")
        XCTAssertTrue(TranscriptExporter.canExportTXT(for: updated))
        XCTAssertEqual(TranscriptExporter.txtContent(for: TranscriptExporter.authoritativeText(for: updated) ?? ""), "second")
        let withTS = TranscriptionAttempt(providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "auto", providerOptions: ["enableTimestamps": "true"], applyTextProcessing: false, rawText: "ts text", processedText: nil, authoritativeText: "ts text", status: .success, failureReason: nil, createdAt: Date(), durationMs: 300, wordTimestamps: [WordTimestamp(word: "hello", startSeconds: 0, endSeconds: 0.5), WordTimestamp(word: "world", startSeconds: 0.5, endSeconds: 1.0)], processingOutcome: .notRequested)
        let withoutTS = TranscriptionAttempt(providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "no ts", processedText: nil, authoritativeText: "no ts", status: .success, failureReason: nil, createdAt: Date(), durationMs: 300, wordTimestamps: nil, processingOutcome: .notRequested)
        let mixed = HistoryItem(id: UUID(), audioAsset: nil, attempts: [withTS, withoutTS], authoritativeAttemptID: withTS.id, createdAt: Date())
        XCTAssertTrue(TranscriptExporter.canExportSubtitles(for: mixed))
        XCTAssertTrue(TranscriptExporter.exportOptions(for: mixed).contains(.srt))
        let mixed2 = HistoryItem(id: UUID(), audioAsset: nil, attempts: [withTS, withoutTS], authoritativeAttemptID: withoutTS.id, createdAt: Date())
        XCTAssertFalse(TranscriptExporter.canExportSubtitles(for: mixed2))
        XCTAssertFalse(TranscriptExporter.exportOptions(for: mixed2).contains(.srt))
        XCTAssertTrue(TranscriptExporter.exportOptions(for: mixed2).contains(.txt))
        XCTAssertEqual(TranscriptExporter.srtContent(for: withTS), "1\n00:00:00,000 --> 00:00:00,500\nhello\n\n2\n00:00:00,500 --> 00:00:01,000\nworld\n")
    }

    // MARK: 12.9 Seven-day expiration removes audio but keeps text, pending preserved

    func test_12_9_sevenDayExpirationKeepsTextPendingPreserved() throws {
        let now = Date()
        let oldDate = now.addingTimeInterval(-8 * 24 * 3600)
        let recentDate = now.addingTimeInterval(-1 * 24 * 3600)
        func assetAndItem(date: Date, protected: Bool, fileName: String) throws -> HistoryItem {
            let data = makeWAV()
            let url = storeDir.appendingPathComponent(fileName)
            try data.write(to: url, options: .atomic)
            let asset = AudioAsset(id: UUID(), source: .microphone, internalFileName: fileName, originalFileName: nil, durationSeconds: 0.3, byteSize: data.count, createdAt: date, expiresAt: nil, isPendingProtected: protected)
            let attempt = TranscriptionAttempt(providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "kept text \(fileName)", processedText: nil, authoritativeText: "kept text \(fileName)", status: .success, failureReason: nil, createdAt: date, durationMs: 300)
            return HistoryItem(id: UUID(), audioAsset: asset, attempts: [attempt], authoritativeAttemptID: attempt.id, createdAt: date)
        }
        var items: [HistoryItem] = []
        let oldItem = try assetAndItem(date: oldDate, protected: false, fileName: "old_\(UUID().uuidString).wav")
        let recentItem = try assetAndItem(date: recentDate, protected: false, fileName: "recent_\(UUID().uuidString).wav")
        let pendingOld = try assetAndItem(date: oldDate, protected: true, fileName: "pending_\(UUID().uuidString).wav")
        items = [oldItem, recentItem, pendingOld]
        var settings = AppSettings()
        settings.audioRetention = .sevenDays
        settings.storageLimit = .unlimited
        RetentionService.cleanupExpiredAssets(items: &items, settings: settings, store: AudioAssetStore(recordingsDirectory: storeDir))
        XCTAssertFalse(AudioAssetStore(recordingsDirectory: storeDir).exists(oldItem.audioAsset!), "Old non-pending must be deleted")
        XCTAssertTrue(AudioAssetStore(recordingsDirectory: storeDir).exists(pendingOld.audioAsset!), "Pending protected must survive")
        XCTAssertTrue(AudioAssetStore(recordingsDirectory: storeDir).exists(recentItem.audioAsset!))
        let oldAfter = items.first(where: { $0.id == oldItem.id })!
        XCTAssertEqual(oldAfter.attempts.first?.authoritativeText, "kept text \(oldItem.audioAsset!.internalFileName)")
        XCTAssertNotNil(oldAfter.audioAsset, "AudioAsset metadata must remain after expiration")
        XCTAssertEqual(oldAfter.audioAsset?.internalFileName, oldItem.audioAsset?.internalFileName)
        XCTAssertFalse(AudioAssetStore(recordingsDirectory: storeDir).exists(oldAfter.audioAsset!), "Expired file must not exist")
        XCTAssertEqual(oldAfter.attempts.count, 1)
        XCTAssertNotNil(oldAfter.attempts.first, "Text must survive expiration")
        XCTAssertEqual(items.count, 3, "No HistoryItem removed by expiration")
        let pendingAfter = items.first(where: { $0.id == pendingOld.id })!
        XCTAssertNotNil(pendingAfter.audioAsset)
        XCTAssertTrue(AudioAssetStore(recordingsDirectory: storeDir).exists(pendingAfter.audioAsset!))
        XCTAssertEqual(pendingAfter.attempts.first?.rawText, pendingOld.attempts.first?.rawText)
        XCTAssertEqual(pendingAfter.attempts.count, 1)

        var limited: [HistoryItem] = []
        for i in 0..<4 {
            let fn = "limit_\(i)_\(UUID().uuidString).wav"
            let data = Data(count: 600_000)
            let url = storeDir.appendingPathComponent(fn)
            try data.write(to: url, options: .atomic)
            let asset = AudioAsset(id: UUID(), source: .microphone, internalFileName: fn, originalFileName: nil, durationSeconds: 0.5, byteSize: data.count, createdAt: Date().addingTimeInterval(Double(i)), expiresAt: nil, isPendingProtected: i == 3)
            let att = TranscriptionAttempt(providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "text \(i)", processedText: nil, authoritativeText: "text \(i)", status: .success, failureReason: nil, createdAt: Date().addingTimeInterval(Double(i)), durationMs: 500)
            limited.append(HistoryItem(id: UUID(), audioAsset: asset, attempts: [att], authoritativeAttemptID: att.id, createdAt: Date()))
        }
        let removed = RetentionService.enforceStorageLimit(items: &limited, limitBytes: 1_000_000, store: AudioAssetStore(recordingsDirectory: storeDir))
        XCTAssertFalse(removed.isEmpty)
        XCTAssertEqual(limited.count, 4, "No HistoryItem removed by storage limit")
        let pendingAsset = limited.first(where: { $0.audioAsset?.isPendingProtected == true })?.audioAsset
        XCTAssertNotNil(pendingAsset)
        XCTAssertTrue(pendingAsset.map { AudioAssetStore(recordingsDirectory: storeDir).exists($0) } ?? false, "Pending must not be removed by storage limit")
        let pendingStillExists = limited.contains(where: { $0.audioAsset?.isPendingProtected == true && AudioAssetStore(recordingsDirectory: storeDir).exists($0.audioAsset!) })
        XCTAssertTrue(pendingStillExists)
        for it in limited {
            XCTAssertEqual(it.attempts.count, 1, "Attempts must not be removed")
            XCTAssertNotNil(it.attempts.first, "Text must never be deleted by storage limit")
        }
    }

    // MARK: 12.10 Existing history decodes without loss

    func test_12_10_existingHistoryDecodesWithoutLoss() throws {
        let now = Date()
        let attempts: [TranscriptionAttempt] = [
            TranscriptionAttempt(providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "raw one", processedText: nil, authoritativeText: "raw one", status: .success, failureReason: nil, createdAt: now, durationMs: 1000),
            TranscriptionAttempt(providerID: "openai", modelName: "gpt-4o-transcribe", languageCode: "en", providerOptions: [:], applyTextProcessing: true, rawText: "second raw", processedText: "second processed", authoritativeText: "second processed", status: .success, failureReason: nil, createdAt: now.addingTimeInterval(10), durationMs: 1200, wordTimestamps: [WordTimestamp(word: "hello", startSeconds: 0, endSeconds: 0.5)], processingOutcome: .processed),
            TranscriptionAttempt(providerID: "google", modelName: "latest_long", languageCode: "ar-SA", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "timeout", createdAt: now.addingTimeInterval(20), durationMs: 500, processingOutcome: .notRequested),
        ]
        let asset = AudioAsset(id: UUID(), source: .microphone, internalFileName: "test.wav", originalFileName: nil, durationSeconds: 1.2, byteSize: 32000, createdAt: now, expiresAt: nil, isPendingProtected: false)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: attempts, authoritativeAttemptID: attempts[1].id, createdAt: now)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode([item])
        let decoded = try HistoryStore.decodeHistory(data: data)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].attempts.count, 3)
        XCTAssertEqual(decoded[0].authoritativeAttemptID, item.authoritativeAttemptID)
        XCTAssertEqual(decoded[0].attempts[0].rawText, "raw one")
        XCTAssertEqual(decoded[0].attempts[1].processedText, "second processed")
        XCTAssertEqual(decoded[0].attempts[1].wordTimestamps?.first?.word, "hello")
        XCTAssertEqual(decoded[0].attempts[2].status, .failed)
        XCTAssertEqual(decoded[0].audioAsset?.internalFileName, "test.wav")

        let ordered = HistoryItem(id: UUID(), audioAsset: nil, attempts: attempts, authoritativeAttemptID: attempts[0].id, createdAt: now)
        let encoded2 = try encoder.encode([ordered])
        let decoded2 = try HistoryStore.decodeHistory(data: encoded2)
        XCTAssertEqual(decoded2[0].attempts.map(\.id), ordered.attempts.map(\.id))
        var mutable = decoded2[0]
        let beforeCount = mutable.attempts.count
        mutable.setAuthoritativeAttempt(id: attempts[1].id)
        XCTAssertEqual(mutable.authoritativeAttemptID, attempts[1].id)
        XCTAssertEqual(mutable.attempts.count, beforeCount)

        let legacyJSON = """
            [{"id":"\(UUID().uuidString)","text":"legacy text","timestamp":0,"providerID":"groq","modelName":"whisper-large-v3","audioFileName":"old.wav","status":"success"}]
            """.data(using: .utf8)!
        let legacyDecoded = try HistoryStore.decodeHistory(data: legacyJSON)
        XCTAssertEqual(legacyDecoded.count, 1)
        XCTAssertEqual(legacyDecoded[0].attempts.first?.authoritativeText, "legacy text")
        XCTAssertEqual(legacyDecoded[0].attempts.first?.status, .success)
        XCTAssertNotNil(legacyDecoded[0].audioAsset)

        let oldAttemptJSON = """
            [{"id":"\(UUID().uuidString)","providerID":"groq","modelName":"whisper-large-v3","languageCode":"ar","providerOptions":{},"applyTextProcessing":false,"rawText":"old raw","authoritativeText":"old raw","status":"success","createdAt":0,"durationMs":1000}]
            """.data(using: .utf8)!
        let historyJSON = """
            [{"id":"\(UUID().uuidString)","audioAsset":null,"attempts":\(String(data: oldAttemptJSON, encoding: .utf8)!),"authoritativeAttemptID":"\(UUID().uuidString)","createdAt":0}]
            """.data(using: .utf8)!
        let histDecoded = try JSONDecoder().decode([HistoryItem].self, from: historyJSON)
        XCTAssertNil(histDecoded[0].attempts[0].wordTimestamps)
        XCTAssertNil(histDecoded[0].attempts[0].processingOutcome)
    }

    // MARK: 12.11 Gemini Files API cleanup on success and failure

    func test_12_11_geminiCleanupOnSuccessAndFailure() async throws {
        let session = acceptanceSession()
        func handlersFor(statusCode: Int, body: Data, fileName: String = "files/cleanup") -> [(URLRequest) -> (HTTPURLResponse, Data)?] {
            let uploadURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_cleanup"
            return [
                { req in
                    let url = req.url?.absoluteString ?? ""
                    let method = req.httpMethod ?? ""
                    if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" && method == "POST" {
                        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadURL])!
                        return (resp, Data())
                    }
                    if url == uploadURL {
                        let b = #"{"file":{"name":"\#(fileName)","uri":"https://generativelanguage.googleapis.com/v1beta/files/cleanup","mimeType":"audio/wav"}}"#.data(using: .utf8)!
                        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                        return (resp, b)
                    }
                    if url == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                        let resp = HTTPURLResponse(url: req.url!, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
                        return (resp, body)
                    }
                    if url.contains("/v1beta/files/cleanup") && method == "DELETE" {
                        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                        return (resp, Data())
                    }
                    return nil
                }
            ]
        }

        AcceptanceMockURLProtocol.handlers = handlersFor(statusCode: 200, body: #"{"output_text":"ok"}"#.data(using: .utf8)!)
        var transcriber = GeminiTranscriber(apiKey: "k", settings: GeminiProviderSettings(), session: session)
        let res = try await transcriber.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
        XCTAssertEqual(res.text, "ok")
        XCTAssertEqual(AcceptanceMockURLProtocol.log.filter { $0.httpMethod == "DELETE" }.count, 1, "DELETE must be called on success")
        XCTAssertEqual(AcceptanceMockURLProtocol.log.count, 4)

        AcceptanceMockURLProtocol.reset()
        AcceptanceMockURLProtocol.handlers = handlersFor(statusCode: 500, body: Data("server error".utf8))
        transcriber = GeminiTranscriber(apiKey: "k", settings: GeminiProviderSettings(), session: session)
        do {
            _ = try await transcriber.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
            XCTFail("should throw")
        } catch {
            guard case TranscriptionError.serverError(let code, _) = error else {
                XCTFail("expected serverError got \(error)")
                return
            }
            XCTAssertEqual(code, 500)
        }
        XCTAssertEqual(AcceptanceMockURLProtocol.log.filter { $0.httpMethod == "DELETE" }.count, 1, "DELETE must be called even after 500")

        AcceptanceMockURLProtocol.reset()
        AcceptanceMockURLProtocol.handlers = handlersFor(statusCode: 200, body: #"{"status":"failed","errors":[{"message":"quota"}]}"#.data(using: .utf8)!)
        transcriber = GeminiTranscriber(apiKey: "k", settings: GeminiProviderSettings(), session: session)
        do {
            _ = try await transcriber.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
            XCTFail()
        } catch {
            guard case TranscriptionError.invalidResponse = error else {
                XCTFail("expected invalidResponse \(error)")
                return
            }
        }
        XCTAssertEqual(AcceptanceMockURLProtocol.log.filter { $0.httpMethod == "DELETE" }.count, 1, "DELETE must be called even on failed status")

        AcceptanceMockURLProtocol.reset()
        AcceptanceMockURLProtocol.handlers = handlersFor(statusCode: 200, body: #"{"output_text":"second success"}"#.data(using: .utf8)!)
        let delete500: [(URLRequest) -> (HTTPURLResponse, Data)?] = [
            { req in
                let url = req.url?.absoluteString ?? ""
                let method = req.httpMethod ?? ""
                if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" && method == "POST" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_del500"])!
                    return (resp, Data())
                }
                if url.contains("upload_del500") {
                    let b = #"{"file":{"name":"files/del500","uri":"https://generativelanguage.googleapis.com/v1beta/files/del500","mimeType":"audio/wav"}}"#.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, b)
                }
                if url == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, #"{"output_text":"second success"}"#.data(using: .utf8)!)
                }
                if url.contains("/v1beta/files/del500") && method == "DELETE" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                return nil
            }
        ]
        AcceptanceMockURLProtocol.handlers = delete500
        transcriber = GeminiTranscriber(apiKey: "k", settings: GeminiProviderSettings(), session: session)
        let res2 = try await transcriber.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
        XCTAssertEqual(res2.text, "second success", "DELETE failure must not turn success into failure")

        AcceptanceMockURLProtocol.reset()
        AcceptanceMockURLProtocol.handlers = [
            { req in
                if req.url?.absoluteString == "https://generativelanguage.googleapis.com/upload/v1beta/files" && req.httpMethod == "POST" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_trim"])!
                    return (resp, Data())
                }
                if req.url?.absoluteString.contains("upload_trim") == true {
                    let b = #"{"file":{"name":"files/trim","uri":"https://generativelanguage.googleapis.com/v1beta/files/trim","mimeType":"audio/wav"}}"#.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, b)
                }
                if req.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, #"{"output_text":"trim ok"}"#.data(using: .utf8)!)
                }
                if req.url?.absoluteString.contains("/v1beta/files/trim") == true {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                return nil
            }
        ]
        let trimTranscriber = GeminiTranscriber(apiKey: "  test-key-trim  ", settings: GeminiProviderSettings(), session: session)
        let trimRes = try await trimTranscriber.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
        XCTAssertEqual(trimRes.text, "trim ok")
        for req in AcceptanceMockURLProtocol.log {
            let headers = req.allHTTPHeaderFields ?? [:]
            for (k, v) in headers { XCTAssertFalse(v.contains("test-key-trim") && k.lowercased() == "authorization") }
            if let b = req.httpBody, let s = String(data: b, encoding: .utf8) { XCTAssertFalse(s.contains("test-key-trim")) }
        }
    }
}

extension ValidationResult {
    fileprivate var isIncompatible: Bool {
        if case .incompatible = self { return true }
        return false
    }
}

private func embeddedBase64MP3() -> String { return mp3B64 }
private func embeddedBase64M4A() -> String { return m4aB64 }
private func embeddedBase64AAC() -> String { return aacB64 }

private let mp3B64 = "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"
private let m4aB64 = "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"
private let aacB64 = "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"
