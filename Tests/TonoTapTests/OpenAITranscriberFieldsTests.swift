import XCTest

@testable import TonoTap

/// gpt-transcribe uses `languages[]` and rejects the older optional fields;
/// the gpt-4o family and whisper-1 keep `language` + `temperature`.
final class OpenAITranscriberFieldsTests: XCTestCase {
    private func names(_ fields: [(String, String)]) -> [String] { fields.map(\.0) }
    private func value(_ name: String, in fields: [(String, String)]) -> String? {
        fields.first { $0.0 == name }?.1
    }

    func testGPTTranscribeUsesLanguagesArrayAndNoTemperature() {
        let fields = OpenAITranscriber.formFields(model: "gpt-transcribe", language: "ar", prompt: "")
        XCTAssertEqual(names(fields), ["model", "languages[]", "response_format"])
        XCTAssertEqual(value("languages[]", in: fields), "ar")
        XCTAssertEqual(value("response_format", in: fields), "json")
    }

    func testOlderModelsKeepLanguageAndTemperature() {
        for model in ["gpt-4o-transcribe", "gpt-4o-mini-transcribe", "whisper-1"] {
            let fields = OpenAITranscriber.formFields(model: model, language: "en", prompt: "")
            XCTAssertEqual(names(fields), ["model", "language", "temperature", "response_format"], model)
            XCTAssertNil(value("languages[]", in: fields), model)
        }
    }

    func testAutoLanguageOmitsLanguageFields() {
        let new = OpenAITranscriber.formFields(model: "gpt-transcribe", language: "auto", prompt: "")
        let old = OpenAITranscriber.formFields(model: "gpt-4o-transcribe", language: "", prompt: "")
        XCTAssertNil(value("languages[]", in: new))
        XCTAssertNil(value("language", in: old))
    }

    func testPromptIsSentWhenSet() {
        let fields = OpenAITranscriber.formFields(model: "gpt-transcribe", language: "ar", prompt: "مرحبا.")
        XCTAssertEqual(value("prompt", in: fields), "مرحبا.")
    }

    func testEmptyModelFallsBackToTheNewDefault() {
        let fields = OpenAITranscriber.formFields(model: "", language: "ar", prompt: "")
        XCTAssertEqual(value("model", in: fields), "gpt-transcribe")
        XCTAssertEqual(OpenAITranscriber.defaultModel, "gpt-transcribe")
        XCTAssertEqual(AppSettings().openAI.model, "gpt-transcribe")
    }
}
