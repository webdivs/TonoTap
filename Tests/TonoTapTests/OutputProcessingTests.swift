import XCTest

@testable import TonoTap

final class TextReplacerTests: XCTestCase {

    func test_appliesEnabledRulesInOrder() {
        let rules = [
            ReplacementRule(from: "ريأكت", to: "React"),
            ReplacementRule(from: "جيت هب", to: "GitHub"),
        ]
        let out = TextReplacer.apply(rules, to: "بستخدم ريأكت مع جيت هب")
        XCTAssertEqual(out, "بستخدم React مع GitHub")
    }

    func test_disabledRuleSkipped() {
        let rules = [ReplacementRule(from: "abc", to: "xyz", isEnabled: false)]
        XCTAssertEqual(TextReplacer.apply(rules, to: "abc"), "abc")
    }

    func test_emptyFromIgnored() {
        let rules = [ReplacementRule(from: "", to: "boom")]
        XCTAssertEqual(TextReplacer.apply(rules, to: "hello"), "hello")
    }

    func test_chainedRulesSeeEarlierOutput() {
        // Rules run sequentially: later rules apply to the already-replaced text.
        let rules = [
            ReplacementRule(from: "aa", to: "bb"),
            ReplacementRule(from: "bb", to: "cc"),
        ]
        XCTAssertEqual(TextReplacer.apply(rules, to: "aa"), "cc")
    }

    func test_noRulesReturnsInput() {
        XCTAssertEqual(TextReplacer.apply([], to: "نص عربي"), "نص عربي")
    }

    func test_replacementRuleDecodesDefensively() throws {
        let json = #"{"from":"x","to":"y"}"#.data(using: .utf8)!
        let rule = try JSONDecoder().decode(ReplacementRule.self, from: json)
        XCTAssertTrue(rule.isEnabled, "Missing is_enabled defaults to true")
        XCTAssertEqual(rule.from, "x")
    }
}

final class PostProcessingModeTests: XCTestCase {

    func test_offHasNoSystemPrompt() {
        XCTAssertNil(PostProcessingMode.off.systemPrompt)
        XCTAssertNil(PostProcessingMode.off.badge)
    }

    func test_activeModesHaveSystemPrompts() {
        for mode in PostProcessingMode.allCases where mode != .off {
            XCTAssertNotNil(mode.systemPrompt, "\(mode) must define a system prompt")
            XCTAssertNotNil(mode.badge, "\(mode) must define a badge")
        }
    }

    func test_settingsDecodeDefensively() throws {
        let json = #"{}"#.data(using: .utf8)!
        let settings = try JSONDecoder().decode(PostProcessingSettings.self, from: json)
        XCTAssertEqual(settings.mode, .off)
        XCTAssertFalse(settings.model.isEmpty)
    }

    func test_rawValuesStable() {
        // Persisted in settings.json: renaming cases must keep these strings.
        XCTAssertEqual(PostProcessingMode.translateToEnglish.rawValue, "translate_en")
        XCTAssertEqual(PostProcessingMode.promptPolish.rawValue, "prompt_polish")
    }
}

final class TranscriptionEntryRawTextTests: XCTestCase {

    func test_legacyEntryWithoutRawTextDecodes() throws {
        let json = """
            {"id":"\(UUID().uuidString)","text":"hello","timestamp":700000000,
             "providerID":"groq","modelName":"m","status":"success"}
            """.data(using: .utf8)!
        let entry = try JSONDecoder().decode(TranscriptionEntry.self, from: json)
        XCTAssertNil(entry.rawText)
        XCTAssertEqual(entry.text, "hello")
    }
}

// MARK: - A/B secondary language adaptation

@MainActor
final class SecondaryLanguageAdaptationTests: XCTestCase {

    func test_adaptLanguage_googleGetsBCP47() {
        XCTAssertEqual(DictationPipeline.adaptLanguage("ar", forProvider: "google"), "ar-SA")
        XCTAssertEqual(DictationPipeline.adaptLanguage("en", forProvider: "google"), "en-US")
        XCTAssertEqual(DictationPipeline.adaptLanguage("ar-EG", forProvider: "google"), "ar-EG")
        XCTAssertEqual(DictationPipeline.adaptLanguage("auto", forProvider: "google"), "auto")
    }

    func test_adaptLanguage_shortCodeProvidersPassThrough() {
        XCTAssertEqual(DictationPipeline.adaptLanguage("ar", forProvider: "groq"), "ar")
        XCTAssertEqual(DictationPipeline.adaptLanguage("en", forProvider: "elevenlabs"), "en")
        XCTAssertEqual(DictationPipeline.adaptLanguage("auto", forProvider: "inworld"), "auto")
    }
}
