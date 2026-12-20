import Foundation

/// Azure OpenAI speech-to-text on the user's own resource. The model is the
/// DEPLOYMENT name (ours are named after the model). Uses the deployment path
/// with an api-version; the newer `/openai/v1/audio/transcriptions` path
/// returned DeploymentNotFound for these deployments (Oct 2026).
/// `gpt-live-transcribe` and `gpt-realtime-whisper` are realtime-only
/// (REST answers OperationNotSupported), so they are not listed.
struct AzureOpenAITranscriber: TranscriptionProvider {
    let apiKey: String
    /// Resource endpoint, e.g. `https://my-resource.openai.azure.com`.
    let endpoint: String

    var providerID: String { "azure-openai" }
    var displayName: String { "Azure OpenAI" }
    var requiresNetwork: Bool { true }
    var requiresAPIKey: Bool { true }
    var supportedLanguages: [String] { Self.languages }
    var availableModels: [String] { Self.models }

    static let defaultModel = "gpt-transcribe"
    static let models = [
        defaultModel, "gpt-4o-mini-transcribe", "whisper",
        "gpt-4o-transcribe-diarize", "gpt-4o-transcribe",
    ]
    static let languages = ["auto", "ar", "en", "es", "fr", "de", "it", "ja", "ko", "pt", "ru", "zh"]
    static let apiVersion = "2025-04-01-preview"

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

        struct AzureResponse: Decodable {
            let text: String
        }
        let decoded: AzureResponse
        do {
            decoded = try JSONDecoder().decode(AzureResponse.self, from: data)
        } catch {
            throw TranscriptionError.invalidResponse("Failed to parse Azure OpenAI JSON: \(error)")
        }
        return TranscriptionResult(
            text: decoded.text.trimmingCharacters(in: .whitespacesAndNewlines),
            language: nil,
            duration: nil,
            provider: displayName
        )
    }

    /// Internal for deterministic request-shape tests without a network call.
    func makeRequest(audioData: Data, model: String, language: String, boundary: String) throws -> URLRequest {
        let deployment = model.isEmpty ? Self.defaultModel : model
        let url = try Self.url(endpoint: endpoint, deployment: deployment)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "api-key")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = MultipartForm.body(
            boundary: boundary,
            fields: Self.formFields(deployment: deployment, language: language),
            audioData: audioData)
        return request
    }

    static func url(endpoint: String, deployment: String) throws -> URL {
        let base = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let path = deployment.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? deployment
        guard base.hasPrefix("https://"),
            let url = URL(string: "\(base)/openai/deployments/\(path)/audio/transcriptions?api-version=\(apiVersion)")
        else {
            throw TranscriptionError.invalidResponse(
                "Set the Azure OpenAI endpoint (https://<resource>.openai.azure.com) in Providers.")
        }
        return url
    }

    /// Same fields as OpenAI for the same model family; the diarize model
    /// also needs `chunking_strategy`.
    static func formFields(deployment: String, language: String) -> [(String, String)] {
        var fields = OpenAITranscriber.formFields(model: deployment, language: language, prompt: "")
        if deployment.contains("diarize") { fields.append(("chunking_strategy", "auto")) }
        return fields
    }
}

/// Shared multipart encoder: text fields first, then the WAV as `file`.
enum MultipartForm {
    static func body(
        boundary: String, fields: [(String, String)], audioData: Data,
        fileField: String = "file"
    ) -> Data {
        var body = Data()
        let crlf = "\r\n"
        for (name, value) in fields {
            body.append(Data("--\(boundary)\(crlf)".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\(crlf)\(crlf)".utf8))
            body.append(Data("\(value)\(crlf)".utf8))
        }
        body.append(Data("--\(boundary)\(crlf)".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"\(fileField)\"; filename=\"audio.wav\"\(crlf)".utf8))
        body.append(Data("Content-Type: audio/wav\(crlf)\(crlf)".utf8))
        body.append(audioData)
        body.append(Data(crlf.utf8))
        body.append(Data("--\(boundary)--\(crlf)".utf8))
        return body
    }
}
