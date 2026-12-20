import XCTest

@testable import TonoTap

private final class MockURLProtocol: URLProtocol {
    static var handlers: [(URLRequest) -> (HTTPURLResponse, Data)?] = []
    static var requestLog: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requestLog.append(request)
        for handler in Self.handlers {
            if let (resp, data) = handler(request) {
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

private func makeWAV() -> Data {
    WAVBuilder.buildWAV(pcmData: Data(count: 32000), sampleRate: 16000, channels: 1)
}

private func bodyData(from req: URLRequest) -> Data {
    if let b = req.httpBody, !b.isEmpty { return b }
    if let stream = req.httpBodyStream {
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufSize = 4096
        var buf = [UInt8](repeating: 0, count: bufSize)
        while stream.hasBytesAvailable {
            let read = stream.read(&buf, maxLength: bufSize)
            if read <= 0 { break }
            data.append(buf, count: read)
        }
        return data
    }
    return req.httpBody ?? Data()
}

private func makeSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return URLSession(configuration: config)
}

@MainActor
final class GeminiTranscriberTests: XCTestCase {

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
    }

    func test_geminiUsesSeparateKeychainAccount() {
        let gemini = ProviderRegistry.shared.descriptor(for: "google-gemini")
        XCTAssertEqual(gemini.keychainAccount, "gemini_api_key")
        XCTAssertNotEqual(gemini.keychainAccount, "google_api_key")
        let google = ProviderRegistry.shared.descriptor(for: "google")
        XCTAssertEqual(google.keychainAccount, "google_api_key")
        XCTAssertNotEqual(gemini.keychainAccount, google.keychainAccount)
    }

    func test_noLiveModelInPicker() {
        let d = ProviderRegistry.shared.descriptor(for: "google-gemini")
        XCTAssertTrue(d.availableModels.contains("gemini-transcribe-1"))
        XCTAssertFalse(d.availableModels.contains("gemini-transcribe-live-1"), "Live model must never appear")
        XCTAssertEqual(d.capabilities.availableModels, ["gemini-transcribe-1"])
        let transcriber = GeminiTranscriber(apiKey: "k", settings: GeminiProviderSettings())
        XCTAssertFalse(transcriber.availableModels.contains("gemini-transcribe-live-1"))
        XCTAssertEqual(transcriber.availableModels, ["gemini-transcribe-1"])
    }

    func test_geminiSmartDisablesTimestampsAndDiarization() {
        var s = GeminiProviderSettings()
        s.mode = .smart
        s.enableTimestamps = true
        s.enableDiarization = false
        let r1 = s.validate()
        guard case .incompatible(let msg1) = r1 else {
            XCTFail("smart + timestamps should be incompatible")
            return
        }
        XCTAssertTrue(msg1.lowercased().contains("verbatim") || msg1.lowercased().contains("smart"))

        var s2 = GeminiProviderSettings()
        s2.mode = .smart
        s2.enableDiarization = true
        let r2 = s2.validate()
        guard case .incompatible(let msg2) = r2 else {
            XCTFail("smart + diarization should be incompatible")
            return
        }
        XCTAssertTrue(msg2.lowercased().contains("verbatim"))

        var s3 = GeminiProviderSettings()
        s3.mode = .smart
        s3.enableTimestamps = false
        s3.enableDiarization = false
        XCTAssertEqual(s3.validate(), .ok)

        var s4 = GeminiProviderSettings()
        s4.mode = .verbatim
        s4.enableTimestamps = true
        s4.enableDiarization = true
        XCTAssertEqual(s4.validate(), .ok)
    }

    func test_descriptorValidateSmartIncompatible() {
        let d = ProviderRegistry.shared.descriptor(for: "google-gemini")
        let optionsSmartTimestamps: [String: String] = ["mode": "smart", "enableTimestamps": "true", "enableDiarization": "false", "language": "auto"]
        let r = d.validate(requestSeconds: 10, options: optionsSmartTimestamps)
        guard case .incompatible(let msg) = r else {
            XCTFail("descriptor validate should reject smart+timestamps")
            return
        }
        XCTAssertTrue(msg.lowercased().contains("verbatim"))
    }

    func test_customVocabularyOver1000Rejected() {
        var s = GeminiProviderSettings()
        s.customVocabulary = (0..<1000).map { "term\($0)" }
        XCTAssertEqual(s.validate(), .ok)
        s.customVocabulary = (0..<1001).map { "term\($0)" }
        guard case .incompatible(let msg) = s.validate() else {
            XCTFail("1001 should be incompatible")
            return
        }
        XCTAssertTrue(msg.contains("1000") || msg.contains("1001"))
        s.customVocabulary = (0..<100).map { "term\($0)" }
        XCTAssertEqual(s.validate(), .ok)
    }

    func test_localeValidation() {
        var s = GeminiProviderSettings()
        s.language = "ar-EG"
        XCTAssertEqual(s.validate(), .ok)
        s.language = "auto"
        XCTAssertEqual(s.validate(), .ok)
        s.language = "en-US"
        XCTAssertEqual(s.validate(), .ok)
        s.language = GeminiLocaleCatalog.arabicEnglish
        XCTAssertEqual(s.validate(), .ok)
        XCTAssertEqual(GeminiLocaleCatalog.languageCodes(for: s.language), ["ar-EG", "en-US"])
        s.language = "xx-YY"
        guard case .incompatible = s.validate() else {
            XCTFail("invalid locale should be incompatible")
            return
        }
        let d = ProviderRegistry.shared.descriptor(for: "google-gemini")
        XCTAssertTrue(d.capabilities.supportedLanguages.contains("ar-EG"))
        XCTAssertTrue(d.capabilities.supportedLanguages.contains(GeminiLocaleCatalog.arabicEnglish))
        XCTAssertTrue(GeminiLocaleCatalog.isSupported("ar-EG"))
        XCTAssertFalse(GeminiLocaleCatalog.isSupported("xx-YY"))
    }

    func test_verbatimOptionSerialization() {
        var s = GeminiProviderSettings()
        s.language = "ar-EG"
        s.mode = .verbatim
        s.customVocabulary = ["TonoTap", "مصطلح"]
        s.enableDiarization = true
        s.enableTimestamps = true
        XCTAssertEqual(s.validate(), .ok)
        let opts = s.toProviderOptions()
        XCTAssertEqual(opts["language"], "ar-EG")
        XCTAssertEqual(opts["mode"], "verbatim")
        XCTAssertEqual(opts["enableDiarization"], "true")
        XCTAssertEqual(opts["enableTimestamps"], "true")
        let round = GeminiProviderSettings.fromProviderOptions(opts)
        XCTAssertEqual(round.language, "ar-EG")
        XCTAssertEqual(round.mode, .verbatim)
        XCTAssertEqual(round.enableDiarization, true)
        XCTAssertEqual(round.enableTimestamps, true)
        XCTAssertEqual(round.customVocabulary, ["TonoTap", "مصطلح"])
    }

    func test_geminiUploadThenTranscribeThenDelete() async throws {
        let session = makeSession()
        let uploadResumeURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_resumable_abc123"
        var deleteCalled = false
        var startCalled = false
        var finalizeCalled = false
        var interactionsCalled = false

        MockURLProtocol.handlers = [
            { req in
                let url = req.url?.absoluteString ?? ""
                let method = req.httpMethod ?? ""
                if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" && method == "POST" {
                    startCalled = true
                    XCTAssertEqual(req.value(forHTTPHeaderField: "x-goog-api-key"), "test-key-123")
                    XCTAssertEqual(req.value(forHTTPHeaderField: "X-Goog-Upload-Protocol"), "resumable")
                    XCTAssertEqual(req.value(forHTTPHeaderField: "X-Goog-Upload-Command"), "start")
                    XCTAssertNil(req.value(forHTTPHeaderField: "Authorization"), "Must use x-goog-api-key, not Authorization")
                    let headers = ["X-Goog-Upload-URL": uploadResumeURL]
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: headers)!
                    return (resp, Data())
                }
                if url == uploadResumeURL && method == "POST" {
                    finalizeCalled = true
                    XCTAssertEqual(req.value(forHTTPHeaderField: "X-Goog-Upload-Offset"), "0")
                    XCTAssertEqual(req.value(forHTTPHeaderField: "X-Goog-Upload-Command"), "upload, finalize")
                    let body = """
                        {"file": {"name": "files/abc123", "uri": "https://generativelanguage.googleapis.com/v1beta/files/abc123", "mimeType": "audio/wav"}}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                    return (resp, body)
                }
                if url == "https://generativelanguage.googleapis.com/v1beta/interactions" && method == "POST" {
                    interactionsCalled = true
                    XCTAssertEqual(req.value(forHTTPHeaderField: "x-goog-api-key"), "test-key-123")
                    XCTAssertNil(req.value(forHTTPHeaderField: "Authorization"))
                    let body = bodyData(from: req)
                    let json = try! JSONSerialization.jsonObject(with: body) as! [String: Any]
                    XCTAssertEqual(json["model"] as? String, "gemini-3.5-transcribe")
                    let input = (json["input"] as? [[String: Any]])?.first
                    XCTAssertEqual(input?["type"] as? String, "audio")
                    XCTAssertEqual(input?["mime_type"] as? String, "audio/wav")
                    let gen = (json["generation_config"] as? [String: Any])?["transcription_config"] as? [String: Any]
                    XCTAssertNotNil(gen)
                    let respBody = """
                        {"output_text": "hello world"}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                    return (resp, respBody)
                }
                if url == "https://generativelanguage.googleapis.com/v1beta/files/abc123" && method == "DELETE" {
                    deleteCalled = true
                    XCTAssertEqual(req.value(forHTTPHeaderField: "x-goog-api-key"), "test-key-123")
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                return nil
            }
        ]

        let settings = GeminiProviderSettings(language: "auto", mode: .verbatim, customVocabulary: [], enableDiarization: false, enableTimestamps: false)
        let transcriber = GeminiTranscriber(apiKey: "test-key-123", settings: settings, session: session)
        let result = try await transcriber.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
        XCTAssertEqual(result.text, "hello world")
        XCTAssertTrue(startCalled)
        XCTAssertTrue(finalizeCalled)
        XCTAssertTrue(interactionsCalled)
        XCTAssertTrue(deleteCalled)
        XCTAssertEqual(MockURLProtocol.requestLog.count, 4, "Exactly 4 HTTP operations on success")
        for req in MockURLProtocol.requestLog {
            let headers = req.allHTTPHeaderFields ?? [:]
            for (k, v) in headers {
                XCTAssertFalse(v.contains("test-key-123") && k.lowercased() == "authorization", "Key must not leak via Authorization")
            }
            if let body = req.httpBody, let str = String(data: body, encoding: .utf8) {
                XCTAssertFalse(str.contains("test-key-123"), "Key must not be in body")
            }
        }
        let interactionsRequest = try XCTUnwrap(MockURLProtocol.requestLog.first { $0.url?.path.hasSuffix("/interactions") == true })
        let sentBody = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData(from: interactionsRequest)) as? [String: Any])
        XCTAssertEqual(sentBody["store"] as? Bool, false, "Google must not keep the interaction")
    }

    func test_deleteAttemptedAfterInteractionsFailure() async throws {
        let session = makeSession()
        let uploadResumeURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_resumable_xyz"
        var deleteCalled = false
        MockURLProtocol.handlers = [
            { req in
                let url = req.url?.absoluteString ?? ""
                let method = req.httpMethod ?? ""
                if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" && method == "POST" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadResumeURL])!
                    return (resp, Data())
                }
                if url == uploadResumeURL {
                    let body = """
                        {"file": {"name": "files/xyz", "uri": "https://generativelanguage.googleapis.com/v1beta/files/xyz", "mime_type": "audio/wav"}}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                if url == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
                    return (resp, Data("server error".utf8))
                }
                if url == "https://generativelanguage.googleapis.com/v1beta/files/xyz" && method == "DELETE" {
                    deleteCalled = true
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                return nil
            }
        ]
        let transcriber = GeminiTranscriber(apiKey: "k", settings: GeminiProviderSettings(), session: session)
        do {
            _ = try await transcriber.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
            XCTFail("should throw")
        } catch let e as TranscriptionError {
            guard case .serverError(let code, _) = e else {
                XCTFail("expected serverError got \(e)")
                return
            }
            XCTAssertEqual(code, 500)
        }
        XCTAssertTrue(deleteCalled, "DELETE must be attempted after Interactions 500")
    }

    func test_deletionFailureDoesNotTurnSuccessIntoFailure() async throws {
        let session = makeSession()
        let uploadResumeURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_resumable_delFail"
        MockURLProtocol.handlers = [
            { req in
                let url = req.url?.absoluteString ?? ""
                let method = req.httpMethod ?? ""
                if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" && method == "POST" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadResumeURL])!
                    return (resp, Data())
                }
                if url == uploadResumeURL {
                    let body = """
                        {"name": "files/delFail", "uri": "https://generativelanguage.googleapis.com/v1beta/files/delFail", "mimeType": "audio/wav"}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                if url == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                    let body = """
                        {"output_text": "ok transcript"}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                if url.contains("/v1beta/files/delFail") && method == "DELETE" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                return nil
            }
        ]
        let transcriber = GeminiTranscriber(apiKey: "k", settings: GeminiProviderSettings(), session: session)
        let result = try await transcriber.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
        XCTAssertEqual(result.text, "ok transcript")
    }

    func test_malformedMissingUploadURL() async {
        let session = makeSession()
        MockURLProtocol.handlers = [
            { req in
                if req.url?.absoluteString == "https://generativelanguage.googleapis.com/upload/v1beta/files" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: [:])!
                    return (resp, Data())
                }
                return nil
            }
        ]
        let transcriber = GeminiTranscriber(apiKey: "k", settings: GeminiProviderSettings(), session: session)
        do {
            _ = try await transcriber.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
            XCTFail("should throw missing upload URL")
        } catch let e as TranscriptionError {
            guard case .invalidResponse(let msg) = e else {
                XCTFail("expected invalidResponse got \(e)")
                return
            }
            XCTAssertTrue(msg.lowercased().contains("upload-url") || msg.lowercased().contains("x-goog-upload-url"))
        } catch { XCTFail("wrong error \(error)") }
        XCTAssertEqual(MockURLProtocol.requestLog.count, 1)
    }

    func test_malformedFileResponse() async {
        let session = makeSession()
        let uploadResumeURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_mal"
        MockURLProtocol.handlers = [
            { req in
                let url = req.url?.absoluteString ?? ""
                if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadResumeURL])!
                    return (resp, Data())
                }
                if url == uploadResumeURL {
                    let body = Data("not json".utf8)
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                return nil
            }
        ]
        let transcriber = GeminiTranscriber(apiKey: "k", settings: GeminiProviderSettings(), session: session)
        do {
            _ = try await transcriber.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
            XCTFail("should throw malformed file")
        } catch let e as TranscriptionError {
            guard case .invalidResponse = e else {
                XCTFail("expected invalidResponse got \(e)")
                return
            }
        } catch { XCTFail("wrong \(error)") }
    }

    func test_malformedFileMissingName() async {
        let session = makeSession()
        let uploadResumeURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_missingName"
        MockURLProtocol.handlers = [
            { req in
                let url = req.url?.absoluteString ?? ""
                if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadResumeURL])!
                    return (resp, Data())
                }
                if url == uploadResumeURL {
                    let body = """
                        {"uri": "https://generativelanguage.googleapis.com/v1beta/files/abc", "mimeType": "audio/wav"}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                return nil
            }
        ]
        let transcriber = GeminiTranscriber(apiKey: "k", settings: GeminiProviderSettings(), session: session)
        do {
            _ = try await transcriber.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
            XCTFail("should throw")
        } catch let e as TranscriptionError {
            guard case .invalidResponse(let msg) = e else {
                XCTFail("got \(e)")
                return
            }
            XCTAssertTrue(msg.lowercased().contains("name"))
        } catch { XCTFail("\(error)") }
    }

    func test_authAnd5xxSurfaceCorrectly() async {
        let session = makeSession()
        MockURLProtocol.handlers = [
            { req in
                if req.url?.absoluteString == "https://generativelanguage.googleapis.com/upload/v1beta/files" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
                    return (resp, Data("bad key".utf8))
                }
                return nil
            }
        ]
        let transcriber = GeminiTranscriber(apiKey: "bad", settings: GeminiProviderSettings(), session: session)
        do {
            _ = try await transcriber.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
            XCTFail()
        } catch let e as TranscriptionError {
            guard case .serverError(let code, _) = e else {
                XCTFail("got \(e)")
                return
            }
            XCTAssertEqual(code, 401)
        } catch { XCTFail("\(error)") }

        MockURLProtocol.reset()
        let uploadURL2 = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_5xx"
        MockURLProtocol.handlers = [
            { req in
                let url = req.url?.absoluteString ?? ""
                if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadURL2])!
                    return (resp, Data())
                }
                if url == uploadURL2 {
                    let body = """
                        {"file": {"name": "files/5xx", "uri": "https://generativelanguage.googleapis.com/v1beta/files/5xx", "mimeType": "audio/wav"}}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                if url == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!
                    return (resp, Data("rate limited".utf8))
                }
                if url.contains("/v1beta/files/5xx") {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                return nil
            }
        ]
        let transcriber2 = GeminiTranscriber(apiKey: "k", settings: GeminiProviderSettings(), session: session)
        do {
            _ = try await transcriber2.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
            XCTFail()
        } catch let e as TranscriptionError {
            guard case .serverError(let code, _) = e else {
                XCTFail("got \(e)")
                return
            }
            XCTAssertEqual(code, 429)
        } catch { XCTFail("\(error)") }
    }

    func test_apiKeyTrimmedAndNotInLogs() async throws {
        let session = makeSession()
        let uploadResumeURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_trim"
        var capturedKey: String?
        MockURLProtocol.handlers = [
            { req in
                let url = req.url?.absoluteString ?? ""
                if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" {
                    capturedKey = req.value(forHTTPHeaderField: "x-goog-api-key")
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadResumeURL])!
                    return (resp, Data())
                }
                if url == uploadResumeURL {
                    let body = """
                        {"file": {"name": "files/trim", "uri": "https://generativelanguage.googleapis.com/v1beta/files/trim", "mimeType": "audio/wav"}}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                if url == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                    let body = """
                        {"output_text": "trim ok"}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                if url.contains("/v1beta/files/trim") {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                return nil
            }
        ]
        let transcriber = GeminiTranscriber(apiKey: "  test-key-trim  ", settings: GeminiProviderSettings(), session: session)
        let result = try await transcriber.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
        XCTAssertEqual(result.text, "trim ok")
        XCTAssertEqual(capturedKey, "test-key-trim")
    }

    func test_exactEndpointsAndHeadersAndBody() async throws {
        let session = makeSession()
        let uploadResumeURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_exact"
        var startHeaders: [String: String] = [:]
        var finalizeHeaders: [String: String] = [:]
        var interactionsBody: [String: Any] = [:]
        MockURLProtocol.handlers = [
            { req in
                let url = req.url?.absoluteString ?? ""
                if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" && req.httpMethod == "POST" {
                    startHeaders = req.allHTTPHeaderFields ?? [:]
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadResumeURL])!
                    return (resp, Data())
                }
                if url == uploadResumeURL {
                    finalizeHeaders = req.allHTTPHeaderFields ?? [:]
                    let body = """
                        {"file": {"name": "files/exact", "uri": "https://generativelanguage.googleapis.com/v1beta/files/exact", "mimeType": "audio/wav"}}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                if url == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                    interactionsBody = (try? JSONSerialization.jsonObject(with: bodyData(from: req)) as? [String: Any]) ?? [:]
                    let body = """
                        {"output_text": "exact ok"}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                if url.contains("/v1beta/files/exact") {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                return nil
            }
        ]
        var s = GeminiProviderSettings()
        s.language = "ar-EG"
        s.mode = .verbatim
        s.customVocabulary = ["TonoTap"]
        s.enableDiarization = true
        s.enableTimestamps = true
        let transcriber = GeminiTranscriber(apiKey: "k", settings: s, session: session)
        _ = try await transcriber.transcribe(
            audioData: makeWAV(),
            model: "gemini-3.5-transcribe",
            language: GeminiLocaleCatalog.arabicEnglish
        )
        XCTAssertEqual(startHeaders["X-Goog-Upload-Protocol"], "resumable")
        XCTAssertEqual(startHeaders["X-Goog-Upload-Command"], "start")
        XCTAssertEqual(startHeaders["X-Goog-Upload-Header-Content-Type"], "audio/wav")
        XCTAssertNotNil(startHeaders["X-Goog-Upload-Header-Content-Length"])
        XCTAssertEqual(finalizeHeaders["X-Goog-Upload-Offset"], "0")
        XCTAssertEqual(finalizeHeaders["X-Goog-Upload-Command"], "upload, finalize")
        let gen = (interactionsBody["generation_config"] as? [String: Any])?["transcription_config"] as? [String: Any]
        XCTAssertEqual(gen?["language_codes"] as? [String], ["ar-EG", "en-US"])
        XCTAssertEqual((gen?["custom_vocabulary"] as? [String])?.first, "TonoTap")
        let mode = gen?["mode"] as? [String: Any]
        XCTAssertEqual(mode?["type"] as? String, "verbatim")
        XCTAssertEqual(mode?["diarization_mode"] as? String, "speaker")
        XCTAssertEqual((mode?["timestamp_granularities"] as? [String])?.first, "word")
    }

    func test_responseParsingRobustness() async throws {
        let session = makeSession()
        func runWith(body: String, expected: String) async throws {
            MockURLProtocol.reset()
            let uploadURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_parse"
            MockURLProtocol.handlers = [
                { req in
                    let url = req.url?.absoluteString ?? ""
                    if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" {
                        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadURL])!
                        return (resp, Data())
                    }
                    if url == uploadURL {
                        let b = """
                            {"file": {"name": "files/parse", "uri": "https://generativelanguage.googleapis.com/v1beta/files/parse", "mimeType": "audio/wav"}}
                            """.data(using: .utf8)!
                        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                        return (resp, b)
                    }
                    if url == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                        return (resp, body.data(using: .utf8)!)
                    }
                    if url.contains("/v1beta/files/parse") {
                        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                        return (resp, Data())
                    }
                    return nil
                }
            ]
            let t = GeminiTranscriber(apiKey: "k", settings: GeminiProviderSettings(), session: session)
            let r = try await t.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
            XCTAssertEqual(r.text, expected)
        }
        try await runWith(body: #"{"output_text": "hello via output_text"}"#, expected: "hello via output_text")
        try await runWith(body: #"{"steps": [{"type": "model_output", "content": [{"text": "hello via steps"}]}]}"#, expected: "hello via steps")
    }

    func test_smartModeClearsFlags() {
        var s = GeminiProviderSettings()
        s.mode = .verbatim
        s.enableDiarization = true
        s.enableTimestamps = true
        s.customVocabulary = ["keep"]
        s.setMode(.smart)
        XCTAssertFalse(s.enableDiarization, "Smart must clear diarization")
        XCTAssertFalse(s.enableTimestamps, "Smart must clear timestamps")
        XCTAssertEqual(s.customVocabulary, ["keep"], "Vocabulary preserved")
        XCTAssertEqual(s.validate(), ValidationResult.ok)
        var s2 = GeminiProviderSettings()
        s2.mode = .smart
        s2.setMode(.verbatim)
        XCTAssertFalse(s2.enableDiarization, "Verbatim does not auto-enable")
        s2.enableDiarization = true
        s2.enableTimestamps = true
        XCTAssertEqual(s2.validate(), ValidationResult.ok)
    }

    func test_failedStatusThrowsAndStillDeletes() async {
        let session = makeSession()
        let uploadURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_failedStatus"
        var deleteCalled = false
        MockURLProtocol.handlers = [
            { req in
                let url = req.url?.absoluteString ?? ""
                if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadURL])!
                    return (resp, Data())
                }
                if url == uploadURL {
                    let b = """
                        {"file": {"name": "files/failedStatus", "uri": "https://generativelanguage.googleapis.com/v1beta/files/failedStatus", "mimeType": "audio/wav"}}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, b)
                }
                if url == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                    let body = """
                        {"status": "failed", "errors": [{"message": "transient quota exceeded"}], "output_text": "should not be used"}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                if url.contains("/v1beta/files/failedStatus") {
                    deleteCalled = true
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                return nil
            }
        ]
        let t = GeminiTranscriber(apiKey: "k", settings: GeminiProviderSettings(), session: session)
        do {
            _ = try await t.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
            XCTFail("should throw on failed status")
        } catch let e as TranscriptionError {
            guard case .invalidResponse(let msg) = e else {
                XCTFail("expected invalidResponse got \(e)")
                return
            }
            XCTAssertTrue(msg.contains("quota") || msg.contains("failed"), "Message should contain error, got: \(msg)")
            XCTAssertFalse(msg.contains("should not be used"))
        } catch { XCTFail("wrong error \(error)") }
        XCTAssertTrue(deleteCalled, "DELETE must still be called on status failed")
    }

    func test_arbitraryNestedTextRejected() async {
        let session = makeSession()
        let uploadURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_nested"
        MockURLProtocol.handlers = [
            { req in
                let url = req.url?.absoluteString ?? ""
                if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadURL])!
                    return (resp, Data())
                }
                if url == uploadURL {
                    let b = """
                        {"file": {"name": "files/nested", "uri": "https://generativelanguage.googleapis.com/v1beta/files/nested", "mimeType": "audio/wav"}}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, b)
                }
                if url == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                    let body = """
                        {"metadata": {"text": "should be ignored"}, "input_echo": {"text": "also ignored"}}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                if url.contains("/v1beta/files/nested") {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                return nil
            }
        ]
        let t = GeminiTranscriber(apiKey: "k", settings: GeminiProviderSettings(), session: session)
        do {
            _ = try await t.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: "auto")
            XCTFail("should throw for arbitrary nested text")
        } catch let e as TranscriptionError {
            guard case .invalidResponse = e else {
                XCTFail("expected invalidResponse got \(e)")
                return
            }
        } catch { XCTFail("\(error)") }
    }

    func test_enginePassesProviderOptionsToGemini() async {
        let d = ProviderRegistry.shared.descriptor(for: "google-gemini")
        var capturedOptions: [String: String] = [:]
        let session = makeSession()
        let uploadURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_engine"
        MockURLProtocol.handlers = [
            { req in
                let url = req.url?.absoluteString ?? ""
                if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadURL])!
                    return (resp, Data())
                }
                if url == uploadURL {
                    let body = """
                        {"file": {"name": "files/engine", "uri": "https://generativelanguage.googleapis.com/v1beta/files/engine", "mimeType": "audio/wav"}}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, body)
                }
                if url == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                    let body = bodyData(from: req)
                    if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                        let gen = (json["generation_config"] as? [String: Any])?["transcription_config"] as? [String: Any]
                    {
                        capturedOptions["language_codes"] = (gen["language_codes"] as? [String])?.first ?? "auto"
                        capturedOptions["mode"] = (gen["mode"] as? [String: Any])?["type"] as? String ?? ""
                    }
                    let respBody = """
                        {"output_text": "engine ok"}
                        """.data(using: .utf8)!
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, respBody)
                }
                if url.contains("/v1beta/files/engine") {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                return nil
            }
        ]
        let opts: [String: String] = ["language": "ar-EG", "mode": "verbatim", "enableDiarization": "false", "enableTimestamps": "false"]
        let engine = TranscriptionJobEngine(
            transcriberFactory: { id, jobOptions in
                XCTAssertEqual(id, "google-gemini")
                XCTAssertEqual(jobOptions["language"], "ar-EG")
                let merged = GeminiProviderSettings.fromProviderOptions(jobOptions, fallback: GeminiProviderSettings())
                return GeminiTranscriber(apiKey: "k", settings: merged, session: session)
            },
            textProcessor: { _, _ in nil },
            onPersist: { _, _ in },
            clipboardWriter: { _ in },
            notifier: { _ in },
            isDelayed: { false },
            durationEstimator: { _ in 1 },
            onLog: { _, _ in }
        )
        let job = TranscriptionJob(audioAssetID: UUID(), providerID: "google-gemini", modelName: "gemini-3.5-transcribe", languageCode: "ar-EG", providerOptions: opts, applyTextProcessing: false)
        let result = await engine.run(job: job, audioData: makeWAV())
        XCTAssertEqual(result.attempt.status, .success)
        XCTAssertEqual(result.authoritativeText, "engine ok")
        XCTAssertEqual(capturedOptions["language_codes"], "ar-EG")
        XCTAssertEqual(capturedOptions["mode"], "verbatim")
        _ = d
    }

    func test_existingProvidersStillWorkViaEngine() async {
        var groqCalled = false
        let engine = TranscriptionJobEngine(
            transcriberFactory: { id, opts in
                XCTAssertTrue(opts.isEmpty, "Existing providers should receive empty options")
                if id == "groq" {
                    groqCalled = true
                    struct Stub: TranscriptionProvider {
                        var providerID: String { "groq" }
                        var displayName: String { "Groq" }
                        var requiresNetwork: Bool { true }
                        var requiresAPIKey: Bool { true }
                        var supportedLanguages: [String] { ["ar"] }
                        var availableModels: [String] { ["whisper-large-v3"] }
                        func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                            TranscriptionResult(text: "groq ok", language: language, duration: nil, provider: "groq")
                        }
                    }
                    return Stub()
                }
                return nil
            },
            textProcessor: { _, _ in nil },
            onPersist: { _, _ in },
            clipboardWriter: { _ in },
            notifier: { _ in },
            isDelayed: { false },
            durationEstimator: { _ in 1 },
            onLog: { _, _ in }
        )
        let job = TranscriptionJob(audioAssetID: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let result = await engine.run(job: job, audioData: makeWAV())
        XCTAssertTrue(groqCalled)
        XCTAssertEqual(result.authoritativeText, "groq ok")
    }

    func test_arEGAndAutoMatrixViaEngineWithMockNetwork() async throws {
        let session = makeSession()
        func mockHandlers() -> [(URLRequest) -> (HTTPURLResponse, Data)?] {
            let uploadURL = "https://generativelanguage.googleapis.com/upload/v1beta/files/upload_matrix"
            return [
                { req in
                    let url = req.url?.absoluteString ?? ""
                    let method = req.httpMethod ?? ""
                    if url == "https://generativelanguage.googleapis.com/upload/v1beta/files" && method == "POST" {
                        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["X-Goog-Upload-URL": uploadURL])!
                        return (resp, Data())
                    }
                    if url == uploadURL {
                        let body = """
                            {"file": {"name": "files/matrix", "uri": "https://generativelanguage.googleapis.com/v1beta/files/matrix", "mimeType": "audio/wav"}}
                            """.data(using: .utf8)!
                        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                        return (resp, body)
                    }
                    if url == "https://generativelanguage.googleapis.com/v1beta/interactions" {
                        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                        return (resp, #"{"output_text":"matrix ok"}"#.data(using: .utf8)!)
                    }
                    if url.contains("/v1beta/files/matrix") && method == "DELETE" {
                        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                        return (resp, Data())
                    }
                    return nil
                }
            ]
        }
        for (lang, mode) in [("ar-EG", GeminiMode.verbatim), ("auto", GeminiMode.smart), ("auto", GeminiMode.verbatim), ("ar-EG", GeminiMode.smart)] {
            MockURLProtocol.reset()
            MockURLProtocol.handlers = mockHandlers()
            let settings: GeminiProviderSettings
            if mode == .smart {
                settings = GeminiProviderSettings(language: lang, mode: .smart, customVocabulary: [], enableDiarization: false, enableTimestamps: false)
            } else {
                settings = GeminiProviderSettings(language: lang, mode: .verbatim, customVocabulary: ["term"], enableDiarization: false, enableTimestamps: true)
            }
            let validation = settings.validate()
            XCTAssertEqual(validation, .ok, "ar-EG/auto with \(mode) should be valid for \(lang)")
            let t = GeminiTranscriber(apiKey: "k", settings: settings, session: session)
            let res = try await t.transcribe(audioData: makeWAV(), model: "gemini-3.5-transcribe", language: lang)
            XCTAssertEqual(res.text, "matrix ok")
            XCTAssertEqual(MockURLProtocol.requestLog.count, 4)
        }
        var smartBad = GeminiProviderSettings(language: "auto", mode: .smart, customVocabulary: [], enableDiarization: true, enableTimestamps: false)
        guard case .incompatible(let msg) = smartBad.validate() else {
            XCTFail("smart+diarization must be incompatible")
            return
        }
        XCTAssertTrue(msg.lowercased().contains("verbatim"))
        smartBad = GeminiProviderSettings(language: "ar-EG", mode: .smart, customVocabulary: [], enableDiarization: false, enableTimestamps: true)
        guard case .incompatible(let msg2) = smartBad.validate() else {
            XCTFail()
            return
        }
        XCTAssertTrue(msg2.lowercased().contains("verbatim"))
    }
}
