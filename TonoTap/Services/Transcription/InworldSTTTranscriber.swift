import Foundation

/// Inworld STT via the synchronous REST endpoint.
///
/// Note: an earlier revision carried a parallel WebSocket streaming path that was
/// never invoked (the app records fully before transcribing, so streaming adds
/// latency machinery for no benefit). It was removed as dead code: restore from
/// git history if true live streaming is ever needed.
struct InworldSTTTranscriber: TranscriptionProvider {
    let apiKey: String
    var enableVoiceProfile = false
    var voiceProfileTopN = 3
    var voiceProfileThreshold = 0.5

    var providerID: String { "inworld" }
    var displayName: String { "Inworld STT" }
    var requiresNetwork: Bool { true }
    var requiresAPIKey: Bool { true }
    var supportedLanguages: [String] { ["auto", "ar", "en"] }
    var availableModels: [String] { ["inworld/inworld-stt-1"] }

    private static let syncEndpoint: URL = {
        guard let url = URL(string: "https://api.inworld.ai/stt/v1/transcribe") else {
            preconditionFailure("Invalid Inworld STT sync URL")
        }
        return url
    }()

    private static let sampleRate = 16_000
    private static let channels = 1

    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
        guard !audioData.isEmpty else {
            throw TranscriptionError.invalidResponse("No audio data available for Inworld STT.")
        }

        // Send the whole WAV file. Since Oct 2026 the sync API rejects raw
        // headerless PCM ("unsupported audio format - only WAV, MP3, ...");
        // LINEAR16 in the config still describes the samples inside the WAV.
        let wavData = audioData

        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var request = URLRequest(url: Self.syncEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Basic \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var payload = buildConfigMessage(model: model, language: language)
        payload["audioData"] = ["content": wavData.base64EncodedString()]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw TranscriptionError.networkError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw TranscriptionError.invalidResponse("Inworld STT returned a non-HTTP response.")
        }

        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? "No response body"
            throw TranscriptionError.serverError(statusCode: http.statusCode, message: body)
        }

        let envelope: InworldStreamEnvelope
        do {
            envelope = try JSONDecoder().decode(InworldStreamEnvelope.self, from: data)
        } catch {
            throw TranscriptionError.invalidResponse("Could not decode Inworld STT response: \(error.localizedDescription)")
        }

        if let apiError = envelope.apiErrorDescription {
            throw TranscriptionError.invalidResponse(apiError)
        }

        guard let transcription = envelope.transcriptionResult else {
            throw TranscriptionError.invalidResponse("Inworld STT response did not include a transcription.")
        }

        let transcript = transcription.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !transcript.isEmpty else {
            throw TranscriptionError.invalidResponse("Inworld STT returned an empty transcript.")
        }

        return TranscriptionResult(
            text: transcript,
            language: nil,
            duration: nil,
            provider: displayName,
            voiceProfile: transcription.voiceProfile ?? envelope.voiceProfileResult
        )
    }

    private func buildConfigMessage(model: String, language: String) -> [String: Any] {
        var config: [String: Any] = [
            "modelId": model.isEmpty ? "inworld/inworld-stt-1" : model,
            "audioEncoding": "LINEAR16",
            "sampleRateHertz": Self.sampleRate,
            "numberOfChannels": Self.channels,
        ]

        if language != "auto", !language.isEmpty {
            config["language"] = language
        }

        if enableVoiceProfile {
            config["voiceProfileConfig"] = [
                "enableVoiceProfile": true,
                "topN": voiceProfileTopN,
            ]
            config["inworldConfig"] = [
                "voiceProfileThreshold": voiceProfileThreshold
            ]
        }

        return ["transcribeConfig": config]
    }
}

private struct InworldStreamEnvelope: Decodable {
    struct ResultPayload: Decodable {
        let transcription: InworldTranscription?
    }

    struct APIError: Decodable {
        let code: Int?
        let message: String?
    }

    let result: ResultPayload?
    let transcription: InworldTranscription?
    let voiceProfile: VoiceProfile?
    let voiceProfileSnake: VoiceProfile?
    let error: APIError?
    let code: Int?
    let message: String?

    private enum CodingKeys: String, CodingKey {
        case result
        case transcription
        case voiceProfile
        case voiceProfileSnake = "voice_profile"
        case error
        case code
        case message
    }

    var apiErrorDescription: String? {
        if let error {
            return error.message ?? "Inworld STT error code \(error.code ?? -1)."
        }
        if let code, let message {
            return "Inworld STT error \(code): \(message)"
        }
        return nil
    }

    var transcriptionResult: InworldTranscription? {
        result?.transcription ?? transcription
    }

    var voiceProfileResult: VoiceProfile? {
        voiceProfile ?? voiceProfileSnake
    }
}

private struct InworldTranscription: Decodable {
    let transcript: String
    let isFinal: Bool
    let voiceProfile: VoiceProfile?

    private enum CodingKeys: String, CodingKey {
        case transcript
        case isFinal
        case isFinalSnake = "is_final"
        case voiceProfile
        case voiceProfileSnake = "voice_profile"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        transcript = try container.decodeIfPresent(String.self, forKey: .transcript) ?? ""
        isFinal =
            try container.decodeIfPresent(Bool.self, forKey: .isFinal)
            ?? container.decodeIfPresent(Bool.self, forKey: .isFinalSnake)
            ?? false
        voiceProfile =
            try container.decodeIfPresent(VoiceProfile.self, forKey: .voiceProfile)
            ?? container.decodeIfPresent(VoiceProfile.self, forKey: .voiceProfileSnake)
    }
}
