import Foundation

/// OpenRouter speech-to-text: one key, many hosted STT models, through the
/// OpenAI-compatible `POST /api/v1/audio/transcriptions` (multipart, `file` +
/// `model`). Documented optional fields are `language` (ISO-639-1, omitted for
/// auto-detect), `temperature`, `response_format` (json | verbose_json) and
/// `keyterms[]`; there is no `prompt`. Max upload is 25 MB (~13 min of our WAV).
struct OpenRouterTranscriber: TranscriptionProvider {
    let apiKey: String

    var providerID: String { "openrouter" }
    var displayName: String { "OpenRouter" }
    var requiresNetwork: Bool { true }
    var requiresAPIKey: Bool { true }
    var supportedLanguages: [String] { Self.languages }
    var availableModels: [String] { Self.models }

    static let defaultModel = "mistralai/voxtral-small-transcribe-3-0"
    /// Every OpenRouter STT model that returned usable Arabic in a live test
    /// (Oct-Dec 2026), best first. MAI-Transcribe 1.5 expires on 2026-12-22. Left out: OpenAI's models (OpenRouter's
    /// upstream returned 401), NVIDIA Parakeet and Moondream Parakeet Ultra (no
    /// Arabic) and Fish Audio Transcribe 1 Pro (puts speaker tags into the text).
    static let models = [
        defaultModel,
        "mistralai/voxtral-mini-transcribe-3-0",
        "microsoft/mai-transcribe-2.5",
        "microsoft/mai-transcribe-2",
        "x-ai/grok-stt-2.0",
        "google/gemini-3.5-transcribe",
        "elevenlabs/scribe-v2",
        "assemblyai/universal-3-6-pro",
        "assemblyai/universal-3-5-pro",
        "mistralai/voxtral-small-24b-2507-stt",
        "mistralai/voxtral-mini-transcribe",
        "mistralai/voxtral-mini-3b-2507",
        "deepgram/nova-3",
        "google/chirp-3",
        "openai/whisper-large-v3",
        "openai/whisper-large-v3-turbo",
        "qwen/qwen3-asr-1.7b",
        "qwen/qwen3-asr-0.6b",
        "fish-audio/transcribe-1",
        "meta/muse-voice-transcribe-1.0",
        "nvidia/nemotron-3.5-asr-streaming-multilingual-0.6b",
        "nvidia/nemotron-3.5-transcribe",
        "elevenlabs/scribe-v2-medical",
    ]
    /// Voxtral's documented languages, Arabic included. Other models accept
    /// more; the picker stays on this common set.
    static let languages = ["auto", "ar", "en", "fr", "de", "es", "it", "pt", "nl", "hi"]

    private static let endpoint: URL = {
        guard let url = URL(string: "https://openrouter.ai/api/v1/audio/transcriptions") else {
            preconditionFailure("Invalid OpenRouter transcription endpoint URL")
        }
        return url
    }()

    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
        let request = makeRequest(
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
    func makeRequest(audioData: Data, model: String, language: String, boundary: String) -> URLRequest {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        // Optional app attribution on openrouter.ai dashboards.
        request.setValue("https://github.com/webdivs/TonoTap", forHTTPHeaderField: "HTTP-Referer")
        request.setValue("TonoTap", forHTTPHeaderField: "X-Title")
        request.httpBody = buildMultipartBody(
            boundary: boundary, audioData: audioData,
            fields: Self.formFields(model: model, language: language))
        return request
    }

    /// Text fields in send order. `auto` (or empty) omits `language` so the
    /// model detects it; an empty model falls back to the default.
    static func formFields(model: String, language: String) -> [(String, String)] {
        var fields: [(String, String)] = [("model", model.isEmpty ? defaultModel : model)]
        if !language.isEmpty && language != "auto" { fields.append(("language", language)) }
        fields.append(("temperature", "0"))
        fields.append(("response_format", "json"))
        return fields
    }

    /// Internal for response-decoding tests.
    func decodeResponse(_ data: Data) throws -> TranscriptionResult {
        struct OpenRouterResponse: Decodable {
            let text: String
        }

        let decoded: OpenRouterResponse
        do {
            decoded = try JSONDecoder().decode(OpenRouterResponse.self, from: data)
        } catch {
            throw TranscriptionError.invalidResponse("Failed to parse OpenRouter JSON: \(error)")
        }

        // Some hosted Whisper models return doubled spaces ("هي  في").
        let text = decoded.text
            .replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return TranscriptionResult(
            text: text,
            language: nil,
            duration: nil,
            provider: displayName
        )
    }

    private func buildMultipartBody(boundary: String, audioData: Data, fields: [(String, String)]) -> Data {
        var body = Data()
        let crlf = "\r\n"

        for (name, value) in fields {
            body.append(Data("--\(boundary)\(crlf)".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\(crlf)\(crlf)".utf8))
            body.append(Data("\(value)\(crlf)".utf8))
        }

        body.append(Data("--\(boundary)\(crlf)".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\(crlf)".utf8))
        body.append(Data("Content-Type: audio/wav\(crlf)\(crlf)".utf8))
        body.append(audioData)
        body.append(Data(crlf.utf8))
        body.append(Data("--\(boundary)--\(crlf)".utf8))
        return body
    }
}
