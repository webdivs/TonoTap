import XCTest

@testable import TonoTap

/// Dec 2026 model upgrades: saved settings from older builds must load
/// (never reset the whole file), retired models fall back to the default,
/// and a saved choice reaches the provider request.
final class ModelUpgradeDec2026Tests: XCTestCase {
    private func decodeSettings(_ json: String) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
    }

    /// Persist and reload, as saveSettings()/load() do.
    private func roundTrip(_ settings: AppSettings) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
    }

    // MARK: Gemini

    func test_geminiLegacyLiveModelLoadsAsLiveAndKeepsOtherFields() throws {
        let s = try decodeSettings(
            """
            {"hotkey":"F7","gemini":{"microphoneModel":"gemini-3.5-transcribe-live","mode":"verbatim","language":"ar-EG"}}
            """)
        XCTAssertEqual(s.gemini.microphoneModel, .live)
        XCTAssertEqual(s.gemini.mode, .verbatim)
        XCTAssertEqual(s.hotkey, "F7", "an old Gemini ID must not reset unrelated settings")
    }

    func test_geminiLegacyRecordedAndUnknownModels() throws {
        let recorded = try decodeSettings(#"{"gemini":{"microphoneModel":"gemini-3.5-transcribe"}}"#)
        XCTAssertEqual(recorded.gemini.microphoneModel, .standard)
        let unknown = try decodeSettings(#"{"gemini":{"microphoneModel":"gemini-9-future"}}"#)
        XCTAssertEqual(unknown.gemini.microphoneModel, .live)
    }

    func test_geminiNewIDsRoundTrip() throws {
        var settings = AppSettings()
        settings.gemini.microphoneModel = .standard
        XCTAssertEqual(try roundTrip(settings).gemini.microphoneModel, .standard)
        XCTAssertEqual(GeminiMicrophoneModel.live.rawValue, "gemini-transcribe-live-1")
        XCTAssertEqual(GeminiLiveSession.modelID, "gemini-transcribe-live-1")
    }

    func test_geminiReplayMapsBothLiveModelsToCurrentRecordedModel() {
        XCTAssertEqual(
            GeminiMicrophoneModel.recordedModel(providerID: "google-gemini", model: "gemini-3.5-transcribe-live"),
            "gemini-transcribe-1")
        XCTAssertEqual(
            GeminiMicrophoneModel.recordedModel(providerID: "google-gemini", model: "gemini-transcribe-live-1"),
            "gemini-transcribe-1")
        XCTAssertEqual(
            GeminiMicrophoneModel.recordedModel(providerID: "google-gemini", model: "gemini-3.5-transcribe"),
            "gemini-3.5-transcribe", "previous recorded model stays replayable")
        XCTAssertEqual(
            GeminiMicrophoneModel.recordedModel(providerID: "openai", model: "gemini-3.5-transcribe-live"),
            "gemini-3.5-transcribe-live", "other providers are untouched")
    }

    func test_geminiRejectsUnknownModelBeforeAnyNetworkCall() async {
        let transcriber = GeminiTranscriber(apiKey: "k", settings: GeminiProviderSettings())
        do {
            _ = try await transcriber.transcribe(audioData: Data(), model: "gemini-2.0-flash", language: "auto")
            XCTFail("expected an unsupported-model error")
        } catch {
            XCTAssertTrue("\(error)".contains("gemini-transcribe-1"))
        }
    }

    // MARK: AI post-processing (Groq chat)

    func test_postProcessingRetiredOrFreeTextModelFallsBackToDefault() throws {
        let retired = try decodeSettings(#"{"post_processing":{"mode":"cleanup","model":"llama-3.3-70b-versatile"}}"#)
        XCTAssertEqual(retired.postProcessing.model, "openai/gpt-oss-120b")
        XCTAssertEqual(retired.postProcessing.mode, .cleanup, "mode survives the model fallback")
        XCTAssertEqual(retired.postProcessing.reasoningEffort, .low)
        let typo = try decodeSettings(#"{"post_processing":{"model":"gpt oss","reasoning_effort":"extreme"}}"#)
        XCTAssertEqual(typo.postProcessing.model, "openai/gpt-oss-120b")
        XCTAssertEqual(typo.postProcessing.reasoningEffort, .low)
    }

    func test_postProcessingSavedChoiceReachesGroqRequest() throws {
        var settings = AppSettings()
        settings.postProcessing.mode = .translateToEnglish
        settings.postProcessing.model = "openai/gpt-oss-20b"
        settings.postProcessing.reasoningEffort = .medium
        let loaded = try roundTrip(settings).postProcessing

        let body = PostProcessor.requestBody(text: "مرحبا", systemPrompt: "sys", settings: loaded)
        XCTAssertEqual(body["model"] as? String, "openai/gpt-oss-20b")
        XCTAssertEqual(body["reasoning_effort"] as? String, "medium")
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.map { $0["role"] }, ["system", "user"])
        XCTAssertEqual(messages.last?["content"], "مرحبا")
    }

    func test_postProcessingInMemoryInvalidModelNeverReachesGroq() {
        var settings = PostProcessingSettings()
        settings.model = "llama-3.3-70b-versatile"
        let body = PostProcessor.requestBody(text: "x", systemPrompt: "s", settings: settings)
        XCTAssertEqual(body["model"] as? String, PostProcessingSettings.defaultModel)
    }

    // MARK: Cohere

    func test_cohereSavedArabicModelIsKeptAndSentToCohere() throws {
        var settings = AppSettings()
        settings.cohere.model = "cohere-transcribe-arabic-07-2026"
        let loaded = try roundTrip(settings)
        XCTAssertEqual(loaded.cohere.model, "cohere-transcribe-arabic-07-2026", "an explicit choice is preserved")

        let request = try CohereTranscriber(apiKey: "k").makeRequest(
            audioData: Data([0x52]), model: loaded.model(forProvider: "cohere"), language: "ar", boundary: "B")
        let body = try XCTUnwrap(String(data: try XCTUnwrap(request.httpBody), encoding: .isoLatin1))
        XCTAssertTrue(body.contains("name=\"model\"\r\n\r\ncohere-transcribe-arabic-07-2026\r\n"))
    }

    func test_cohereUnknownSavedModelFallsBackToTranscribe2() throws {
        let s = try decodeSettings(#"{"cohere":{"model":"cohere-transcribe-03-2026","language":"en"}}"#)
        XCTAssertEqual(s.cohere.model, "cohere-transcribe-2.0")
        XCTAssertEqual(s.cohere.language, "en")
    }

    // MARK: Azure Speech and OpenRouter

    func test_azureSpeechRemovedModelFallsBackButMAI25IsKept() throws {
        let removed = try decodeSettings(#"{"azure_speech":{"endpoint":"https://x.cognitiveservices.azure.com","model":"MAI-Transcribe-1.5"}}"#)
        XCTAssertEqual(removed.azureSpeech.model, "MAI-Transcribe-2")
        XCTAssertEqual(removed.azureSpeech.endpoint, "https://x.cognitiveservices.azure.com")
        let kept = try decodeSettings(#"{"azure_speech":{"model":"MAI-Transcribe-2.5","language":"ar-EG"}}"#)
        XCTAssertEqual(kept.azureSpeech.model, "MAI-Transcribe-2.5")
    }

    func test_azureSpeechMAI25DefinitionUsesEnhancedMode() throws {
        let json = try AzureSpeechTranscriber.definition(model: "MAI-Transcribe-2.5", language: "ar-EG")
        XCTAssertEqual(json, #"{"enhancedMode":{"enabled":true,"model":"MAI-Transcribe-2.5"},"locales":["ar-EG"],"profanityFilterMode":"None"}"#)
    }

    func test_openRouterExpiringMAI15MovesToMAI25() throws {
        let s = try decodeSettings(#"{"openrouter":{"model":"microsoft/mai-transcribe-1.5","language":"ar"}}"#)
        XCTAssertEqual(s.openRouter.model, "microsoft/mai-transcribe-2.5")
        XCTAssertTrue(OpenRouterTranscriber.models.contains("microsoft/mai-transcribe-2.5"))
        XCTAssertFalse(OpenRouterTranscriber.models.contains("microsoft/mai-transcribe-1.5"))
    }
}
