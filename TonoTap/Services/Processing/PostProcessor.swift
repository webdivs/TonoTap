import Foundation

/// LLM pass over a transcription via Groq's chat completions endpoint
/// (reuses the stored Groq API key: no extra configuration).
enum PostProcessor {
    private static let endpoint: URL = {
        guard let url = URL(string: "https://api.groq.com/openai/v1/chat/completions") else {
            preconditionFailure("Invalid Groq chat endpoint URL")
        }
        return url
    }()

    enum PostProcessError: LocalizedError {
        case missingGroqKey
        case badResponse(String)

        var errorDescription: String? {
            switch self {
            case .missingGroqKey:
                "Post-processing needs a Groq API key (Providers → Groq)."
            case .badResponse(let message):
                "Post-processing failed: \(message)"
            }
        }
    }

    /// Rewrites `text` according to the configured mode. Throws on any failure:
    /// callers must fall back to the raw text so pasting is never blocked.
    static func process(_ text: String, settings: PostProcessingSettings) async throws -> String {
        guard var systemPrompt = settings.mode.systemPrompt else { return text }
        guard let apiKey = KeychainService.getAPIKey(for: "api_key") else {
            throw PostProcessError.missingGroqKey
        }

        let instruction = settings.customInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !instruction.isEmpty {
            systemPrompt += "\n\nAdditional user guidance:\n\(instruction)"
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: requestBody(text: text, systemPrompt: systemPrompt, settings: settings))

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            throw PostProcessError.badResponse("HTTP \(code) \(bodyText.prefix(200))")
        }

        struct ChatResponse: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String }
                let message: Message
            }
            let choices: [Choice]
        }
        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        guard
            let content = decoded.choices.first?.message.content
                .trimmingCharacters(in: .whitespacesAndNewlines),
            !content.isEmpty
        else {
            throw PostProcessError.badResponse("empty completion")
        }
        return content
    }

    /// Chat request body. The model is re-checked against the tested list so a
    /// value set in memory (not only one loaded from disk) can never reach Groq.
    static func requestBody(text: String, systemPrompt: String, settings: PostProcessingSettings) -> [String: Any] {
        [
            "model": PostProcessingSettings.validModel(settings.model),
            "temperature": 0.2,
            "reasoning_effort": settings.reasoningEffort.rawValue,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": text],
            ],
        ]
    }
}

/// Combined output stage: dictionary replacements (always) + optional LLM pass.
/// Split into two steps because A/B comparison shows replaced text first and
/// runs the LLM only on the transcript the user picks.
enum OutputProcessor {
    static func applyReplacements(_ text: String, settings: AppSettings) -> String {
        TextReplacer.apply(settings.replacementRules, to: text)
    }

    /// Returns the processed text, or nil if the mode is off.
    /// Throws on LLM failure: caller falls back to the input text.
    static func applyLLMIfEnabled(_ text: String, settings: AppSettings) async throws -> String? {
        guard settings.postProcessing.mode != .off else { return nil }
        return try await PostProcessor.process(text, settings: settings.postProcessing)
    }
}
