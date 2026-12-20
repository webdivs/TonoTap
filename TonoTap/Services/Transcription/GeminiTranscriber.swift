import Foundation
import os.log

struct GeminiTranscriber: TranscriptionProvider {
    let apiKey: String
    let settings: GeminiProviderSettings
    let session: URLSession

    var providerID: String { "google-gemini" }
    var displayName: String { "Google Gemini Transcribe" }
    var requiresNetwork: Bool { true }
    var requiresAPIKey: Bool { true }
    var supportedLanguages: [String] { GeminiLocaleCatalog.selectableLocales }
    var availableModels: [String] { [GeminiMicrophoneModel.recordedModelID] }

    private static let logger = Logger(subsystem: "com.webdivs.TonoTap", category: "GeminiTranscriber")
    private static let uploadStartURL = URL(string: "https://generativelanguage.googleapis.com/upload/v1beta/files")!
    private static let interactionsURL = URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!

    init(apiKey: String, settings: GeminiProviderSettings, session: URLSession = .shared) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.settings = settings
        self.session = session
    }

    init(apiKey: String, settings: GeminiProviderSettings) {
        self.init(apiKey: apiKey, settings: settings, session: .shared)
    }

    /// Live is intentionally exposed outside the unary provider protocol: it
    /// consumes microphone PCM while recording, whereas `transcribe` operates
    /// on completed WAV data for files, History and A/B comparison.
    func makeLiveSession(
        language: String,
        onEvent: @escaping @Sendable (GeminiLiveSession.Event) -> Void
    ) -> GeminiLiveSession {
        GeminiLiveSession(apiKey: apiKey, settings: settings, language: language, session: session, onEvent: onEvent)
    }

    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw TranscriptionError.missingAPIKey }
        let effectiveModel = model.isEmpty ? GeminiMicrophoneModel.recordedModelID : model
        guard GeminiMicrophoneModel.supportedRecordedModels.contains(effectiveModel) else {
            throw TranscriptionError.invalidResponse(
                "Unsupported Gemini model '\(effectiveModel)'. Use \(GeminiMicrophoneModel.recordedModelID).")
        }
        let validation = settings.validate()
        if case .incompatible(let reason) = validation {
            throw TranscriptionError.invalidResponse(reason)
        }
        if case .incompatible(let reason) = languageValidation(languageOverride: language) {
            throw TranscriptionError.invalidResponse(reason)
        }

        let effectiveLanguage: String = {
            let op = language.trimmingCharacters(in: .whitespacesAndNewlines)
            if !op.isEmpty && op != "auto" { return op }
            let s = settings.language.trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { return s }
            return "auto"
        }()

        var remoteFileName: String?

        do {
            let fileInfo = try await uploadAudioResumable(audioData: audioData, apiKey: trimmedKey)
            remoteFileName = fileInfo.name
            let transcript: String
            let wordTimestamps: [WordTimestamp]?
            let speakerTurns: [SpeakerTurn]?
            do {
                let interactionsData = try await callInteractionsRaw(fileInfo: fileInfo, apiKey: trimmedKey, model: effectiveModel, effectiveLanguage: effectiveLanguage)
                transcript = try extractTranscript(from: interactionsData)
                wordTimestamps = Self.parseWordTimestamps(from: interactionsData)
                speakerTurns = settings.enableDiarization ? Self.parseSpeakerTurns(from: interactionsData) : nil
            } catch {
                await cleanup(fileName: remoteFileName, apiKey: trimmedKey)
                throw error
            }
            await cleanup(fileName: remoteFileName, apiKey: trimmedKey)
            let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw TranscriptionError.invalidResponse("Empty transcript from Gemini") }
            return TranscriptionResult(
                text: trimmed, language: language, duration: nil, provider: displayName, wordTimestamps: wordTimestamps,
                speakerTurns: speakerTurns)
        } catch {
            if let name = remoteFileName, !name.isEmpty {
                // cleanup already attempted for Interactions failure; if upload failed before name, nothing to delete
            }
            if let tError = error as? TranscriptionError { throw tError }
            if let urlError = error as? URLError { throw TranscriptionError.networkError(urlError.localizedDescription) }
            throw error
        }
    }

    private func languageValidation(languageOverride: String) -> ValidationResult {
        let op = languageOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective: String
        if !op.isEmpty && op != "auto" {
            effective = op
        } else {
            effective = settings.language.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let code = effective.isEmpty ? "auto" : effective
        if !GeminiLocaleCatalog.isSupported(code) {
            return .incompatible(reason: "Unsupported language '\(code)'. Choose Auto or a documented locale.")
        }
        return .ok
    }

    private struct FileInfo {
        let name: String
        let uri: String
        let mimeType: String
    }

    private func uploadAudioResumable(audioData: Data, apiKey: String) async throws -> FileInfo {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var startRequest = URLRequest(url: Self.uploadStartURL)
        startRequest.httpMethod = "POST"
        startRequest.timeoutInterval = 30
        startRequest.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")
        startRequest.setValue("resumable", forHTTPHeaderField: "X-Goog-Upload-Protocol")
        startRequest.setValue("start", forHTTPHeaderField: "X-Goog-Upload-Command")
        startRequest.setValue("audio/wav", forHTTPHeaderField: "X-Goog-Upload-Header-Content-Type")
        startRequest.setValue("\(audioData.count)", forHTTPHeaderField: "X-Goog-Upload-Header-Content-Length")
        startRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let metadata: [String: Any] = ["file": ["display_name": "audio.wav"]]
        startRequest.httpBody = try JSONSerialization.data(withJSONObject: metadata)

        let (startData, startResponse): (Data, URLResponse)
        do {
            (startData, startResponse) = try await session.data(for: startRequest)
        } catch {
            throw TranscriptionError.networkError(error.localizedDescription)
        }
        guard let httpStart = startResponse as? HTTPURLResponse else {
            throw TranscriptionError.invalidResponse("Not an HTTP response from Files start")
        }
        guard (200..<300).contains(httpStart.statusCode) else {
            let body = String(data: startData, encoding: .utf8) ?? "Unknown error"
            throw TranscriptionError.serverError(statusCode: httpStart.statusCode, message: body)
        }
        guard let uploadURLString = httpStart.value(forHTTPHeaderField: "X-Goog-Upload-URL") ?? httpStart.value(forHTTPHeaderField: "x-goog-upload-url"),
            let uploadURL = URL(string: uploadURLString), !uploadURLString.isEmpty
        else {
            throw TranscriptionError.invalidResponse("Missing X-Goog-Upload-URL in Files start response")
        }

        var uploadRequest = URLRequest(url: uploadURL)
        uploadRequest.httpMethod = "POST"
        uploadRequest.timeoutInterval = 60
        uploadRequest.setValue("0", forHTTPHeaderField: "X-Goog-Upload-Offset")
        uploadRequest.setValue("upload, finalize", forHTTPHeaderField: "X-Goog-Upload-Command")
        uploadRequest.setValue("audio/wav", forHTTPHeaderField: "Content-Type")
        uploadRequest.setValue("\(audioData.count)", forHTTPHeaderField: "Content-Length")
        uploadRequest.httpBody = audioData

        let (uploadData, uploadResponse): (Data, URLResponse)
        do {
            (uploadData, uploadResponse) = try await session.data(for: uploadRequest)
        } catch {
            throw TranscriptionError.networkError(error.localizedDescription)
        }
        guard let httpUpload = uploadResponse as? HTTPURLResponse else {
            throw TranscriptionError.invalidResponse("Not an HTTP response from Files upload")
        }
        guard (200..<300).contains(httpUpload.statusCode) else {
            let body = String(data: uploadData, encoding: .utf8) ?? "Unknown error"
            throw TranscriptionError.serverError(statusCode: httpUpload.statusCode, message: body)
        }
        return try parseFileInfo(from: uploadData)
    }

    private func parseFileInfo(from data: Data) throws -> FileInfo {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TranscriptionError.invalidResponse("Malformed file response: not JSON")
        }
        let fileDict: [String: Any]
        if let file = json["file"] as? [String: Any] { fileDict = file } else { fileDict = json }

        guard let name = fileDict["name"] as? String, !name.isEmpty else {
            throw TranscriptionError.invalidResponse("Malformed file response: missing name")
        }
        let uri = (fileDict["uri"] as? String) ?? (fileDict["fileUri"] as? String) ?? (fileDict["file_uri"] as? String) ?? ""
        guard !uri.isEmpty else {
            throw TranscriptionError.invalidResponse("Malformed file response: missing uri")
        }
        let mime = (fileDict["mimeType"] as? String) ?? (fileDict["mime_type"] as? String) ?? "audio/wav"
        return FileInfo(name: name, uri: uri, mimeType: mime)
    }

    private func callInteractionsRaw(fileInfo: FileInfo, apiKey: String, model: String, effectiveLanguage: String) async throws -> Data {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var request = URLRequest(url: Self.interactionsURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")

        var transcriptionConfig: [String: Any] = [:]
        let languageCodes = GeminiLocaleCatalog.languageCodes(for: effectiveLanguage)
        if !languageCodes.isEmpty {
            transcriptionConfig["language_codes"] = languageCodes
        }
        if !settings.customVocabulary.isEmpty {
            transcriptionConfig["custom_vocabulary"] = settings.customVocabulary
        }
        var modeDict: [String: Any] = ["type": settings.mode == .smart ? "smart" : "verbatim"]
        if settings.enableDiarization {
            modeDict["diarization_mode"] = "speaker"
        }
        if settings.enableTimestamps {
            modeDict["timestamp_granularities"] = ["word"]
        }
        transcriptionConfig["mode"] = modeDict

        // `store` defaults to true: Google would then keep the request (the
        // transcript included) for up to 55 days. Nothing here needs that.
        let body: [String: Any] = [
            "model": model,
            "store": false,
            "input": [
                ["type": "audio", "uri": fileInfo.uri, "mime_type": fileInfo.mimeType]
            ],
            "generation_config": [
                "transcription_config": transcriptionConfig
            ],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw TranscriptionError.networkError(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw TranscriptionError.invalidResponse("Not an HTTP response from Interactions")
        }
        guard (200..<300).contains(http.statusCode) else {
            let bodyStr = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw TranscriptionError.serverError(statusCode: http.statusCode, message: bodyStr)
        }
        return data
    }

    static func parseWordTimestamps(from data: Data) -> [WordTimestamp]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return parseWordTimestamps(from: json)
    }

    static func parseWordTimestamps(from json: [String: Any]) -> [WordTimestamp]? {
        guard let steps = json["steps"] as? [[String: Any]] else { return nil }
        var result: [WordTimestamp] = []
        var foundWordInfo = false
        for step in steps {
            guard let type = step["type"] as? String, type == "model_output" else { continue }
            var contents: [[String: Any]] = []
            if let arr = step["content"] as? [[String: Any]] { contents = arr } else if let dict = step["content"] as? [String: Any] { contents = [dict] } else { continue }
            for content in contents {
                guard let annotations = content["annotations"] as? [[String: Any]] else { continue }
                for ann in annotations {
                    guard let annType = ann["type"] as? String, annType == "word_info" else { continue }
                    foundWordInfo = true
                    guard let wordRaw = ann["text"] as? String else { return nil }
                    let word = wordRaw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if word.isEmpty { return nil }
                    guard let startRaw = ann["start_offset"], let endRaw = ann["end_offset"] else { return nil }
                    guard let s = parseOffset(startRaw), let e = parseOffset(endRaw) else { return nil }
                    guard s.isFinite, e.isFinite, s >= 0, e >= 0, e >= s else { return nil }
                    result.append(WordTimestamp(word: word, startSeconds: s, endSeconds: e))
                }
            }
        }
        if !foundWordInfo { return nil }
        return result.isEmpty ? nil : result
    }

    /// Speaker turns from diarized output: each `word_info` annotation carries a
    /// `speaker` label (a word with timestamps, a whole segment without).
    /// Returns nil when no annotation names a speaker.
    static func parseSpeakerTurns(from data: Data) -> [SpeakerTurn]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return parseSpeakerTurns(from: json)
    }

    static func parseSpeakerTurns(from json: [String: Any]) -> [SpeakerTurn]? {
        guard let steps = json["steps"] as? [[String: Any]] else { return nil }
        var pieces: [(speaker: String, text: String)] = []
        for step in steps where (step["type"] as? String) == "model_output" {
            var contents: [[String: Any]] = []
            if let arr = step["content"] as? [[String: Any]] { contents = arr } else if let dict = step["content"] as? [String: Any] { contents = [dict] }
            for content in contents {
                for ann in content["annotations"] as? [[String: Any]] ?? [] {
                    guard (ann["type"] as? String) == "word_info",
                        let speaker = ann["speaker"] as? String, !speaker.isEmpty,
                        let text = ann["text"] as? String
                    else { continue }
                    pieces.append((speaker, text))
                }
            }
        }
        let turns = SpeakerTurns.merge(pieces)
        return turns.isEmpty ? nil : turns
    }

    private static func parseOffset(_ value: Any) -> Double? {
        if let s = value as? String {
            var trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasSuffix("s") { trimmed = String(trimmed.dropLast()) }
            trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return nil }
            return Double(trimmed)
        }
        if let d = value as? Double { return d }
        if let f = value as? Float { return Double(f) }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue }
        return nil
    }

    func extractTranscript(from data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TranscriptionError.invalidResponse("Malformed Interactions response: not JSON")
        }
        if let status = json["status"] as? String, ["failed", "cancelled", "incomplete", "requires_action"].contains(status.lowercased()) {
            let msg = (json["errors"] as? [[String: Any]])?.compactMap { $0["message"] as? String }.joined(separator: "; ")
            throw TranscriptionError.invalidResponse(msg?.isEmpty == false ? msg! : "Interactions failed: \(status)")
        }
        if let errors = json["errors"] as? [[String: Any]], !errors.isEmpty {
            let msg = errors.compactMap { $0["message"] as? String }.joined(separator: "; ")
            if !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw TranscriptionError.invalidResponse(msg)
            }
        }
        if let text = json["output_text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        if let steps = json["steps"] as? [[String: Any]] {
            for step in steps {
                guard let type = step["type"] as? String, type == "model_output" else { continue }
                if let content = step["content"] as? [[String: Any]] {
                    let texts = content.compactMap { $0["text"] as? String }.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !texts.isEmpty { return texts }
                }
                if let content = step["content"] as? [String: Any], let t = content["text"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return t
                }
            }
        }
        throw TranscriptionError.invalidResponse("No transcript found in Interactions response")
    }

    private func cleanup(fileName: String?, apiKey: String) async {
        guard let name = fileName, !name.isEmpty else { return }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlString = "https://generativelanguage.googleapis.com/v1beta/\(name)"
        guard let url = URL(string: urlString) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.timeoutInterval = 15
        request.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")
        do {
            let (_, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                Self.logger.info("Gemini file cleanup non-blocking failure: \(http.statusCode)")
            }
        } catch {
            Self.logger.info("Gemini file cleanup non-blocking error")
        }
    }
}
