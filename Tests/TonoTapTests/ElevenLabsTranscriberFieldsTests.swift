import XCTest

@testable import TonoTap

final class ElevenLabsTranscriberFieldsTests: XCTestCase {
    private func values(_ name: String, in fields: [(String, String)]) -> [String] {
        fields.filter { $0.0 == name }.map(\.1)
    }

    func testBaseFieldsKeepDictationOutputClean() {
        let fields = ElevenLabsTranscriber.formFields(model: "", language: "ar", keyterms: [], removeFillers: false)
        XCTAssertEqual(values("model_id", in: fields), ["scribe_v3"])
        XCTAssertEqual(values("language_code", in: fields), ["ar"])
        XCTAssertEqual(values("tag_audio_events", in: fields), ["false"])
        XCTAssertTrue(values("no_verbatim", in: fields).isEmpty)
        XCTAssertTrue(values("keyterms", in: fields).isEmpty)
    }

    func testAutoLanguageOmitsLanguageCode() {
        let fields = ElevenLabsTranscriber.formFields(model: "scribe_v2", language: "auto", keyterms: [], removeFillers: false)
        XCTAssertTrue(values("language_code", in: fields).isEmpty)
    }

    func testRemoveFillersSendsNoVerbatimOnlyForCurrentModels() {
        let v3 = ElevenLabsTranscriber.formFields(model: "scribe_v3", language: "ar", keyterms: [], removeFillers: true)
        let v2 = ElevenLabsTranscriber.formFields(model: "scribe_v2", language: "ar", keyterms: [], removeFillers: true)
        let v1 = ElevenLabsTranscriber.formFields(model: "scribe_v1", language: "ar", keyterms: [], removeFillers: true)
        XCTAssertEqual(values("no_verbatim", in: v3), ["true"])
        XCTAssertEqual(values("no_verbatim", in: v2), ["true"])
        XCTAssertTrue(values("no_verbatim", in: v1).isEmpty)
    }

    func testEachKeytermIsItsOwnRepeatedField() {
        let fields = ElevenLabsTranscriber.formFields(
            model: "scribe_v2", language: "ar",
            keyterms: ["TonoTap", "SwiftUI"], removeFillers: false)
        XCTAssertEqual(values("keyterms", in: fields), ["TonoTap", "SwiftUI"])
    }

    func testInvalidKeytermsAreDropped() {
        let long = String(repeating: "a", count: 50)
        let terms = ["  TonoTap ", "", long, "one two three four five six", "tonotap", "Gemini Live"]
        XCTAssertEqual(ElevenLabsTranscriber.validKeyterms(terms), ["TonoTap", "Gemini Live"])
    }

    func testKeytermsAreCappedAtOneThousand() {
        let terms = (0..<1200).map { "term\($0)" }
        XCTAssertEqual(ElevenLabsTranscriber.validKeyterms(terms).count, 1000)
    }

    func testSavedScribeV1MigratesToDefault() throws {
        let json = #"{"model":"scribe_v1","language":"ar"}"#.data(using: .utf8)!
        let settings = try JSONDecoder().decode(ElevenLabsProviderSettings.self, from: json)
        XCTAssertEqual(settings.model, "scribe_v3")
        XCTAssertEqual(settings.keyterms, [])
        XCTAssertFalse(settings.removeFillers)
    }

    func testCacheKeyChangesWithKeyterms() {
        var settings = AppSettings()
        settings.activeProviderID = "elevenlabs"
        let before = settings.activeTranscriberCacheKey
        settings.elevenLabs.keyterms = ["TonoTap"]
        XCTAssertNotEqual(before, settings.activeTranscriberCacheKey)
    }
}
