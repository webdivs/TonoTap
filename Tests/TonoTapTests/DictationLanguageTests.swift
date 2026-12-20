import XCTest

@testable import TonoTap

/// The menu's Language picker must change the ACTIVE provider's language
/// (it used to skip ElevenLabs, OpenAI, Cohere and Gemini).
final class DictationLanguageTests: XCTestCase {
    func testEachProviderGetsItsOwnFormat() {
        var settings = AppSettings()
        let expectations: [(String, String)] = [
            ("groq", "en"), ("elevenlabs", "en"), ("openai", "en"), ("cohere", "en"), ("openrouter", "en"), ("azure-openai", "en"), ("azure-speech", "en-US"),
            ("inworld", "en"), ("local-whisper", "en"), ("google", "en-US"), ("google-gemini", "en-US"),
        ]
        for (provider, expected) in expectations {
            settings.setDictationLanguage("en", forProvider: provider)
            XCTAssertEqual(settings.language(forProvider: provider), expected, provider)
        }
    }

    func testArabicUsesRegionalDefaults() {
        var settings = AppSettings()
        settings.setDictationLanguage("en", forProvider: "google")
        settings.setDictationLanguage("ar", forProvider: "google")
        XCTAssertEqual(settings.google.languageCode, "ar-SA")
        settings.setDictationLanguage("en", forProvider: "google-gemini")
        settings.setDictationLanguage("ar", forProvider: "google-gemini")
        XCTAssertEqual(settings.gemini.language, "ar-EG")
    }

    func testKeepsAChosenRegionalVariant() {
        var settings = AppSettings()
        settings.google.languageCode = "ar-EG"
        settings.setDictationLanguage("ar", forProvider: "google")
        XCTAssertEqual(settings.google.languageCode, "ar-EG")
    }

    func testActiveLanguageBase() {
        var settings = AppSettings()
        settings.activeProviderID = "elevenlabs"
        settings.elevenLabs.language = "auto"
        XCTAssertNil(settings.activeLanguageBase)
        settings.setDictationLanguage("ar", forProvider: "elevenlabs")
        XCTAssertEqual(settings.activeLanguageBase, "ar")
    }
}
