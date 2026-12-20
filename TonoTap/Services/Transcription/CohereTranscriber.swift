import Foundation

/// Cohere speech-to-text. `cohere-transcribe-2.0` (Dec 2026) is Cohere's
/// recommended model and, per Cohere, outperforms the Arabic-specialized model,
/// which stays in the list for rollback (same request and response shape).
struct CohereTranscriber: TranscriptionProvider {
    static let defaultModel = "cohere-transcribe-2.0"
    static let arabicModel = "cohere-transcribe-arabic-07-2026"
    static let models = [defaultModel, arabicModel]

    let apiKey: String

    var providerID: String { "cohere" }
    var displayName: String { "Cohere Transcribe" }
    var requiresNetwork: Bool { true }
    var requiresAPIKey: Bool { true }
    var supportedLanguages: [String] { ["ar", "en"] }
    var availableModels: [String] { Self.models }

    private static let endpoint: URL = {
        guard let url = URL(string: "https://api.cohere.com/v2/audio/transcriptions") else {
            preconditionFailure("Invalid Cohere transcription endpoint URL")
        }
        return url
    }()

    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
        let request = try makeRequest(
            audioData: audioData,
            model: model,
            language: language,
            boundary: "Boundary-\(UUID().uuidString)"
        )

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw TranscriptionError.networkError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw TranscriptionError.invalidResponse("Not an HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw TranscriptionError.serverError(statusCode: http.statusCode, message: body)
        }

        return try decodeResponse(data)
    }

    /// Internal for deterministic request-shape tests without making a network call.
    func makeRequest(
        audioData: Data,
        model: String,
        language: String,
        boundary: String
    ) throws -> URLRequest {
        guard supportedLanguages.contains(language) else {
            throw TranscriptionError.invalidResponse(
                "Cohere Transcribe supports only 'ar' and 'en' here; received '\(language)'."
            )
        }

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = buildMultipartBody(
            boundary: boundary,
            audioData: audioData,
            model: Self.models.contains(model) ? model : Self.defaultModel,
            language: language
        )
        return request
    }

    /// Internal for response-decoding tests.
    func decodeResponse(_ data: Data) throws -> TranscriptionResult {
        struct CohereResponse: Decodable {
            let text: String
        }

        let decoded: CohereResponse
        do {
            decoded = try JSONDecoder().decode(CohereResponse.self, from: data)
        } catch {
            throw TranscriptionError.invalidResponse("Failed to parse Cohere JSON: \(error)")
        }

        return TranscriptionResult(
            text: decoded.text.trimmingCharacters(in: .whitespacesAndNewlines),
            language: nil,
            duration: nil,
            provider: displayName
        )
    }

    private func buildMultipartBody(boundary: String, audioData: Data, model: String, language: String) -> Data {
        var body = Data()
        let crlf = "\r\n"

        func appendField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\(crlf)".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\(crlf)\(crlf)".utf8))
            body.append(Data("\(value)\(crlf)".utf8))
        }

        appendField("model", model)
        appendField("language", language)

        // Keep the file last, matching Cohere's documented multipart examples.
        body.append(Data("--\(boundary)\(crlf)".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\(crlf)".utf8))
        body.append(Data("Content-Type: audio/wav\(crlf)\(crlf)".utf8))
        body.append(audioData)
        body.append(Data(crlf.utf8))
        body.append(Data("--\(boundary)--\(crlf)".utf8))
        return body
    }
}
