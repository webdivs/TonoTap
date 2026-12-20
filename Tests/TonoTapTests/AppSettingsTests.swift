import XCTest

@testable import TonoTap

final class AppSettingsTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TonoTapTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    func test_defaultValues() {
        let settings = AppSettings.default
        XCTAssertEqual(settings.activeProviderID, "groq")
        XCTAssertEqual(settings.groq.model, "whisper-large-v3")
        XCTAssertEqual(settings.groq.language, "en")
        XCTAssertEqual(settings.google.model, "latest_long")
        XCTAssertEqual(settings.google.languageCode, "en-US")
        XCTAssertEqual(settings.inworld.model, "inworld/inworld-stt-1")
        XCTAssertEqual(settings.inworld.language, "en")
        XCTAssertFalse(settings.inworld.enableVoiceProfile)
        XCTAssertEqual(settings.cohere.model, "cohere-transcribe-2.0")
        XCTAssertEqual(settings.cohere.language, "en")
        XCTAssertEqual(settings.hotkey, "Ctrl+Cmd+G")
        XCTAssertEqual(settings.hotkeyMode, .toggle)
    }

    func test_codableRoundTrip() throws {
        var original = AppSettings()
        original.groq.model = "whisper-large-v3-turbo"
        original.groq.language = "en"
        original.hotkey = "F7"
        original.hotkeyMode = .toggle
        original.activeProviderID = "groq"
        original.cohere.language = "en"

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(original)

        let decoder = JSONDecoder()
        let decoded = try decoder.decode(AppSettings.self, from: data)

        XCTAssertEqual(decoded.groq.model, original.groq.model)
        XCTAssertEqual(decoded.groq.language, original.groq.language)
        XCTAssertEqual(decoded.hotkey, original.hotkey)
        XCTAssertEqual(decoded.hotkeyMode, original.hotkeyMode)
        XCTAssertEqual(decoded.activeProviderID, original.activeProviderID)
        XCTAssertEqual(decoded.cohere.model, original.cohere.model)
        XCTAssertEqual(decoded.cohere.language, "en")
    }

    func test_jsonUsesSnakeCaseKeys() throws {
        var settings = AppSettings()
        settings.hotkeyMode = .toggle
        settings.activeProviderID = "google"
        let data = try JSONEncoder().encode(settings)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertTrue(json.contains("hotkey_mode"), "JSON should use 'hotkey_mode' snake_case key")
        XCTAssertFalse(json.contains("\"hotkeyMode\""), "JSON should not use camelCase 'hotkeyMode'")
        XCTAssertTrue(json.contains("active_provider_id"), "JSON should use 'active_provider_id' snake_case key")
    }

    func test_activeModelAndLanguageComputedHelpers() {
        var settings = AppSettings()

        // Groq provider (default)
        settings.activeProviderID = "groq"
        settings.groq.model = "whisper-large-v3-turbo"
        settings.groq.language = "en"
        XCTAssertEqual(settings.activeModel, "whisper-large-v3-turbo")
        XCTAssertEqual(settings.activeLanguage, "en")

        // Google provider
        settings.activeProviderID = "google"
        settings.google.model = "latest_short"
        settings.google.languageCode = "ar-EG"
        XCTAssertEqual(settings.activeModel, "latest_short")
        XCTAssertEqual(settings.activeLanguage, "ar-EG")

        // Inworld provider
        settings.activeProviderID = "inworld"
        settings.inworld.model = "inworld/inworld-stt-1"
        settings.inworld.language = "auto"
        XCTAssertEqual(settings.activeModel, "inworld/inworld-stt-1")
        XCTAssertEqual(settings.activeLanguage, "auto")
        XCTAssertEqual(settings.activeLanguageDisplay, "AUTO")
    }

    func test_decodingOlderSettingsDefaultsMissingInworldProvider() throws {
        let data = Data(
            """
            {
              "active_provider_id": "google",
              "groq": { "model": "whisper-large-v3", "language": "ar" },
              "google": { "model": "latest_long", "languageCode": "ar-SA" },
              "local_whisper": { "selectedModelID": "large-v3-turbo", "language": "ar" },
              "hotkey": "F7",
              "hotkey_mode": "toggle"
            }
            """.utf8)

        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)

        XCTAssertEqual(decoded.activeProviderID, "google")
        XCTAssertEqual(decoded.hotkey, "F7")
        XCTAssertEqual(decoded.inworld.model, "inworld/inworld-stt-1")
        XCTAssertEqual(decoded.inworld.language, "en")
        XCTAssertEqual(decoded.cohere.model, "cohere-transcribe-2.0")
        XCTAssertEqual(decoded.cohere.language, "en")
    }

    func test_loadReturnsDefaultWhenFileMissing() {
        let loaded = AppSettings.load()
        XCTAssertFalse(loaded.hotkey.isEmpty)
        XCTAssertFalse(loaded.groq.model.isEmpty)
        XCTAssertFalse(loaded.groq.language.isEmpty)
    }

    func test_autoRetryEnabledDefaultFalseAndRoundTrip() throws {
        XCTAssertFalse(AppSettings.default.autoRetryEnabled, "Auto Retry must be off by default")
        var settings = AppSettings()
        XCTAssertFalse(settings.autoRetryEnabled)
        settings.autoRetryEnabled = true
        let data = try JSONEncoder().encode(settings)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("auto_retry_enabled"))
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertTrue(decoded.autoRetryEnabled)
        let oldJSON = Data(
            """
            {"active_provider_id":"groq","groq":{"model":"whisper-large-v3","language":"ar"}}
            """.utf8)
        let oldDecoded = try JSONDecoder().decode(AppSettings.self, from: oldJSON)
        XCTAssertFalse(oldDecoded.autoRetryEnabled, "Old settings without key must decode as false")
    }
}

// MARK: - Per-provider model/language resolution (A/B comparison)

extension AppSettingsTests {

    /// The A/B secondary provider must transcribe with its OWN model:
    /// regression guard for the 404 caused by sending an empty model name.
    func testModelForProviderResolvesEachProvidersOwnModel() {
        var settings = AppSettings.default
        settings.groq.model = "whisper-large-v3"
        settings.elevenLabs.model = "scribe_v2"
        settings.openAI.model = "gpt-4o-transcribe"
        settings.google.model = "latest_long"
        settings.cohere.model = "cohere-transcribe-arabic-07-2026"

        XCTAssertEqual(settings.model(forProvider: "groq"), "whisper-large-v3")
        XCTAssertEqual(settings.model(forProvider: "elevenlabs"), "scribe_v2")
        XCTAssertEqual(settings.model(forProvider: "openai"), "gpt-4o-transcribe")
        XCTAssertEqual(settings.model(forProvider: "google"), "latest_long")
        XCTAssertEqual(settings.model(forProvider: "cohere"), "cohere-transcribe-arabic-07-2026")
        XCTAssertFalse(settings.model(forProvider: "groq").isEmpty)
    }

    func testLanguageForProviderResolvesProviderFormat() {
        var settings = AppSettings.default
        settings.groq.language = "ar"
        settings.google.languageCode = "ar-SA"
        settings.cohere.language = "en"

        XCTAssertEqual(settings.language(forProvider: "groq"), "ar")
        XCTAssertEqual(settings.language(forProvider: "google"), "ar-SA")
        XCTAssertEqual(settings.language(forProvider: "cohere"), "en")
    }
}
