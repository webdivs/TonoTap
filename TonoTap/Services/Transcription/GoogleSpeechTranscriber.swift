import Foundation

struct GoogleSpeechTranscriber: TranscriptionProvider {
    let apiKey: String

    var providerID: String { "google" }
    var displayName: String { "Google Speech" }
    var requiresNetwork: Bool { true }
    var requiresAPIKey: Bool { true }
    var supportedLanguages: [String] {
        [
            "ar-SA", "ar-EG", "ar-AE", "ar-KW", "ar-JO", "ar-IQ", "ar-MA", "ar-DZ",
            "en-US", "en-GB", "fr-FR", "de-DE", "es-ES", "it-IT", "ja-JP", "ko-KR",
            "pt-BR", "ru-RU", "zh-CN",
        ]
    }
    var availableModels: [String] { ["latest_long", "latest_short", "command_and_search"] }

    private static let baseURL = "https://speech.googleapis.com/v1/speech:recognize"

    /// Google's synchronous `speech:recognize` rejects audio longer than 1 minute.
    /// 16 kHz mono 16-bit PCM → 32,000 bytes per second.
    static let maxDurationSeconds: TimeInterval = 60
    private static let maxSyncSeconds = 60
    private static let bytesPerSecond = 16_000 * 2

    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
        // Strip 44-byte WAV header to get raw PCM
        let pcmData = audioData.count > 44 ? audioData.dropFirst(44) : audioData

        let durationSeconds = pcmData.count / Self.bytesPerSecond
        guard durationSeconds <= Int(Self.maxDurationSeconds) else {
            throw TranscriptionError.invalidResponse(
                "Recording is \(durationSeconds)s: Google Speech (sync) supports up to \(Int(Self.maxDurationSeconds))s. Use a shorter recording or another provider."
            )
        }

        let base64Audio = Data(pcmData).base64EncodedString()

        let body: [String: Any] = [
            "config": [
                "encoding": "LINEAR16",
                "sampleRateHertz": 16000,
                "languageCode": language,
                "model": model,
                "enableAutomaticPunctuation": true,
            ],
            "audio": ["content": base64Audio],
        ]

        guard let url = URL(string: Self.baseURL) else {
            throw TranscriptionError.invalidResponse("Invalid Google API URL")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Header keeps the key out of URLs (query strings end up in proxy/server logs).
        request.setValue(
            apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            forHTTPHeaderField: "X-Goog-Api-Key")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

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

        return try parseResponse(data)
    }

    private func parseResponse(_ data: Data) throws -> TranscriptionResult {
        struct Response: Decodable {
            struct Result: Decodable {
                struct Alternative: Decodable { let transcript: String }
                let alternatives: [Alternative]
            }
            let results: [Result]?
        }

        let decoded = try JSONDecoder().decode(Response.self, from: data)
        // Google splits longer audio into multiple results (one per utterance):
        // taking only the first silently truncates the transcript.
        let text = (decoded.results ?? [])
            .compactMap { $0.alternatives.first?.transcript }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return TranscriptionResult(text: text, language: nil, duration: nil, provider: displayName)
    }
}
