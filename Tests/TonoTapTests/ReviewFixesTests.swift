import XCTest

@testable import TonoTap

/// Regression tests for the pre-release review fixes.
final class ReviewFixesTests: XCTestCase {

    // MARK: - Keychain isolation

    /// Under XCTest the Keychain is never read or written, in any build
    /// configuration.
    func testKeychainIsNeverTouchedUnderTests() {
        XCTAssertFalse(KeychainService.setAPIKey("not-a-real-key", for: "review_fixes_test_account"))
        XCTAssertNil(KeychainService.getAPIKey(for: "review_fixes_test_account"))
        XCTAssertFalse(KeychainService.deleteAPIKey(for: "review_fixes_test_account"))
    }

    // MARK: - Dictionary rules without the LLM pass

    func testTextStepRunsForRulesAloneAndForTheLLMAlone() {
        var settings = AppSettings()
        settings.postProcessing.mode = .off
        settings.replacementRules = []
        XCTAssertFalse(settings.hasTextProcessing)

        settings.replacementRules = [ReplacementRule(from: "git hub", to: "GitHub")]
        XCTAssertTrue(settings.hasTextProcessing, "an enabled rule must run even when the LLM pass is off")

        settings.replacementRules = [ReplacementRule(from: "git hub", to: "GitHub", isEnabled: false), ReplacementRule(from: "", to: "x")]
        XCTAssertFalse(settings.hasTextProcessing, "disabled and empty rules do nothing")

        settings.replacementRules = []
        settings.postProcessing.mode = .cleanup
        XCTAssertTrue(settings.hasTextProcessing)
    }

    // MARK: - Language badge

    func testLanguageBadgeShowsTheLanguageCode() {
        XCTAssertEqual(AppSettings.languageDisplay("auto"), "AUTO")
        XCTAssertEqual(AppSettings.languageDisplay(""), "AUTO")
        XCTAssertEqual(AppSettings.languageDisplay("ar"), "AR")
        XCTAssertEqual(AppSettings.languageDisplay("ar-SA"), "AR")
        XCTAssertEqual(AppSettings.languageDisplay("en-US"), "EN")
        XCTAssertEqual(AppSettings.languageDisplay("fr"), "FR")
        XCTAssertEqual(AppSettings.languageDisplay("de"), "DE")
        XCTAssertEqual(AppSettings.languageDisplay(" en-US "), "EN")
        XCTAssertEqual(AppSettings.languageDisplay("auto "), "AUTO")
        XCTAssertEqual(AppSettings.languageDisplay(GeminiLocaleCatalog.arabicEnglish), "AR")
    }

    // MARK: - Pipeline state

    func testBusyStates() {
        XCTAssertFalse(PipelineState.idle.isBusy)
        XCTAssertFalse(PipelineState.error("x").isBusy)
        XCTAssertTrue(PipelineState.recording.isBusy)
        XCTAssertTrue(PipelineState.processing.isBusy)
    }

    // MARK: - Pipeline lifecycle

    private struct StubTranscriber: TranscriptionProvider {
        let providerID: String
        var displayName: String { providerID }
        var requiresNetwork: Bool { true }
        var requiresAPIKey: Bool { true }
        var supportedLanguages: [String] { ["en"] }
        var availableModels: [String] { ["m"] }
        func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
            TranscriptionResult(text: "stub", language: language, duration: nil, provider: providerID)
        }
    }

    /// An AppState with shortcut listening off, whatever permissions the
    /// machine running the tests has.
    @MainActor
    private func makeAppStateWithListeningOff() -> AppState {
        let appState = AppState()
        appState.suppressToggle = true
        appState.isDictationEnabled = false
        appState.suppressToggle = false
        appState.pipeline?.stop()
        appState.pipeline = nil
        appState.settings.activeProviderID = "groq"
        return appState
    }

    /// The Dictate button keeps a pipeline alive while listening is off. A
    /// settings change must not leave it pointing at the previous provider.
    @MainActor
    func testSavingSettingsDropsAStaleDictateButtonPipeline() {
        let appState = makeAppStateWithListeningOff()
        appState.pipeline = DictationPipeline(transcriber: StubTranscriber(providerID: "groq"))
        appState.lastPipelineConfigKey = appState.pipelineConfigKey
        appState.saveSettings()
        XCTAssertNotNil(appState.pipeline, "unchanged settings keep the pipeline")

        appState.lastPipelineConfigKey = "built for other settings"
        appState.saveSettings()
        XCTAssertNil(appState.pipeline, "changed settings drop it: the next press builds a new one")
    }

    @MainActor
    func testKeyChangeDropsTheCachedTranscriberOfThatProviderOnly() {
        let appState = makeAppStateWithListeningOff()
        appState.cachedTranscriber = StubTranscriber(providerID: "openai")
        appState.cachedTranscriberKey = "openai:m"

        appState.apiKeyChanged(forProvider: "cohere")
        XCTAssertNotNil(appState.cachedTranscriber)

        // Not the active provider any more, but its transcriber still holds the old key.
        appState.apiKeyChanged(forProvider: "openai")
        XCTAssertNil(appState.cachedTranscriber)
        XCTAssertEqual(appState.cachedTranscriberKey, "")
    }

    @MainActor
    func testKeyChangeForTheActiveProviderDropsTheDictateButtonPipeline() {
        let appState = makeAppStateWithListeningOff()
        appState.cachedTranscriber = StubTranscriber(providerID: "groq")
        appState.cachedTranscriberKey = appState.settings.activeTranscriberCacheKey
        appState.pipeline = DictationPipeline(transcriber: StubTranscriber(providerID: "groq"))
        appState.lastPipelineConfigKey = appState.pipelineConfigKey

        appState.apiKeyChanged(forProvider: "groq")
        XCTAssertNil(appState.cachedTranscriber)
        XCTAssertNil(appState.pipeline)
    }

    /// The A/B second provider is built from its own endpoint and options, so
    /// changing them must restart the pipeline.
    @MainActor
    func testComparisonProviderSettingsArePartOfTheRestartKey() {
        let appState = makeAppStateWithListeningOff()
        appState.settings.abCompareEnabled = true
        appState.settings.abSecondProviderID = "azure-openai"
        appState.settings.azureOpenAI.endpoint = "https://one.openai.azure.com"
        let before = appState.pipelineConfigKey
        appState.settings.azureOpenAI.endpoint = "https://two.openai.azure.com"
        XCTAssertNotEqual(before, appState.pipelineConfigKey)

        appState.settings.abSecondProviderID = "inworld"
        let profileOff = appState.pipelineConfigKey
        appState.settings.inworld.enableVoiceProfile.toggle()
        XCTAssertNotEqual(profileOff, appState.pipelineConfigKey)
    }

    func testCacheKeyOfTheActiveProviderMatchesItsPerProviderKey() {
        var settings = AppSettings()
        for id in ["groq", "elevenlabs", "openai", "cohere", "openrouter", "azure-openai", "azure-speech", "google", "inworld", "local-whisper"] {
            settings.activeProviderID = id
            XCTAssertEqual(settings.activeTranscriberCacheKey, settings.transcriberCacheKey(forProvider: id), id)
        }
        settings.activeProviderID = "google-gemini"
        XCTAssertEqual(
            settings.activeTranscriberCacheKey,
            "\(settings.transcriberCacheKey(forProvider: "google-gemini")):\(settings.activeModel)")
    }

    /// A Gemini transcriber is built with its vocabulary and mode, so a change
    /// must rebuild it: removed vocabulary must not keep being sent.
    func testGeminiOptionsArePartOfItsCacheKey() {
        var settings = AppSettings()
        settings.activeProviderID = "google-gemini"
        settings.gemini.customVocabulary = ["TonoTap"]
        let withWord = settings.activeTranscriberCacheKey
        settings.gemini.customVocabulary = []
        XCTAssertNotEqual(withWord, settings.activeTranscriberCacheKey)

        let before = settings.transcriberCacheKey(forProvider: "google-gemini")
        settings.gemini.enableDiarization.toggle()
        XCTAssertNotEqual(before, settings.transcriberCacheKey(forProvider: "google-gemini"))
    }

    /// A start that fails (here: no API key, the Keychain is off under tests)
    /// must leave the Listen for Shortcut toggle off and keep no pipeline.
    @MainActor
    func testFailedStartLeavesListeningOffAndNoPipeline() {
        let appState = makeAppStateWithListeningOff()
        appState.cachedTranscriber = nil
        appState.cachedTranscriberKey = ""
        appState.suppressToggle = true
        appState.isDictationEnabled = true
        appState.suppressToggle = false

        appState.startPipeline()
        XCTAssertFalse(appState.isDictationEnabled)
        XCTAssertNil(appState.pipeline)

        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertFalse(appState.isDictationEnabled)
    }

    /// With no bindings the pipeline serves the Dictate button only: it must
    /// not report an invalid shortcut, and it installs no event tap.
    @MainActor
    func testPipelineStartsWithoutShortcuts() {
        let pipeline = DictationPipeline(transcriber: StubTranscriber(providerID: "groq"))
        pipeline.start(bindings: [], mode: .toggle, model: "m", language: "en")
        XCTAssertFalse(pipeline.state.isError)
        XCTAssertFalse(pipeline.state.isBusy)
        pipeline.stop()
    }
}
