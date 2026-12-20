import XCTest

@testable import TonoTap

final class AzureTranscriberTests: XCTestCase {
    private let wav = Data([0x52, 0x49, 0x46, 0x46])

    // MARK: Azure OpenAI

    func testOpenAIRequestUsesDeploymentPathAndAPIKeyHeader() throws {
        let request = try AzureOpenAITranscriber(apiKey: " k\n", endpoint: "https://res.openai.azure.com/")
            .makeRequest(audioData: wav, model: "whisper", language: "ar", boundary: "B")
        XCTAssertEqual(
            request.url?.absoluteString,
            "https://res.openai.azure.com/openai/deployments/whisper/audio/transcriptions?api-version=2025-04-01-preview")
        XCTAssertEqual(request.value(forHTTPHeaderField: "api-key"), "k")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(request.timeoutInterval, 30)
    }

    func testOpenAIFieldsFollowModelFamilyAndDiarizeAddsChunking() {
        let new = AzureOpenAITranscriber.formFields(deployment: "gpt-transcribe", language: "ar")
        XCTAssertTrue(new.contains { $0 == ("languages[]", "ar") })
        let diarize = AzureOpenAITranscriber.formFields(deployment: "gpt-4o-transcribe-diarize", language: "ar")
        XCTAssertTrue(diarize.contains { $0 == ("chunking_strategy", "auto") })
        XCTAssertFalse(new.contains { $0.0 == "chunking_strategy" })
    }

    func testMissingEndpointThrowsClearError() {
        XCTAssertThrowsError(
            try AzureOpenAITranscriber(apiKey: "k", endpoint: "")
                .makeRequest(audioData: wav, model: "", language: "ar", boundary: "B"))
        XCTAssertThrowsError(
            try AzureSpeechTranscriber(apiKey: "k", endpoint: "http://insecure")
                .makeRequest(audioData: wav, model: "", language: "ar-EG", boundary: "B"))
    }

    // MARK: Azure Speech

    func testSpeechRequestShape() throws {
        let request = try AzureSpeechTranscriber(apiKey: "k", endpoint: "https://s.cognitiveservices.azure.com")
            .makeRequest(audioData: wav, model: "", language: "ar-EG", boundary: "B")
        XCTAssertEqual(
            request.url?.absoluteString,
            "https://s.cognitiveservices.azure.com/speechtotext/transcriptions:transcribe?api-version=2025-10-15")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Ocp-Apim-Subscription-Key"), "k")
        let body = try XCTUnwrap(String(data: try XCTUnwrap(request.httpBody), encoding: .isoLatin1))
        XCTAssertTrue(body.contains("name=\"definition\""))
        XCTAssertTrue(body.contains("name=\"audio\"; filename=\"audio.wav\""))
    }

    func testSpeechDefinitionPerModel() throws {
        XCTAssertEqual(
            try AzureSpeechTranscriber.definition(model: "MAI-Transcribe-2", language: "ar-EG"),
            #"{"enhancedMode":{"enabled":true,"model":"MAI-Transcribe-2"},"locales":["ar-EG"],"profanityFilterMode":"None"}"#)
        // MAI accepts at most one locale; auto sends none.
        XCTAssertEqual(
            try AzureSpeechTranscriber.definition(model: "MAI-Transcribe-2", language: "auto"),
            #"{"enhancedMode":{"enabled":true,"model":"MAI-Transcribe-2"},"profanityFilterMode":"None"}"#)
        // Standard has no Arabic in its no-locale mode, so auto identifies between two.
        XCTAssertEqual(
            try AzureSpeechTranscriber.definition(model: "azure-speech-standard", language: "auto"),
            #"{"locales":["ar-EG","en-US"],"profanityFilterMode":"None"}"#)
    }

    func testSpeechDecodeJoinsPhrasesAndHandlesSilence() throws {
        let t = AzureSpeechTranscriber(apiKey: "k", endpoint: "https://s")
        let result = try t.decodeResponse(Data(#"{"durationMilliseconds":13400,"combinedPhrases":[{"text":" لا، النقطة "}]}"#.utf8))
        XCTAssertEqual(result.text, "لا، النقطة")
        XCTAssertEqual(result.duration, 13.4)
        XCTAssertEqual(try t.decodeResponse(Data(#"{"durationMilliseconds":100}"#.utf8)).text, "")
    }

    // MARK: Settings and registry

    @MainActor
    func testRegistryAndSettings() throws {
        let ids = ProviderRegistry.shared.all.map(\.id)
        XCTAssertTrue(ids.contains("azure-openai"))
        XCTAssertTrue(ids.contains("azure-speech"))

        var settings = AppSettings()
        settings.azureSpeech.endpoint = "https://s.cognitiveservices.azure.com"
        XCTAssertEqual(settings.connectionOptions(forProvider: "azure-speech")["endpoint"], "https://s.cognitiveservices.azure.com")
        XCTAssertEqual(settings.model(forProvider: "azure-speech"), "MAI-Transcribe-2")
        settings.setDictationLanguage("en", forProvider: "azure-speech")
        XCTAssertEqual(settings.azureSpeech.language, "en-US")

        settings.activeProviderID = "azure-openai"
        let before = settings.activeTranscriberCacheKey
        settings.azureOpenAI.endpoint = "https://other.openai.azure.com"
        XCTAssertNotEqual(before, settings.activeTranscriberCacheKey)
    }

    func testAzureSettingsRoundTripAndPartialDecode() throws {
        var original = AppSettings()
        original.azureOpenAI.endpoint = "https://r.openai.azure.com"
        original.azureSpeech.model = "azure-speech-standard"
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded.azureOpenAI.endpoint, "https://r.openai.azure.com")
        XCTAssertEqual(decoded.azureSpeech.model, "azure-speech-standard")

        let partial = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"azure_speech":{"endpoint":"https://x"}}"#.utf8))
        XCTAssertEqual(partial.azureSpeech.endpoint, "https://x")
        XCTAssertEqual(partial.azureSpeech.language, "en-US")
        XCTAssertEqual(partial.azureOpenAI.model, "gpt-transcribe")
    }

    func testAdaptLanguageGivesSpeechALocale() {
        XCTAssertEqual(DictationPipeline.adaptLanguage("ar", forProvider: "azure-speech"), "ar-EG")
        XCTAssertEqual(DictationPipeline.adaptLanguage("ar", forProvider: "azure-openai"), "ar")
    }

    /// Real calls against the user's Azure resources. Opt-in:
    ///   TONOTAP_AZURE_E2E=1 AZURE_OPENAI_ENDPOINT=... AZURE_OPENAI_KEY=...
    ///   AZURE_SPEECH_ENDPOINT=... AZURE_SPEECH_KEY=... swift test --filter AzureTranscriberTests
    func testLiveEveryAzureModel() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["TONOTAP_AZURE_E2E"] == "1", "Set TONOTAP_AZURE_E2E=1 to run")
        let audio = try E2EAudio.load()

        let openAI = AzureOpenAITranscriber(
            apiKey: try XCTUnwrap(env["AZURE_OPENAI_KEY"]),
            endpoint: try XCTUnwrap(env["AZURE_OPENAI_ENDPOINT"]))
        for model in AzureOpenAITranscriber.models {
            let result = try await openAI.transcribe(audioData: audio, model: model, language: E2EAudio.language)
            print("Azure E2E [\(model)]: \(result.text)")
            XCTAssertFalse(result.text.isEmpty, model)
        }
        let speech = AzureSpeechTranscriber(
            apiKey: try XCTUnwrap(env["AZURE_SPEECH_KEY"]),
            endpoint: try XCTUnwrap(env["AZURE_SPEECH_ENDPOINT"]))
        for model in AzureSpeechTranscriber.models {
            for language in [DictationPipeline.adaptLanguage(E2EAudio.language, forProvider: "azure-speech"), "auto"] {
                let result = try await speech.transcribe(audioData: audio, model: model, language: language)
                print("Azure E2E [\(model) \(language)]: \(result.text)")
                XCTAssertFalse(result.text.isEmpty, "\(model) \(language)")
            }
        }
    }
}

final class AzureEndpointTests: XCTestCase {
    func testMicrosoftHostsAreAccepted() {
        XCTAssertTrue(AzureEndpoint.isMicrosoftHost("https://my-resource.openai.azure.com"))
        XCTAssertTrue(AzureEndpoint.isMicrosoftHost(" https://my-speech.cognitiveservices.azure.com/ "))
        XCTAssertTrue(AzureEndpoint.isMicrosoftHost("https://eastus.api.cognitive.microsoft.com"))
        XCTAssertTrue(AzureEndpoint.isMicrosoftHost("https://res.openai.azure.us"))
        XCTAssertTrue(AzureEndpoint.isMicrosoftHost("https://my-project.services.ai.azure.com"))
        XCTAssertTrue(AzureEndpoint.isMicrosoftHost("https://my-project.services.ai.azure.us"))
    }

    func testOtherHostsNeedAWarning() {
        XCTAssertTrue(AzureEndpoint.needsWarning("https://example.com"))
        XCTAssertTrue(AzureEndpoint.needsWarning("https://openai.azure.com.example.com"))
        XCTAssertTrue(AzureEndpoint.needsWarning("https://evilazure.com"))
        XCTAssertTrue(AzureEndpoint.needsWarning("http://my-resource.openai.azure.com"))
        XCTAssertTrue(AzureEndpoint.needsWarning("https://gateway.azure-api.net"))
    }

    /// Any Azure customer can register a `*.cloudapp.azure.com` name, so a
    /// broad `.azure.com` or `.microsoft.com` match would hide the warning.
    func testCustomerControlledAzureHostsNeedAWarning() {
        XCTAssertTrue(AzureEndpoint.needsWarning("https://evil.eastus.cloudapp.azure.com"))
        XCTAssertTrue(AzureEndpoint.needsWarning("https://evil.azurewebsites.net"))
        XCTAssertTrue(AzureEndpoint.needsWarning("https://anything.azure.com"))
        XCTAssertTrue(AzureEndpoint.needsWarning("https://anything.microsoft.com"))
        XCTAssertTrue(AzureEndpoint.needsWarning("https://.openai.azure.com"))
    }

    func testCredentialsInTheURLNeedAWarning() {
        XCTAssertTrue(AzureEndpoint.needsWarning("https://user:pass@my-resource.openai.azure.com"))
        XCTAssertTrue(AzureEndpoint.needsWarning("https://my-resource.openai.azure.com@example.com"))
    }

    func testEmptyEndpointShowsNoWarning() {
        XCTAssertFalse(AzureEndpoint.needsWarning("   "))
    }
}
