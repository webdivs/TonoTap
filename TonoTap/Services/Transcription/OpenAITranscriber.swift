import Foundation

/// OpenAI speech-to-text via the OpenAI-compatible transcriptions endpoint.
/// `gpt-transcribe` (July 2026) takes `languages[]` instead of `language` and
/// documents only `prompt`/`keywords`/`languages`/`response_format=json`; the
/// gpt-4o family and whisper-1 keep the older fields until they shut down on
/// 2027-02-26. Supports `prompt`, so the built-in Arabic prompt applies.
struct OpenAITranscriber: TranscriptionProvider {
    let apiKey: String
    var initialPrompt: String = ""

    var providerID: String { "openai" }
    var displayName: String { "OpenAI" }
    var requiresNetwork: Bool { true }
    var requiresAPIKey: Bool { true }
    var supportedLanguages: [String] { ["ar", "en", "es", "fr", "de", "it", "ja", "ko", "pt", "ru", "zh"] }
    var availableModels: [String] { Self.models }

    static let defaultModel = "gpt-transcribe"
    static let models = [defaultModel, "gpt-4o-transcribe", "gpt-4o-mini-transcribe", "whisper-1"]

    private static let endpoint: URL = {
        guard let url = URL(string: "https://api.openai.com/v1/audio/transcriptions") else {
            preconditionFailure("Invalid OpenAI API endpoint URL")
        }
        return url
    }()

    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = buildMultipartBody(
            boundary: boundary, audioData: audioData,
            model: model, language: language)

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

        struct OpenAIResponse: Decodable {
            let text: String
        }

        let decoded: OpenAIResponse
        do {
            decoded = try JSONDecoder().decode(OpenAIResponse.self, from: data)
        } catch {
            throw TranscriptionError.invalidResponse("Failed to parse OpenAI JSON: \(error)")
        }

        return TranscriptionResult(
            text: decoded.text.trimmingCharacters(in: .whitespacesAndNewlines),
            language: nil,
            duration: nil,
            provider: displayName
        )
    }

    private func buildMultipartBody(
        boundary: String, audioData: Data,
        model: String, language: String
    ) -> Data {
        var body = Data()
        let crlf = "\r\n"

        func appendField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\(crlf)".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\(crlf)\(crlf)".utf8))
            body.append(Data("\(value)\(crlf)".utf8))
        }

        body.append(Data("--\(boundary)\(crlf)".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\(crlf)".utf8))
        body.append(Data("Content-Type: audio/wav\(crlf)\(crlf)".utf8))
        body.append(audioData)
        body.append(Data(crlf.utf8))

        for (name, value) in Self.formFields(model: model, language: language, prompt: initialPrompt) {
            appendField(name, value)
        }

        body.append(Data("--\(boundary)--\(crlf)".utf8))
        return body
    }

    /// Text fields for the multipart request, in send order. `auto` (or an
    /// empty language) omits the language so the model detects it.
    static func formFields(model: String, language: String, prompt: String) -> [(String, String)] {
        let model = model.isEmpty ? defaultModel : model
        let detect = language.isEmpty || language == "auto"
        var fields: [(String, String)] = [("model", model)]
        if model == "gpt-transcribe" {
            if !detect { fields.append(("languages[]", language)) }
        } else {
            if !detect { fields.append(("language", language)) }
            fields.append(("temperature", "0.0"))
        }
        // json only: gpt-transcribe and the gpt-4o family reject verbose_json,
        // so this provider has no avg_logprob confidence.
        fields.append(("response_format", "json"))
        if !prompt.isEmpty { fields.append(("prompt", prompt)) }
        return fields
    }
}
