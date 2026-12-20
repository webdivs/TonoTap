import XCTest

@testable import TonoTap

final class EffectivePromptTests: XCTestCase {

    private let settings = AppSettings()

    func test_customPromptWins() {
        let prompt = settings.effectivePrompt(userPrompt: "مصطلحات تقنية", language: "ar")
        XCTAssertEqual(prompt, "مصطلحات تقنية")
    }

    func test_customPromptTrimmed() {
        let prompt = settings.effectivePrompt(userPrompt: "  hello  \n", language: "en")
        XCTAssertEqual(prompt, "hello")
    }

    func test_emptyPromptArabicFallsBackToDefault() {
        let prompt = settings.effectivePrompt(userPrompt: "", language: "ar")
        XCTAssertEqual(prompt, AppSettings.defaultArabicPrompt)
    }

    func test_arabicRegionalCodesGetDefault() {
        for lang in ["ar-SA", "ar-EG", "AR"] {
            XCTAssertEqual(
                settings.effectivePrompt(userPrompt: "", language: lang),
                AppSettings.defaultArabicPrompt,
                "\(lang) should resolve to the Arabic default")
        }
    }

    func test_nonArabicEmptyPromptStaysEmpty() {
        for lang in ["en", "fr", "auto", ""] {
            XCTAssertEqual(
                settings.effectivePrompt(userPrompt: "", language: lang), "",
                "\(lang) must not receive the Arabic prompt")
        }
    }

    func test_whitespaceOnlyPromptTreatedAsEmpty() {
        let prompt = settings.effectivePrompt(userPrompt: "   \n  ", language: "ar")
        XCTAssertEqual(prompt, AppSettings.defaultArabicPrompt)
    }
}

final class ModelCatalogTests: XCTestCase {

    override func setUp() {
        super.setUp()
        L10n.lang = "en"
    }

    func test_knownModelGetsFriendlyName() {
        XCTAssertEqual(ModelCatalog.displayName(for: "whisper-large-v3"), "Whisper Large v3")
        XCTAssertNotNil(ModelCatalog.hint(for: "whisper-large-v3"))
    }

    func test_unknownModelFallsBackToRawID() {
        XCTAssertEqual(ModelCatalog.displayName(for: "some-future-model"), "some-future-model")
        XCTAssertNil(ModelCatalog.hint(for: "some-future-model"))
    }

    func test_arabicNamesWhenArabicUI() {
        L10n.lang = "ar"
        defer { L10n.lang = "en" }
        XCTAssertEqual(ModelCatalog.displayName(for: "whisper-large-v3"), "ويسبر الكبير v3")
    }
}

final class LatencyCompactTests: XCTestCase {
    func test_compactIsSingleLineTotal() {
        let latency = Latency(
            recordSeconds: 1.2, transcribeSeconds: 0.5,
            pasteSeconds: 0.1, totalSeconds: 1.85)
        XCTAssertEqual(latency.compact, "1.9s")
        XCTAssertFalse(latency.compact.contains("\n"))
    }
}
