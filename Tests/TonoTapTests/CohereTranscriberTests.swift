import XCTest

@testable import TonoTap

final class CohereTranscriberTests: XCTestCase {
    func test_providerMetadataListsTranscribe2ThenArabicModel() {
        let transcriber = CohereTranscriber(apiKey: " test-key ")

        XCTAssertEqual(transcriber.providerID, "cohere")
        XCTAssertEqual(transcriber.availableModels, ["cohere-transcribe-2.0", "cohere-transcribe-arabic-07-2026"])
        XCTAssertEqual(transcriber.supportedLanguages, ["ar", "en"])
    }

    func test_requestUsesV2EndpointTrimmedBearerKeyAndExactModel() throws {
        let transcriber = CohereTranscriber(apiKey: "  trial-key\n")
        let request = try transcriber.makeRequest(
            audioData: Data([0x52, 0x49, 0x46, 0x46]),
            model: "ignored-model",
            language: "ar",
            boundary: "TestBoundary"
        )

        XCTAssertEqual(request.url?.absoluteString, "https://api.cohere.com/v2/audio/transcriptions")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.timeoutInterval, 30)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer trial-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "multipart/form-data; boundary=TestBoundary")

        let body = try XCTUnwrap(String(data: try XCTUnwrap(request.httpBody), encoding: .isoLatin1))
        // An unknown model never reaches Cohere: it falls back to the default.
        XCTAssertTrue(body.contains("name=\"model\"\r\n\r\ncohere-transcribe-2.0\r\n"))
        XCTAssertTrue(body.contains("name=\"language\"\r\n\r\nar\r\n"))
        XCTAssertTrue(body.contains("name=\"file\"; filename=\"audio.wav\""))
        XCTAssertLessThan(
            try XCTUnwrap(body.range(of: "name=\"language\"")?.lowerBound),
            try XCTUnwrap(body.range(of: "name=\"file\"")?.lowerBound))
    }

    func test_decodeResponseTrimsTranscript() throws {
        let transcriber = CohereTranscriber(apiKey: "key")
        let result = try transcriber.decodeResponse(Data(#"{"text":"  مرحباً بالعالم  "}"#.utf8))

        XCTAssertEqual(result.text, "مرحباً بالعالم")
        XCTAssertEqual(result.language, nil)
        XCTAssertEqual(result.provider, "Cohere Transcribe")
    }

    @MainActor
    func test_registryContainsCohereDescriptor() throws {
        let descriptor = try XCTUnwrap(ProviderRegistry.shared.all.first { $0.id == "cohere" })

        XCTAssertEqual(descriptor.keychainAccount, "cohere_api_key")
        XCTAssertEqual(descriptor.availableModels, ["cohere-transcribe-2.0", "cohere-transcribe-arabic-07-2026"])
        XCTAssertEqual(descriptor.defaultModel, "cohere-transcribe-2.0")
        XCTAssertEqual(descriptor.defaultLanguage, "en")
    }
}
