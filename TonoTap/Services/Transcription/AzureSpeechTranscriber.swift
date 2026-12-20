import Foundation

/// Azure AI Speech "fast transcription" (synchronous REST) on the user's own
/// Speech resource. Models:
/// - `azure-speech-standard`: Azure's own recognizer. Needs a locale for
///   Arabic (its no-locale auto mode has no Arabic), no punctuation.
/// - `MAI-Transcribe-2` / `MAI-Transcribe-2.5`: Microsoft's LLM-based models
///   via `enhancedMode`. At most one locale; none means auto-detect. Only in
///   some regions (eastus, westus, westus2, northeurope, centralus, ...).
///   MAI-Transcribe-1.5 left Microsoft's model list in Dec 2026.
struct AzureSpeechTranscriber: TranscriptionProvider {
    let apiKey: String
    /// Resource endpoint, e.g. `https://my-speech.cognitiveservices.azure.com`
    /// or `https://eastus.api.cognitive.microsoft.com`.
    let endpoint: String

    var providerID: String { "azure-speech" }
    var displayName: String { "Azure Speech" }
    var requiresNetwork: Bool { true }
    var requiresAPIKey: Bool { true }
    var supportedLanguages: [String] { Self.languages }
    var availableModels: [String] { Self.models }

    static let standardModel = "azure-speech-standard"
    static let defaultModel = "MAI-Transcribe-2"
    /// 2.5 is selectable but not the default: it tied 2 in a Dec 2026 live
    /// check and its price is not published yet.
    static let models = [defaultModel, "MAI-Transcribe-2.5", standardModel]
    static let languages = [
        "auto", "ar-EG", "ar-SA", "ar-AE", "ar-JO", "ar-KW", "ar-IQ", "ar-LB", "ar-SY",
        "ar-MA", "ar-DZ", "ar-TN", "en-US", "en-GB", "fr-FR", "de-DE", "es-ES",
    ]
    /// Standard model with `auto`: identify between these.
    static let autoLocales = ["ar-EG", "en-US"]
    static let apiVersion = "2025-10-15"

    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
        let request = try makeRequest(
            audioData: audioData, model: model, language: language,
            boundary: "Boundary-\(UUID().uuidString)")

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

    /// Internal for deterministic request-shape tests without a network call.
    func makeRequest(audioData: Data, model: String, language: String, boundary: String) throws -> URLRequest {
        let base = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard base.hasPrefix("https://"),
            let url = URL(string: "\(base)/speechtotext/transcriptions:transcribe?api-version=\(Self.apiVersion)")
        else {
            throw TranscriptionError.invalidResponse(
                "Set the Azure Speech endpoint (https://<resource>.cognitiveservices.azure.com) in Providers.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(
            apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = MultipartForm.body(
            boundary: boundary,
            fields: [("definition", try Self.definition(model: model, language: language))],
            audioData: audioData, fileField: "audio")
        return request
    }

    /// The `definition` JSON string (sorted keys, so tests can compare it).
    static func definition(model: String, language: String) throws -> String {
        let model = model.isEmpty ? defaultModel : model
        let detect = language.isEmpty || language == "auto"
        // "None": the default "Masked" stars out words in dictated text.
        var definition: [String: Any] = ["profanityFilterMode": "None"]
        if model == standardModel {
            definition["locales"] = detect ? autoLocales : [language]
        } else {
            definition["enhancedMode"] = ["enabled": true, "model": model]
            if !detect { definition["locales"] = [language] }
        }
        let data = try JSONSerialization.data(withJSONObject: definition, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    /// Internal for response-decoding tests. Silence returns no phrases.
    func decodeResponse(_ data: Data) throws -> TranscriptionResult {
        struct Phrase: Decodable { let text: String }
        struct SpeechResponse: Decodable {
            let durationMilliseconds: Double?
            let combinedPhrases: [Phrase]?
        }
        let decoded: SpeechResponse
        do {
            decoded = try JSONDecoder().decode(SpeechResponse.self, from: data)
        } catch {
            throw TranscriptionError.invalidResponse("Failed to parse Azure Speech JSON: \(error)")
        }
        let text = (decoded.combinedPhrases ?? []).map(\.text).joined(separator: " ")
        return TranscriptionResult(
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            language: nil,
            duration: decoded.durationMilliseconds.map { $0 / 1000 },
            provider: displayName
        )
    }
}
