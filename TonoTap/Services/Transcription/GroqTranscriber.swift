import Foundation

struct GroqTranscriber: TranscriptionProvider {
    let apiKey: String
    var initialPrompt: String = ""

    var providerID: String { "groq" }
    var displayName: String { "Groq Cloud" }
    var requiresNetwork: Bool { true }
    var requiresAPIKey: Bool { true }
    var supportedLanguages: [String] { ["ar", "en", "es", "fr", "de", "it", "ja", "ko", "pt", "ru", "zh"] }
    var availableModels: [String] { ["whisper-large-v3", "whisper-large-v3-turbo"] }

    private static let endpoint: URL = {
        guard let url = URL(string: "https://api.groq.com/openai/v1/audio/transcriptions") else {
            preconditionFailure("Invalid Groq API endpoint URL")
        }
        return url
    }()

    func transcribe(
        audioData: Data,
        model: String,
        language: String
    ) async throws -> TranscriptionResult {
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        // Bound the wait so a stalled request can't leave the pipeline stuck
        // in "Transcribing…" indefinitely.
        request.timeoutInterval = 30
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = buildMultipartBody(
            boundary: boundary,
            audioData: audioData,
            model: model,
            language: language
        )

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw TranscriptionError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw TranscriptionError.invalidResponse("Not an HTTP response")
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw TranscriptionError.serverError(statusCode: httpResponse.statusCode, message: body)
        }

        return try parseResponse(data)
    }

    private func parseResponse(_ data: Data) throws -> TranscriptionResult {
        // verbose_json includes top-level `text` plus per-segment metadata
        // (avg_logprob, no_speech_prob). We average the segment log-probs to get
        // a single confidence signal for the dictation.
        struct GroqResponse: Decodable {
            struct Segment: Decodable {
                let avgLogprob: Double?
                enum CodingKeys: String, CodingKey {
                    case avgLogprob = "avg_logprob"
                }
            }
            let text: String
            let language: String?
            let duration: Double?
            let segments: [Segment]?
        }

        let decoded: GroqResponse
        do {
            decoded = try JSONDecoder().decode(GroqResponse.self, from: data)
        } catch {
            throw TranscriptionError.invalidResponse("Failed to parse JSON: \(error)")
        }

        let logprobs = decoded.segments?.compactMap(\.avgLogprob) ?? []
        let avgLogprob = logprobs.isEmpty ? nil : logprobs.reduce(0, +) / Double(logprobs.count)

        return TranscriptionResult(
            text: decoded.text,
            language: decoded.language,
            duration: decoded.duration,
            provider: displayName,
            avgLogprob: avgLogprob
        )
    }

    private func buildMultipartBody(
        boundary: String,
        audioData: Data,
        model: String,
        language: String
    ) -> Data {
        var body = Data()
        let crlf = "\r\n"

        func appendField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\(crlf)".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\(crlf)\(crlf)".utf8))
            body.append(Data("\(value)\(crlf)".utf8))
        }

        // File field
        body.append(Data("--\(boundary)\(crlf)".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\(crlf)".utf8))
        body.append(Data("Content-Type: audio/wav\(crlf)\(crlf)".utf8))
        body.append(audioData)
        body.append(Data(crlf.utf8))

        // Text fields
        appendField("model", model)
        appendField("language", language)
        appendField("temperature", "0.0")
        // verbose_json gives us per-segment avg_logprob for confidence diagnostics.
        appendField("response_format", "verbose_json")

        // Initial prompt (optional)
        if !initialPrompt.isEmpty {
            appendField("prompt", initialPrompt)
        }

        // Closing boundary
        body.append(Data("--\(boundary)--\(crlf)".utf8))

        return body
    }
}
