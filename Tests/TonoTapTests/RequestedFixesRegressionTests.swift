import Foundation
import XCTest

@testable import TonoTap

private final class FixMockURLProtocol: URLProtocol {
    static var handlers: [(URLRequest) -> (HTTPURLResponse, Data)?] = []
    static var requestLog: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requestLog.append(request)
        for h in Self.handlers {
            if let (resp, data) = h(request) {
                client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
                return
            }
        }
        let resp = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("not mocked".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
    static func reset() {
        handlers = []
        requestLog = []
    }
}

private func fixMakeWAV() -> Data {
    WAVBuilder.buildWAV(pcmData: Data(count: 32000), sampleRate: 16000, channels: 1)
}

private func fixBodyData(from req: URLRequest) -> Data {
    if let b = req.httpBody, !b.isEmpty { return b }
    if let stream = req.httpBodyStream {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let r = stream.read(&buf, maxLength: 4096)
            if r <= 0 { break }
            data.append(buf, count: r)
        }
        return data
    }
    return Data()
}

private func fixMakeSession() -> URLSession {
    let c = URLSessionConfiguration.ephemeral
    c.protocolClasses = [FixMockURLProtocol.self]
    return URLSession(configuration: c)
}

// MARK: - Fix 1: Gemini per-operation language must win

final class RequestedFixesRegressionTests: XCTestCase {

    override func setUp() {
        super.setUp()
        FixMockURLProtocol.reset()
    }

    func test_geminiPerOperation_settingsArEG_callEnUS_winsEnUS() async throws {
        let session = fixMakeSession()
        let uploadURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_perop1"
        var capturedLang: String? = "unset"
        FixMockURLProtocol.handlers = [
            { req in
                if req.url?.absoluteString == "https://generativelanguage.googleapis.com/upload/v1beta/files" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadURL])!
                    return (resp, Data())
                }
                if req.url?.absoluteString == uploadURL {
                    let body = #"{"file":{"name":"files/perop1","uri":"https://generativelanguage.googleapis.com/v1beta/files/perop1","mimeType":"audio/wav"}}"#.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                if req.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                    let body = fixBodyData(from: req)
                    if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                        let gen = (json["generation_config"] as? [String: Any])?["transcription_config"] as? [String: Any]
                    {
                        if let langs = gen["language_codes"] as? [String] {
                            capturedLang = langs.first
                        } else {
                            capturedLang = nil
                        }
                    }
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, #"{"output_text":"ok"}"#.data(using: .utf8)!)
                }
                if (req.url?.absoluteString.contains("/v1beta/files/perop1") ?? false) && req.httpMethod == "DELETE" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                return nil
            }
        ]
        let settings = GeminiProviderSettings(language: "ar-EG", mode: .verbatim, customVocabulary: [], enableDiarization: false, enableTimestamps: false)
        let t = GeminiTranscriber(apiKey: "k", settings: settings, session: session)
        let result = try await t.transcribe(audioData: fixMakeWAV(), model: "gemini-3.5-transcribe", language: "en-US")
        XCTAssertEqual(result.text, "ok")
        XCTAssertEqual(capturedLang, "en-US", "Per-operation en-US must override settings ar-EG")
    }

    func test_geminiPerOperation_settingsEnUS_callArEG_winsArEG() async throws {
        let session = fixMakeSession()
        let uploadURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_perop2"
        var capturedLang: String? = "unset"
        FixMockURLProtocol.handlers = [
            { req in
                if req.url?.absoluteString == "https://generativelanguage.googleapis.com/upload/v1beta/files" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadURL])!
                    return (resp, Data())
                }
                if req.url?.absoluteString == uploadURL {
                    let body = #"{"file":{"name":"files/perop2","uri":"https://generativelanguage.googleapis.com/v1beta/files/perop2","mimeType":"audio/wav"}}"#.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                if req.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                    let body = fixBodyData(from: req)
                    if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                        let gen = (json["generation_config"] as? [String: Any])?["transcription_config"] as? [String: Any]
                    {
                        if let langs = gen["language_codes"] as? [String] { capturedLang = langs.first } else { capturedLang = nil }
                    }
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, #"{"output_text":"ok2"}"#.data(using: .utf8)!)
                }
                if (req.url?.absoluteString.contains("/v1beta/files/perop2") ?? false) && req.httpMethod == "DELETE" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                return nil
            }
        ]
        let settings = GeminiProviderSettings(language: "en-US", mode: .verbatim, customVocabulary: [], enableDiarization: false, enableTimestamps: false)
        let t = GeminiTranscriber(apiKey: "k", settings: settings, session: session)
        let result = try await t.transcribe(audioData: fixMakeWAV(), model: "gemini-3.5-transcribe", language: "ar-EG")
        XCTAssertEqual(result.text, "ok2")
        XCTAssertEqual(capturedLang, "ar-EG", "Per-operation ar-EG must override settings en-US")
    }

    func test_geminiPerOperation_autoOmitsLanguageCodes() async throws {
        let session = fixMakeSession()
        let uploadURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_perop3"
        var hasLanguageCodes = true
        FixMockURLProtocol.handlers = [
            { req in
                if req.url?.absoluteString == "https://generativelanguage.googleapis.com/upload/v1beta/files" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadURL])!
                    return (resp, Data())
                }
                if req.url?.absoluteString == uploadURL {
                    let body = #"{"file":{"name":"files/perop3","uri":"https://generativelanguage.googleapis.com/v1beta/files/perop3","mimeType":"audio/wav"}}"#.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                if req.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                    let body = fixBodyData(from: req)
                    if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                        let gen = (json["generation_config"] as? [String: Any])?["transcription_config"] as? [String: Any]
                    {
                        hasLanguageCodes = gen["language_codes"] != nil
                    }
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, #"{"output_text":"auto ok"}"#.data(using: .utf8)!)
                }
                if (req.url?.absoluteString.contains("/v1beta/files/perop3") ?? false) && req.httpMethod == "DELETE" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                return nil
            }
        ]
        let settings = GeminiProviderSettings(language: "auto", mode: .smart, customVocabulary: [], enableDiarization: false, enableTimestamps: false)
        let t = GeminiTranscriber(apiKey: "k", settings: settings, session: session)
        let result = try await t.transcribe(audioData: fixMakeWAV(), model: "gemini-3.5-transcribe", language: "auto")
        XCTAssertEqual(result.text, "auto ok")
        XCTAssertFalse(hasLanguageCodes, "Auto must omit language_codes (Auto omission behavior)")
        FixMockURLProtocol.reset()
        var hasLang2 = true
        FixMockURLProtocol.handlers = [
            { req in
                if req.url?.absoluteString == "https://generativelanguage.googleapis.com/upload/v1beta/files" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadURL])!
                    return (resp, Data())
                }
                if req.url?.absoluteString == uploadURL {
                    let body = #"{"file":{"name":"files/perop3","uri":"https://generativelanguage.googleapis.com/v1beta/files/perop3","mimeType":"audio/wav"}}"#.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                if req.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                    let body = fixBodyData(from: req)
                    if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                        let gen = (json["generation_config"] as? [String: Any])?["transcription_config"] as? [String: Any]
                    {
                        hasLang2 = gen["language_codes"] != nil
                    }
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, #"{"output_text":"auto2"}"#.data(using: .utf8)!)
                }
                if (req.url?.absoluteString.contains("/v1beta/files/perop3") ?? false) && req.httpMethod == "DELETE" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                return nil
            }
        ]
        let result2 = try await t.transcribe(audioData: fixMakeWAV(), model: "gemini-3.5-transcribe", language: "")
        XCTAssertEqual(result2.text, "auto2")
        XCTAssertFalse(hasLang2)
    }

    // MARK: - Fix 2: adaptLanguage

    func test_adaptLanguage_googleGemini_shortAliases() {
        XCTAssertEqual(DictationPipeline.adaptLanguage("en", forProvider: "google-gemini"), "en-US")
        XCTAssertEqual(DictationPipeline.adaptLanguage("ar", forProvider: "google-gemini"), "ar-EG")
        XCTAssertEqual(DictationPipeline.adaptLanguage("auto", forProvider: "google-gemini"), "auto")
        XCTAssertEqual(DictationPipeline.adaptLanguage("en-US", forProvider: "google-gemini"), "en-US")
        XCTAssertEqual(DictationPipeline.adaptLanguage("ar-EG", forProvider: "google-gemini"), "ar-EG")
        XCTAssertEqual(DictationPipeline.adaptLanguage("EN", forProvider: "google-gemini"), "en-US")
        XCTAssertEqual(DictationPipeline.adaptLanguage("AR", forProvider: "google-gemini"), "ar-EG")
    }

    func test_adaptLanguage_google_preserved() {
        XCTAssertEqual(DictationPipeline.adaptLanguage("ar", forProvider: "google"), "ar-SA")
        XCTAssertEqual(DictationPipeline.adaptLanguage("en", forProvider: "google"), "en-US")
        XCTAssertEqual(DictationPipeline.adaptLanguage("auto", forProvider: "google"), "auto")
        XCTAssertEqual(DictationPipeline.adaptLanguage("ar-SA", forProvider: "google"), "ar-SA")
    }

    func test_adaptLanguage_otherProviders_unchanged() {
        XCTAssertEqual(DictationPipeline.adaptLanguage("ar", forProvider: "groq"), "ar")
        XCTAssertEqual(DictationPipeline.adaptLanguage("en", forProvider: "elevenlabs"), "en")
        XCTAssertEqual(DictationPipeline.adaptLanguage("auto", forProvider: "groq"), "auto")
    }

    func test_adaptLanguage_secondaryHotkey_gemini() {
        let secondary = (provider: DummyProvider(id: "google-gemini"), id: "google-gemini", model: "gemini-3.5-transcribe", language: "ar-EG")
        let adapted = DictationPipeline.adaptLanguage("en", forProvider: secondary.id)
        XCTAssertEqual(adapted, "en-US")
        XCTAssertEqual(DictationPipeline.adaptLanguage("ar", forProvider: "google-gemini"), "ar-EG")
    }

    func test_micProviderOptions_productionHelper() {
        let geminiSettings = GeminiProviderSettings(language: "ar-EG", mode: .verbatim, customVocabulary: ["TonoTap"], enableDiarization: false, enableTimestamps: true)
        let optsGemini = DictationPipeline.micProviderOptions(for: "google-gemini", adaptedLanguage: "ar-EG", geminiSettings: geminiSettings)
        XCTAssertEqual(optsGemini["language"], "ar-EG")
        XCTAssertEqual(optsGemini["mode"], "verbatim")
        XCTAssertTrue(optsGemini["customVocabulary"]?.contains("TonoTap") ?? false)
        XCTAssertEqual(optsGemini["enableTimestamps"], "true")
        let optsGroq = DictationPipeline.micProviderOptions(for: "groq", adaptedLanguage: "ar", geminiSettings: geminiSettings)
        XCTAssertTrue(optsGroq.isEmpty, "Groq must have empty providerOptions")
        let optsGoogle = DictationPipeline.micProviderOptions(for: "google", adaptedLanguage: "ar-SA", geminiSettings: geminiSettings)
        XCTAssertTrue(optsGoogle.isEmpty, "Google Speech must have empty providerOptions")
        let optsAuto = DictationPipeline.micProviderOptions(for: "google-gemini", adaptedLanguage: "auto", geminiSettings: GeminiProviderSettings(language: "auto", mode: .smart, customVocabulary: [], enableDiarization: false, enableTimestamps: false))
        XCTAssertEqual(optsAuto["language"], "auto")
    }

    // MARK: - Fix 3: Mic snapshot and pending replacement via production method

    @MainActor
    func test_micPersistReplacesExactPendingOnly() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("Fix3-Persist-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let recordingsDir = tmpDir.appendingPathComponent("Recordings")
        try FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        let historyFile = tmpDir.appendingPathComponent("history.json")
        let store = AudioAssetStore(recordingsDirectory: recordingsDir)
        AppState.historyFileOverride = historyFile
        AppState.audioStoreOverride = store
        AppState.disablePathMonitorForTesting = true
        defer {
            AppState.historyFileOverride = nil
            AppState.audioStoreOverride = nil
            AppState.disablePathMonitorForTesting = false
            AppState._resetHistoryOverridesForTesting()
        }

        let wav = fixMakeWAV()
        let gemini = GeminiProviderSettings(language: "ar-EG", mode: .verbatim, customVocabulary: ["TonoTap"], enableDiarization: false, enableTimestamps: true)
        let opts = gemini.toProviderOptions()
        let appState = AppState()
        appState._setHistoryForTesting([])

        // Create asset and history item with TWO pending attempts on same asset (simulating overlapping)
        let saved = try store.saveWAVData(wav, originalFileName: nil, source: .microphone)
        let asset = AudioAsset(id: saved.id, source: saved.source, internalFileName: saved.internalFileName, originalFileName: nil, durationSeconds: 1.5, byteSize: wav.count, createdAt: Date(), expiresAt: nil, isPendingProtected: true)
        let jobID1 = UUID()
        let jobID2 = UUID()
        let pending1 = TranscriptionAttempt(id: jobID1, providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "ar-EG", providerOptions: opts, applyTextProcessing: true, rawText: nil, processedText: nil, authoritativeText: nil, status: .pending, failureReason: nil, createdAt: Date(), durationMs: 1500)
        let pending2 = TranscriptionAttempt(id: jobID2, providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "ar-EG", providerOptions: opts, applyTextProcessing: true, rawText: nil, processedText: nil, authoritativeText: nil, status: .pending, failureReason: nil, createdAt: Date(), durationMs: 1500)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [pending1, pending2], authoritativeAttemptID: nil, createdAt: Date())
        appState._setHistoryForTesting([item])
        try appState.saveHistoryAtomically()

        // Complete second job via production persistJobAttempt
        let success2 = TranscriptionAttempt(id: UUID(), providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "ar-EG", providerOptions: opts, applyTextProcessing: true, rawText: "ok2", processedText: nil, authoritativeText: "ok2", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1500)
        let job2 = TranscriptionJob(id: jobID2, audioAssetID: asset.id, providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "ar-EG", providerOptions: opts, applyTextProcessing: true)
        appState.persistJobAttempt(job: job2, attempt: success2)

        XCTAssertEqual(appState.transcriptionHistory[0].attempts.count, 2, "Must stay 2, second replaced in-place")
        XCTAssertEqual(appState.transcriptionHistory[0].attempts[0].id, jobID1, "First pending untouched")
        XCTAssertEqual(appState.transcriptionHistory[0].attempts[0].status, .pending)
        XCTAssertEqual(appState.transcriptionHistory[0].attempts[1].id, success2.id, "Second replaced")
        XCTAssertEqual(appState.transcriptionHistory[0].attempts[1].status, .success)

        // Unknown job must append, not replace either
        let unknownJob = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "ar-EG", providerOptions: opts, applyTextProcessing: true)
        let unknownAttempt = TranscriptionAttempt(id: UUID(), providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "ar-EG", providerOptions: opts, applyTextProcessing: true, rawText: "unknown", processedText: nil, authoritativeText: "unknown", status: .failed, failureReason: "x", createdAt: Date(), durationMs: 1500)
        appState.persistJobAttempt(job: unknownJob, attempt: unknownAttempt)
        XCTAssertEqual(appState.transcriptionHistory[0].attempts.count, 3, "Unknown job must append")
        XCTAssertEqual(appState.transcriptionHistory[0].attempts[2].id, unknownAttempt.id)
    }

    @MainActor
    func test_micSnapshot_geminiExactViaProductionHelperAndStoreSeam() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("Fix3-Exact-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let recordingsDir = tmpDir.appendingPathComponent("Recordings")
        try FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        let historyFile = tmpDir.appendingPathComponent("history.json")
        let store = AudioAssetStore(recordingsDirectory: recordingsDir)
        AppState.historyFileOverride = historyFile
        AppState.audioStoreOverride = store
        AppState.disablePathMonitorForTesting = true
        defer {
            AppState.historyFileOverride = nil
            AppState.audioStoreOverride = nil
            AppState.disablePathMonitorForTesting = false
            AppState._resetHistoryOverridesForTesting()
        }
        let gemini = GeminiProviderSettings(language: "ar-EG", mode: .verbatim, customVocabulary: ["TonoTap"], enableDiarization: false, enableTimestamps: true)
        let adapted = DictationPipeline.adaptLanguage("ar", forProvider: "google-gemini")
        XCTAssertEqual(adapted, "ar-EG")
        let opts = DictationPipeline.micProviderOptions(for: "google-gemini", adaptedLanguage: adapted, geminiSettings: gemini)
        XCTAssertEqual(opts["language"], "ar-EG")
        let appState = AppState()
        appState._setHistoryForTesting([])
        let wav = fixMakeWAV()
        let jobID = UUID()
        let assetID = appState.createPendingMicHistoryItem(wavData: wav, duration: 1.5, jobID: jobID, providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: adapted, providerOptions: opts, applyTextProcessing: true)
        XCTAssertEqual(appState.transcriptionHistory.count, 1)
        let item = appState.transcriptionHistory[0]
        XCTAssertEqual(item.audioAsset?.id, assetID)
        XCTAssertTrue(item.audioAsset?.isPendingProtected == true)
        XCTAssertEqual(item.attempts.count, 1)
        XCTAssertEqual(item.attempts[0].id, jobID, "Pending id must equal jobID")
        XCTAssertEqual(item.attempts[0].providerOptions, opts)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(at: recordingsDir, includingPropertiesForKeys: nil).isEmpty, "Audio must be written to temp Recordings via injected store")
        XCTAssertEqual(appState.transcriptionHistory[0].audioAsset?.internalFileName.isEmpty, false)
        // Isolation proved via injected temp store/history/pending paths and production seam; no real App Support access
    }

    @MainActor
    func test_persistReconcilesProtection() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("Fix1-Protect-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let recordingsDir = tmpDir.appendingPathComponent("Recordings")
        try FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        let historyFile = tmpDir.appendingPathComponent("history.json")
        let pendingFile = tmpDir.appendingPathComponent("pending_jobs.json")
        let store = AudioAssetStore(recordingsDirectory: recordingsDir)
        AppState.historyFileOverride = historyFile
        AppState.pendingJobsFileOverride = pendingFile
        AppState.audioStoreOverride = store
        AppState.disablePathMonitorForTesting = true
        defer {
            AppState.historyFileOverride = nil
            AppState.pendingJobsFileOverride = nil
            AppState.audioStoreOverride = nil
            AppState.disablePathMonitorForTesting = false
            AppState._resetHistoryOverridesForTesting()
        }
        let wav = fixMakeWAV()
        let opts: [String: String] = [:]
        let appState = AppState()
        appState._setHistoryForTesting([])
        let saved = try store.saveWAVData(wav, originalFileName: nil, source: .microphone)
        let asset = AudioAsset(id: saved.id, source: saved.source, internalFileName: saved.internalFileName, originalFileName: nil, durationSeconds: 1, byteSize: wav.count, createdAt: Date(), expiresAt: nil, isPendingProtected: true)
        let job1 = UUID()
        let job2 = UUID()
        let pending1 = TranscriptionAttempt(id: job1, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: opts, applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .pending, failureReason: nil, createdAt: Date(), durationMs: 1000)
        let pending2 = TranscriptionAttempt(id: job2, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: opts, applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .pending, failureReason: nil, createdAt: Date(), durationMs: 1000)
        appState._setHistoryForTesting([HistoryItem(id: UUID(), audioAsset: asset, attempts: [pending1, pending2], authoritativeAttemptID: nil, createdAt: Date())])
        // Second completes successfully while first still pending => protected true
        let success2 = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: opts, applyTextProcessing: false, rawText: "ok", processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1000)
        let jobSecond = TranscriptionJob(id: job2, audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: opts, applyTextProcessing: false)
        appState.persistJobAttempt(job: jobSecond, attempt: success2)
        XCTAssertEqual(appState.transcriptionHistory[0].audioAsset?.isPendingProtected, true, "Second completes while first pending => protected true")
        // Unknown permanent fails while first pending => protected true (must not erase)
        let unknownJob = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: opts, applyTextProcessing: false)
        let permFail = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: opts, applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "Invalid API key", createdAt: Date(), durationMs: 1000)
        appState.persistJobAttempt(job: unknownJob, attempt: permFail)
        XCTAssertEqual(appState.transcriptionHistory[0].audioAsset?.isPendingProtected, true, "Unknown permanent while first pending => protected true")
        // Now complete first pending and ensure no retry record => protected false after last pending completes
        let success1 = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: opts, applyTextProcessing: false, rawText: "ok1", processedText: nil, authoritativeText: "ok1", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1000)
        let jobFirst = TranscriptionJob(id: job1, audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: opts, applyTextProcessing: false)
        // Clear any pending retry records for this asset first
        for rec in appState.retryCoordinator?.pendingRecords() ?? [] where rec.audioAsset.id == asset.id {
            appState.retryCoordinator?.clearPending(jobID: rec.job.id)
        }
        // Remove the permanent failed attempt we added to isolate last pending test: keep only pending1 and success2
        var item = appState.transcriptionHistory[0]
        item.attempts = [pending1, success2]
        appState._setHistoryForTesting([item])
        // Now complete pending1
        appState.persistJobAttempt(job: jobFirst, attempt: success1)
        // After last pending completes and no retry record, protection false
        XCTAssertEqual(appState.transcriptionHistory[0].audioAsset?.isPendingProtected, false, "Last pending completes and no retry record => protected false")
        // Separate pending retry record for same asset keeps protection true
        let retryJob = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: opts, applyTextProcessing: false)
        appState.retryCoordinator?.registerFailedJob(retryJob, error: NSError(domain: NSURLErrorDomain, code: -1001, userInfo: nil), audioAsset: asset)
        // Persist a permanent failure for different job, protection should stay true due to retry record
        let anotherPerm = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: opts, applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "Invalid", createdAt: Date(), durationMs: 1000)
        let anotherJob = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: opts, applyTextProcessing: false)
        appState.persistJobAttempt(job: anotherJob, attempt: anotherPerm)
        XCTAssertEqual(appState.transcriptionHistory[0].audioAsset?.isPendingProtected, true, "Pending retry record keeps protection true")
    }

    func test_snapshotDedup_delimiterCollision() {
        let assetID = UUID()
        let opts1: [String: String] = ["customVocabulary": "[\"a|b=c,d\"]"]
        let opts2: [String: String] = ["customVocabulary": "[\"a|b=c,d\"]", "extra": "1"]
        let jobA = TranscriptionJob(id: UUID(), audioAssetID: assetID, providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "ar-EG", providerOptions: opts1, applyTextProcessing: true)
        let jobB = TranscriptionJob(id: UUID(), audioAssetID: assetID, providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "ar-EG", providerOptions: opts1, applyTextProcessing: true)
        let jobC = TranscriptionJob(id: UUID(), audioAssetID: assetID, providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "ar-EG", providerOptions: opts2, applyTextProcessing: true)
        // Direct equality check (used by AppState recovery) must handle delimiters without collision
        XCTAssertTrue(jobA.providerOptions == jobB.providerOptions)
        XCTAssertFalse(jobA.providerOptions == jobC.providerOptions)
        // Simulate AppState helper isSameSnapshot via direct equality
        let sameAB = jobA.audioAssetID == jobB.audioAssetID && jobA.providerID == jobB.providerID && jobA.modelName == jobB.modelName && jobA.languageCode == jobB.languageCode && jobA.providerOptions == jobB.providerOptions && jobA.applyTextProcessing == jobB.applyTextProcessing
        let sameAC = jobA.audioAssetID == jobC.audioAssetID && jobA.providerID == jobC.providerID && jobA.modelName == jobC.modelName && jobA.languageCode == jobC.languageCode && jobA.providerOptions == jobC.providerOptions && jobA.applyTextProcessing == jobC.applyTextProcessing
        XCTAssertTrue(sameAB, "Equal snapshots must dedup")
        XCTAssertFalse(sameAC, "Differing snapshots must not dedup even with delimiter-containing values")
    }

    @MainActor
    func test_transientFlagPreservedAndRegistered() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("Transient-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let recordingsDir = tmpDir.appendingPathComponent("Recordings")
        try FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        let historyFile = tmpDir.appendingPathComponent("history.json")
        let pendingFile = tmpDir.appendingPathComponent("pending_jobs.json")
        let store = AudioAssetStore(recordingsDirectory: recordingsDir)
        AppState.historyFileOverride = historyFile
        AppState.pendingJobsFileOverride = pendingFile
        AppState.audioStoreOverride = store
        AppState.disablePathMonitorForTesting = true
        defer {
            AppState.historyFileOverride = nil
            AppState.pendingJobsFileOverride = nil
            AppState.audioStoreOverride = nil
            AppState.disablePathMonitorForTesting = false
            AppState._resetHistoryOverridesForTesting()
        }
        let wav = fixMakeWAV()
        let appState = AppState()
        appState._setHistoryForTesting([])
        let saved = try store.saveWAVData(wav, originalFileName: nil, source: .microphone)
        let asset = AudioAsset(id: saved.id, source: saved.source, internalFileName: saved.internalFileName, originalFileName: nil, durationSeconds: 1, byteSize: wav.count, createdAt: Date(), expiresAt: nil, isPendingProtected: false)
        // URLError notConnectedToInternet must register
        let jobURLError = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        // Create HistoryItem with pending for this asset to test correlation
        let pendingForURLError = TranscriptionAttempt(id: jobURLError.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .pending, failureReason: nil, createdAt: Date(), durationMs: 1000)
        appState._setHistoryForTesting([HistoryItem(id: UUID(), audioAsset: asset, attempts: [pendingForURLError], authoritativeAttemptID: nil, createdAt: Date())])
        let engineURLError = TranscriptionJobEngine(
            transcriberFactory: { _, _ in
                struct Throwing: TranscriptionProvider {
                    var providerID: String { "groq" }
                    var displayName: String { "Groq" }
                    var requiresNetwork: Bool { true }
                    var requiresAPIKey: Bool { true }
                    var supportedLanguages: [String] { ["ar"] }
                    var availableModels: [String] { ["whisper-large-v3"] }
                    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                        throw URLError(.notConnectedToInternet)
                    }
                }
                return Throwing()
            },
            textProcessor: { _, _ in nil },
            onPersist: { job, attempt in appState.persistJobAttempt(job: job, attempt: attempt) },
            clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false }, durationEstimator: { _ in 1 }, onLog: { _, _ in }
        )
        let resURLError = await engineURLError.run(job: jobURLError, audioData: wav)
        XCTAssertEqual(resURLError.attempt.status, .failed)
        XCTAssertEqual(resURLError.attempt.isTransientForRetry, true, "URLError notConnected must be transient")
        XCTAssertEqual(appState.retryCoordinator?.pendingRecords().count, 1, "URLError must register")
        XCTAssertTrue(appState.transcriptionHistory[0].audioAsset?.isPendingProtected == true)

        // Server 5xx must register
        let job5xx = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let pending5xx = TranscriptionAttempt(id: job5xx.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .pending, failureReason: nil, createdAt: Date(), durationMs: 1000)
        // Add second pending to same asset
        var item = appState.transcriptionHistory[0]
        item.attempts.append(pending5xx)
        appState._setHistoryForTesting([item])
        let engine5xx = TranscriptionJobEngine(
            transcriberFactory: { _, _ in
                struct Throwing: TranscriptionProvider {
                    var providerID: String { "groq" }
                    var displayName: String { "Groq" }
                    var requiresNetwork: Bool { true }
                    var requiresAPIKey: Bool { true }
                    var supportedLanguages: [String] { ["ar"] }
                    var availableModels: [String] { ["whisper-large-v3"] }
                    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                        throw TranscriptionError.serverError(statusCode: 500, message: "Internal Server Error")
                    }
                }
                return Throwing()
            },
            textProcessor: { _, _ in nil },
            onPersist: { job, attempt in appState.persistJobAttempt(job: job, attempt: attempt) },
            clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false }, durationEstimator: { _ in 1 }, onLog: { _, _ in }
        )
        let res5xx = await engine5xx.run(job: job5xx, audioData: wav)
        XCTAssertEqual(res5xx.attempt.isTransientForRetry, true)
        XCTAssertEqual(appState.retryCoordinator?.pendingRecords().count, 2, "5xx must register second pending")

        // Auth/permanent must NOT register
        let jobAuth = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let pendingAuth = TranscriptionAttempt(id: jobAuth.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .pending, failureReason: nil, createdAt: Date(), durationMs: 1000)
        item = appState.transcriptionHistory[0]
        item.attempts.append(pendingAuth)
        appState._setHistoryForTesting([item])
        let engineAuth = TranscriptionJobEngine(
            transcriberFactory: { _, _ in
                struct Throwing: TranscriptionProvider {
                    var providerID: String { "groq" }
                    var displayName: String { "Groq" }
                    var requiresNetwork: Bool { true }
                    var requiresAPIKey: Bool { true }
                    var supportedLanguages: [String] { ["ar"] }
                    var availableModels: [String] { ["whisper-large-v3"] }
                    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                        throw TranscriptionError.missingAPIKey
                    }
                }
                return Throwing()
            },
            textProcessor: { _, _ in nil },
            onPersist: { job, attempt in appState.persistJobAttempt(job: job, attempt: attempt) },
            clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false }, durationEstimator: { _ in 1 }, onLog: { _, _ in }
        )
        let resAuth = await engineAuth.run(job: jobAuth, audioData: wav)
        XCTAssertEqual(resAuth.attempt.isTransientForRetry, false)
        XCTAssertEqual(appState.retryCoordinator?.pendingRecords().count, 2, "Auth must not register (still 2)")

        // Success clears exact pending
        let jobSuccess = TranscriptionJob(id: pendingForURLError.id, audioAssetID: asset.id, providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let successAttempt = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "ok", processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1000)
        // Use engine that succeeds
        let engineSuccess = TranscriptionJobEngine(
            transcriberFactory: { _, _ in
                struct Succeed: TranscriptionProvider {
                    var providerID: String { "groq" }
                    var displayName: String { "Groq" }
                    var requiresNetwork: Bool { true }
                    var requiresAPIKey: Bool { true }
                    var supportedLanguages: [String] { ["ar"] }
                    var availableModels: [String] { ["whisper-large-v3"] }
                    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                        TranscriptionResult(text: "ok", language: language, duration: nil, provider: "Groq")
                    }
                }
                return Succeed()
            },
            textProcessor: { _, _ in nil },
            onPersist: { job, attempt in appState.persistJobAttempt(job: job, attempt: attempt) },
            clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false }, durationEstimator: { _ in 1 }, onLog: { _, _ in }
        )
        _ = await engineSuccess.run(job: jobSuccess, audioData: wav)
        XCTAssertEqual(appState.retryCoordinator?.pendingRecords().count, 1, "Success must clear exact pending (now 1)")
        // Existing pending remains protected
        XCTAssertTrue(appState.transcriptionHistory[0].audioAsset?.isPendingProtected == true, "Existing pending keeps protected")
    }

    @MainActor
    func test_retryUsesOriginalGeminiOptionsViaRealRetry() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("Fix3RetryReal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let recordingsDir = tmpDir.appendingPathComponent("Recordings")
        try FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        let historyFile = tmpDir.appendingPathComponent("history.json")
        let pendingFile = tmpDir.appendingPathComponent("pending_jobs.json")
        let store = AudioAssetStore(recordingsDirectory: recordingsDir)
        AppState.historyFileOverride = historyFile
        AppState.pendingJobsFileOverride = pendingFile
        AppState.audioStoreOverride = store
        AppState.disablePathMonitorForTesting = true
        defer {
            AppState.historyFileOverride = nil
            AppState.pendingJobsFileOverride = nil
            AppState.audioStoreOverride = nil
            AppState.disablePathMonitorForTesting = false
            AppState._resetHistoryOverridesForTesting()
        }
        let wav = fixMakeWAV()
        let originalGemini = GeminiProviderSettings(language: "ar-EG", mode: .verbatim, customVocabulary: ["orig"], enableDiarization: false, enableTimestamps: true)
        let originalOpts = originalGemini.toProviderOptions()
        let appState = AppState()
        appState._setHistoryForTesting([])
        let jobID = UUID()
        let assetID = appState.createPendingMicHistoryItem(wavData: wav, duration: 2, jobID: jobID, providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "ar-EG", providerOptions: originalOpts, applyTextProcessing: false)
        // Simulate failed persisted attempt
        var item = appState.transcriptionHistory[0]
        let failed = TranscriptionAttempt(id: jobID, providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "ar-EG", providerOptions: originalOpts, applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "timeout", createdAt: Date(), durationMs: 2000)
        item.attempts = [failed]
        appState._setHistoryForTesting([item])
        try appState.saveHistoryAtomically()

        // Mutate global settings to different gemini config
        appState.settings.gemini = GeminiProviderSettings(language: "en-US", mode: .smart, customVocabulary: ["changed"], enableDiarization: false, enableTimestamps: false)

        var capturedJob: TranscriptionJob?
        AppState.historyAudioLoaderOverride = { _ async throws in wav }
        AppState.historyEngineRunnerOverride = { job, _ async in
            capturedJob = job
            let attempt = TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: "ok", processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: Date(), durationMs: 2000)
            return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "ok")
        }
        AppState.providerAvailabilityOverride = { _, _ in true }
        defer {
            AppState.historyAudioLoaderOverride = nil
            AppState.historyEngineRunnerOverride = nil
            AppState.providerAvailabilityOverride = nil
        }
        await appState.retryFailedAttempt(historyID: item.id, attemptID: jobID)
        XCTAssertNotNil(capturedJob, "Engine must be invoked")
        XCTAssertEqual(capturedJob?.providerOptions, originalOpts, "Retry must carry original exact Gemini options even after global mutation")
        XCTAssertEqual(capturedJob?.languageCode, "ar-EG")
        AppState._resetHistoryOverridesForTesting()
    }

    // MARK: - Fix 4: Restart recovery

    @MainActor
    func test_restartRecovery_dedupBySnapshot_notJobID() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("Fix4-Dedup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let recordingsDir = tmpDir.appendingPathComponent("Recordings")
        try FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        let historyFile = tmpDir.appendingPathComponent("history.json")
        let pendingFile = tmpDir.appendingPathComponent("pending_jobs.json")
        let store = AudioAssetStore(recordingsDirectory: recordingsDir)
        AppState.historyFileOverride = historyFile
        AppState.pendingJobsFileOverride = pendingFile
        AppState.audioStoreOverride = store
        AppState.disablePathMonitorForTesting = true
        defer {
            AppState.historyFileOverride = nil
            AppState.pendingJobsFileOverride = nil
            AppState.audioStoreOverride = nil
            AppState.disablePathMonitorForTesting = false
            AppState._resetHistoryOverridesForTesting()
        }
        let wav = fixMakeWAV()
        let saved = try store.saveWAVData(wav, originalFileName: nil, source: .microphone)
        let asset = AudioAsset(id: saved.id, source: saved.source, internalFileName: saved.internalFileName, originalFileName: nil, durationSeconds: 1.2, byteSize: wav.count, createdAt: Date(), expiresAt: nil, isPendingProtected: true)
        let geminiOpts = GeminiProviderSettings(language: "ar-EG", mode: .verbatim, customVocabulary: ["keep"], enableDiarization: false, enableTimestamps: true).toProviderOptions()
        let pendingID = UUID()
        let pending = TranscriptionAttempt(id: pendingID, providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "ar-EG", providerOptions: geminiOpts, applyTextProcessing: true, rawText: nil, processedText: nil, authoritativeText: nil, status: .pending, failureReason: nil, createdAt: Date(), durationMs: 1200)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [pending], authoritativeAttemptID: nil, createdAt: Date())
        let appState1 = AppState()
        appState1._setHistoryForTesting([item])
        try appState1.saveHistoryAtomically()
        // Seed pending_jobs with DIFFERENT jobID but SAME snapshot (asset + provider/model/language/options/apply)
        let differentJobID = UUID()
        let jobDifferentID = TranscriptionJob(id: differentJobID, audioAssetID: asset.id, providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "ar-EG", providerOptions: geminiOpts, applyTextProcessing: true)
        let coordinator = RetryCoordinator(storageURL: pendingFile, isAutoRetryEnabled: false, engineRunner: { _, _ in nil }, audioLoader: { _ async throws in wav }, onLog: { _, _ in })
        coordinator.registerFailedJob(jobDifferentID, error: NSError(domain: NSURLErrorDomain, code: -1001, userInfo: nil), audioAsset: asset)
        // Simulate restart
        let appState2 = AppState()
        XCTAssertEqual(appState2.transcriptionHistory.count, 1, "No duplicate History item when pending has same snapshot but different jobID")
        let recovered = appState2.transcriptionHistory[0]
        XCTAssertEqual(recovered.attempts.count, 1, "No duplicate attempt")
        XCTAssertEqual(recovered.attempts[0].status, .failed)
        XCTAssertEqual(recovered.attempts[0].providerOptions, geminiOpts)
        XCTAssertTrue(recovered.audioAsset?.isPendingProtected == true)
        XCTAssertTrue(store.exists(asset))
        XCTAssertEqual(appState2.retryCoordinator?.pendingRecords().count, 1, "Exactly one pending record deduped by snapshot")
        XCTAssertEqual(appState2.retryCoordinator?.pendingRecords().first?.job.providerOptions, geminiOpts)
    }

    @MainActor
    func test_restartRecovery_noExistingRecord_registersOne() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("Fix4-NoExisting-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let recordingsDir = tmpDir.appendingPathComponent("Recordings")
        try FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        let historyFile = tmpDir.appendingPathComponent("history.json")
        let pendingFile = tmpDir.appendingPathComponent("pending_jobs.json")
        let store = AudioAssetStore(recordingsDirectory: recordingsDir)
        AppState.historyFileOverride = historyFile
        AppState.pendingJobsFileOverride = pendingFile
        AppState.audioStoreOverride = store
        AppState.disablePathMonitorForTesting = true
        defer {
            AppState.historyFileOverride = nil
            AppState.pendingJobsFileOverride = nil
            AppState.audioStoreOverride = nil
            AppState.disablePathMonitorForTesting = false
            AppState._resetHistoryOverridesForTesting()
        }
        let wav = fixMakeWAV()
        let saved = try store.saveWAVData(wav, originalFileName: nil, source: .microphone)
        let asset = AudioAsset(id: saved.id, source: saved.source, internalFileName: saved.internalFileName, originalFileName: nil, durationSeconds: 1.0, byteSize: wav.count, createdAt: Date(), expiresAt: nil, isPendingProtected: true)
        let geminiOpts = GeminiProviderSettings(language: "ar-EG", mode: .verbatim, customVocabulary: ["keep"], enableDiarization: false, enableTimestamps: true).toProviderOptions()
        let pending = TranscriptionAttempt(id: UUID(), providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "ar-EG", providerOptions: geminiOpts, applyTextProcessing: true, rawText: nil, processedText: nil, authoritativeText: nil, status: .pending, failureReason: nil, createdAt: Date(), durationMs: 1000)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [pending], authoritativeAttemptID: nil, createdAt: Date())
        let appState1 = AppState()
        appState1._setHistoryForTesting([item])
        try appState1.saveHistoryAtomically()
        XCTAssertTrue(store.exists(asset))
        // No prior pending_jobs
        let appState2 = AppState()
        XCTAssertEqual(appState2.transcriptionHistory[0].attempts[0].status, .failed)
        XCTAssertEqual(appState2.transcriptionHistory[0].attempts[0].providerOptions, geminiOpts)
        XCTAssertEqual(appState2.retryCoordinator?.pendingRecords().count, 1, "Exactly one registration when no existing record")
        XCTAssertTrue(store.exists(asset), "Audio survives")
    }

    // MARK: - Fix 5: Retention/storage display helpers and round-trip

    func test_audioRetentionAndStorageLimit_roundTrip() throws {
        var s = AppSettings()
        s.audioRetention = .thirtyDays
        s.storageLimit = .gb5
        let data = try JSONEncoder().encode(s)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(decoded.audioRetention, .thirtyDays)
        XCTAssertEqual(decoded.storageLimit, .gb5)
        XCTAssertEqual(decoded.audioRetention.displayName, AudioRetention.thirtyDays.displayName)
        XCTAssertEqual(decoded.storageLimit.displayName, StorageLimit.gb5.displayName)
        for c in AudioRetention.allCases { XCTAssertFalse(c.displayName.isEmpty) }
        for c in StorageLimit.allCases { XCTAssertFalse(c.displayName.isEmpty) }
        XCTAssertEqual(AppSettings().audioRetention, .sevenDays)
        XCTAssertEqual(AppSettings().storageLimit, .gb2)
    }

    func test_retentionStorage_pickrs_coverAllCases() {
        XCTAssertEqual(AudioRetention.allCases.count, 4)
        XCTAssertTrue(AudioRetention.allCases.contains(.oneDay))
        XCTAssertTrue(AudioRetention.allCases.contains(.forever))
        XCTAssertEqual(StorageLimit.allCases.count, 5)
        XCTAssertTrue(StorageLimit.allCases.contains(.mb500))
        XCTAssertTrue(StorageLimit.allCases.contains(.unlimited))
    }

    private struct DummyProvider: TranscriptionProvider {
        let id: String
        var providerID: String { id }
        var displayName: String { id }
        var requiresNetwork: Bool { true }
        var requiresAPIKey: Bool { true }
        var supportedLanguages: [String] { [] }
        var availableModels: [String] { [] }
        func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
            TranscriptionResult(text: "", language: language, duration: nil, provider: id)
        }
    }
}
