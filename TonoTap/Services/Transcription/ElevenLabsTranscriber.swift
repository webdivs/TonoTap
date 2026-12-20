import Foundation

/// ElevenLabs Scribe speech-to-text (scribe_v3 default since Nov 2026, scribe_v2
/// still offered; scribe_v1 is deprecated).
/// Benchmark leader on Arabic (≈3.1% WER on FLEURS) with explicit support for
/// Egyptian, Gulf, Levantine, and Maghrebi dialects.
struct ElevenLabsTranscriber: TranscriptionProvider {
    let apiKey: String
    var keyterms: [String] = []
    var removeFillers = false

    static let defaultModel = "scribe_v3"
    static let models = [defaultModel, "scribe_v2"]
    /// API limits for `keyterms`.
    static let maxKeyterms = 1000
    static let maxKeytermLength = 50
    static let maxKeytermWords = 5

    var providerID: String { "elevenlabs" }
    var displayName: String { "ElevenLabs Scribe" }
    var requiresNetwork: Bool { true }
    var requiresAPIKey: Bool { true }
    var supportedLanguages: [String] { ["auto", "ar", "en", "fr", "de", "es", "it", "tr"] }
    var availableModels: [String] { Self.models }

    private static let endpoint: URL = {
        guard let url = URL(string: "https://api.elevenlabs.io/v1/speech-to-text") else {
            preconditionFailure("Invalid ElevenLabs STT endpoint URL")
        }
        return url
    }()

    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(
            apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            forHTTPHeaderField: "xi-api-key")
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

        struct ScribeResponse: Decodable {
            let text: String
            let languageCode: String?
            private enum CodingKeys: String, CodingKey {
                case text
                case languageCode = "language_code"
            }
        }

        let decoded: ScribeResponse
        do {
            decoded = try JSONDecoder().decode(ScribeResponse.self, from: data)
        } catch {
            throw TranscriptionError.invalidResponse("Failed to parse ElevenLabs JSON: \(error)")
        }

        return TranscriptionResult(
            text: decoded.text.trimmingCharacters(in: .whitespacesAndNewlines),
            language: decoded.languageCode,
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

        // File field (WAV container, file_format defaults to "other")
        body.append(Data("--\(boundary)\(crlf)".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\(crlf)".utf8))
        body.append(Data("Content-Type: audio/wav\(crlf)\(crlf)".utf8))
        body.append(audioData)
        body.append(Data(crlf.utf8))

        for (name, value) in Self.formFields(
            model: model, language: language,
            keyterms: keyterms, removeFillers: removeFillers)
        {
            appendField(name, value)
        }

        body.append(Data("--\(boundary)--\(crlf)".utf8))
        return body
    }

    /// Text fields for the multipart request, in send order.
    static func formFields(
        model: String, language: String,
        keyterms: [String], removeFillers: Bool
    ) -> [(String, String)] {
        let model = model.isEmpty ? defaultModel : model
        var fields: [(String, String)] = [("model_id", model)]
        // "auto" lets Scribe detect the language; otherwise pass the ISO-639-1 code.
        if language != "auto", !language.isEmpty {
            fields.append(("language_code", language))
        }
        // Dictation output must be clean text: no "(laughter)" style annotations
        // (the API default is true) and no timestamp payload we won't use.
        fields.append(("tag_audio_events", "false"))
        fields.append(("timestamps_granularity", "none"))
        if removeFillers && models.contains(model) {
            fields.append(("no_verbatim", "true"))
        }
        // An array field is sent as one repeated `keyterms` part per term.
        for term in validKeyterms(keyterms) {
            fields.append(("keyterms", term))
        }
        return fields
    }

    /// Terms the API accepts: trimmed, non-empty, under 50 characters, at most
    /// 5 words, de-duplicated, first 1000 kept. Anything else would fail the request.
    static func validKeyterms(_ terms: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in terms {
            let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, term.count < maxKeytermLength,
                term.split(whereSeparator: \.isWhitespace).count <= maxKeytermWords,
                seen.insert(term.lowercased()).inserted
            else { continue }
            result.append(term)
            if result.count == maxKeyterms { break }
        }
        return result
    }
}
