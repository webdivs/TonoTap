import XCTest

@testable import TonoTap

final class OpenRouterTranscriberTests: XCTestCase {
    private func value(_ name: String, in fields: [(String, String)]) -> String? {
        fields.first { $0.0 == name }?.1
    }

    func testFieldsSendModelLanguageAndJSON() {
        let fields = OpenRouterTranscriber.formFields(model: "mistralai/voxtral-small-transcribe-3-0", language: "ar")
        XCTAssertEqual(fields.map(\.0), ["model", "language", "temperature", "response_format"])
        XCTAssertEqual(value("language", in: fields), "ar")
        XCTAssertEqual(value("response_format", in: fields), "json")
    }

    func testAutoLanguageOmitsLanguageAndEmptyModelFallsBack() {
        let fields = OpenRouterTranscriber.formFields(model: "", language: "auto")
        XCTAssertNil(value("language", in: fields))
        XCTAssertEqual(value("model", in: fields), "mistralai/voxtral-small-transcribe-3-0")
    }

    func testRequestUsesEndpointTrimmedBearerKeyAndPutsFileLast() throws {
        let request = OpenRouterTranscriber(apiKey: "  test-key\n").makeRequest(
            audioData: Data([0x52, 0x49, 0x46, 0x46]), model: "", language: "ar", boundary: "B")
        XCTAssertEqual(request.url?.absoluteString, "https://openrouter.ai/api/v1/audio/transcriptions")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.timeoutInterval, 30)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "multipart/form-data; boundary=B")

        let body = try XCTUnwrap(String(data: try XCTUnwrap(request.httpBody), encoding: .isoLatin1))
        XCTAssertTrue(body.contains("name=\"model\"\r\n\r\nmistralai/voxtral-small-transcribe-3-0\r\n"))
        XCTAssertTrue(body.contains("name=\"file\"; filename=\"audio.wav\""))
        XCTAssertLessThan(
            try XCTUnwrap(body.range(of: "name=\"response_format\"")?.lowerBound),
            try XCTUnwrap(body.range(of: "name=\"file\"")?.lowerBound))
    }

    func testDecodeResponseTrimsTextAndIgnoresUsage() throws {
        let json = #"{"text":"  إذا احتجت ال API للتجربة. ","usage":{"seconds":5,"cost":0.0003}}"#
        let result = try OpenRouterTranscriber(apiKey: "k").decodeResponse(Data(json.utf8))
        XCTAssertEqual(result.text, "إذا احتجت ال API للتجربة.")
        XCTAssertEqual(result.provider, "OpenRouter")
    }

    func testDecodeResponseCollapsesDoubledSpaces() throws {
        let json = #"{"text":" لأ النقطة هي  في جهاتكم  وهي"}"#
        let result = try OpenRouterTranscriber(apiKey: "k").decodeResponse(Data(json.utf8))
        XCTAssertEqual(result.text, "لأ النقطة هي في جهاتكم وهي")
    }

    func testEveryModelHasACatalogEntryAndNoDuplicates() {
        let models = OpenRouterTranscriber.models
        XCTAssertEqual(models.count, 23)
        XCTAssertEqual(Set(models).count, models.count)
        for id in models { XCTAssertNotNil(ModelCatalog.hint(for: id), id) }
    }

    @MainActor
    func testRegistryAndSettingsKnowOpenRouter() throws {
        let descriptor = try XCTUnwrap(ProviderRegistry.shared.all.first { $0.id == "openrouter" })
        XCTAssertEqual(descriptor.keychainAccount, "openrouter_api_key")
        XCTAssertEqual(descriptor.defaultModel, "mistralai/voxtral-small-transcribe-3-0")

        var settings = AppSettings()
        settings.openRouter.language = "auto"
        XCTAssertEqual(settings.model(forProvider: "openrouter"), "mistralai/voxtral-small-transcribe-3-0")
        XCTAssertEqual(settings.language(forProvider: "openrouter"), "auto")
        settings.setDictationLanguage("en", forProvider: "openrouter")
        XCTAssertEqual(settings.openRouter.language, "en")
    }

    func testMissingOpenRouterSettingsDecodeToDefaults() throws {
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(decoded.openRouter.model, "mistralai/voxtral-small-transcribe-3-0")
        XCTAssertEqual(decoded.openRouter.language, "en")
    }

    func testSavedGrokSTT1MigratesToItsSuccessor() throws {
        let json = #"{"model":"x-ai/grok-stt-1.0","language":"ar"}"#
        let decoded = try JSONDecoder().decode(OpenRouterProviderSettings.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.model, "x-ai/grok-stt-2.0")
    }

    /// Real call against OpenRouter with the WAV named by TONOTAP_E2E_AUDIO. Opt-in:
    ///   TONOTAP_E2E_AUDIO=/path/clip.wav OPENROUTER_API_KEY=... TONOTAP_OPENROUTER_E2E=1 swift test --filter OpenRouterTranscriberTests
    func testLiveTranscriptionOfClip() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["TONOTAP_OPENROUTER_E2E"] == "1", "Set TONOTAP_OPENROUTER_E2E=1 to run")
        let key = try XCTUnwrap(env["OPENROUTER_API_KEY"], "OPENROUTER_API_KEY not set")
        let result = try await OpenRouterTranscriber(apiKey: key)
            .transcribe(audioData: try E2EAudio.load(), model: "", language: E2EAudio.language)
        print("OpenRouter E2E: \(result.text)")
        XCTAssertFalse(result.text.isEmpty)
    }

    /// Every listed model, through the real Swift request. A provider-side
    /// rate limit (429) is reported but not counted as a failure.
    func testLiveTranscriptionWithEveryModel() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["TONOTAP_OPENROUTER_E2E"] == "1", "Set TONOTAP_OPENROUTER_E2E=1 to run")
        let key = try XCTUnwrap(env["OPENROUTER_API_KEY"], "OPENROUTER_API_KEY not set")
        let audio = try E2EAudio.load()
        let transcriber = OpenRouterTranscriber(apiKey: key)
        for model in OpenRouterTranscriber.models {
            do {
                let result = try await transcriber.transcribe(audioData: audio, model: model, language: E2EAudio.language)
                print("OpenRouter E2E [\(model)]: \(result.text)")
                XCTAssertFalse(result.text.isEmpty, model)
            } catch TranscriptionError.serverError(let status, _) where status == 429 {
                print("OpenRouter E2E [\(model)]: rate limited (429)")
            }
        }
    }
}
