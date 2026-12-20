import Foundation

/// Pure completion gate for a manually-ended Live turn. Keeping it separate
/// makes the critical ordering rule deterministic to test without a socket.
struct GeminiLiveCompletionState: Sendable {
    private(set) var finalSegments: [String] = []
    private(set) var didSendActivityEnd = false
    private(set) var activityEndSentAt: Date?
    private(set) var turnComplete = false
    private(set) var lastFinalAt: Date?

    mutating func appendFinal(_ text: String, at date: Date = Date()) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        finalSegments.append(trimmed)
        lastFinalAt = date
    }

    mutating func markActivityEndSent(at date: Date = Date()) {
        didSendActivityEnd = true
        activityEndSentAt = date
    }
    mutating func markTurnComplete() { turnComplete = true }

    func completedText(now: Date, settleAfter: TimeInterval) -> String? {
        guard didSendActivityEnd, !finalSegments.isEmpty else { return nil }
        if turnComplete { return joinedFinalText }
        guard let lastFinalAt, let activityEndSentAt else { return nil }
        // A final can arrive while the user is still speaking. The fallback
        // settling window must therefore start no earlier than activityEnd,
        // otherwise an older segment could make us close before the tail final.
        let settleStart = max(lastFinalAt, activityEndSentAt)
        guard now.timeIntervalSince(settleStart) >= settleAfter else { return nil }
        return joinedFinalText
    }

    var joinedFinalText: String {
        finalSegments.reduce(into: "") { result, segment in
            guard !result.isEmpty else {
                result = segment
                return
            }
            let beginsWithPunctuation =
                segment.unicodeScalars.first.map {
                    CharacterSet.punctuationCharacters.contains($0) || CharacterSet.symbols.contains($0)
                } ?? false
            result += beginsWithPunctuation ? segment : " \(segment)"
        }
    }
}

/// A small, native transport for Gemini's bidirectional Live Transcribe API.
/// The microphone thread only calls `enqueuePCM`; JSON/base64/WebSocket I/O all
/// happen in detached tasks. It intentionally never logs the key-bearing URL.
final class GeminiLiveSession: @unchecked Sendable {
    static let modelID = GeminiMicrophoneModel.live.rawValue
    static let maximumSessionSeconds: TimeInterval = 9 * 60 + 50
    /// The former 350 ms fallback could commit an interim-like segment before
    /// Google delivered its corrected code-switched final.
    static let completionSettleSeconds: TimeInterval = 1.2

    enum Event: Sendable, Equatable {
        case ready
        case interim(String)
        case final(String)
        case failed(String)
    }

    private let apiKey: String
    private let settings: GeminiProviderSettings
    private let language: String
    private let session: URLSession
    private let onEvent: @Sendable (Event) -> Void
    private let lock = NSLock()
    private var queuedPCM: [Data] = []
    private var shouldEnd = false
    private var completion = GeminiLiveCompletionState()
    private var failure: Error?
    private var cancelled = false
    private var socket: URLSessionWebSocketTask?
    private var transportTask: Task<Void, Never>?
    private var startedAt: Date?

    var isCancelledForTesting: Bool { lock.withLock { cancelled } }

    init(
        apiKey: String,
        settings: GeminiProviderSettings,
        language: String,
        session: URLSession = .shared,
        onEvent: @escaping @Sendable (Event) -> Void
    ) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.settings = settings
        self.language = language.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
        self.onEvent = onEvent
    }

    func start() {
        transportTask?.cancel()
        transportTask = Task { [weak self] in
            await self?.runTransport()
        }
    }

    /// Safe to call from the realtime audio tap. It only acquires a lock and
    /// appends already-framed PCM, preserving source order while setup completes.
    func enqueuePCM(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.withLock {
            guard !cancelled, !shouldEnd else { return }
            queuedPCM.append(chunk)
        }
    }

    func cancel() {
        let socket = lock.withLock { () -> URLSessionWebSocketTask? in
            cancelled = true
            queuedPCM.removeAll(keepingCapacity: false)
            return self.socket
        }
        transportTask?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
    }

    /// Signals the single manual-VAD end after all queued audio. The method
    /// waits only for the model's committed input transcription, never treats an
    /// interim as authoritative and never sends audioStreamEnd.
    func finishAndWait(timeout: TimeInterval = 8) async throws -> String {
        lock.withLock { shouldEnd = true }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let failure = lock.withLock({ self.failure }) {
                cancel()
                throw sanitized(failure)
            }
            if let result = lock.withLock({ completion.completedText(now: Date(), settleAfter: Self.completionSettleSeconds) }) {
                cancel()
                return result
            }
            if lock.withLock({ cancelled }) { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(30))
        }
        cancel()
        throw TranscriptionError.networkError("Gemini Live did not return a final transcript in time.")
    }

    private func runTransport() async {
        do {
            guard !apiKey.isEmpty else { throw TranscriptionError.missingAPIKey }
            var components = URLComponents(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")!
            components.queryItems = [URLQueryItem(name: "key", value: apiKey)]
            guard let url = components.url else { throw TranscriptionError.invalidResponse("Could not start Gemini Live connection.") }
            let socket = session.webSocketTask(with: url)
            lock.withLock {
                self.socket = socket
                self.startedAt = Date()
            }
            socket.resume()

            try await sendJSON(setupMessage(), socket: socket)
            try await waitForSetup(socket: socket)
            onEvent(.ready)
            try await sendJSON(["realtimeInput": ["activityStart": [:]]], socket: socket)

            async let sendLoop: Void = sendAudioLoop(socket: socket)
            async let receiveLoop: Void = receiveLoop(socket: socket)
            _ = try await (sendLoop, receiveLoop)
        } catch is CancellationError {
            // Intentional cancellation is silent.
        } catch {
            let shouldReport = lock.withLock { () -> Bool in
                if self.failure == nil { self.failure = error }
                return !self.cancelled
            }
            if shouldReport { onEvent(.failed(sanitizedMessage(error))) }
        }
    }

    private func setupMessage() -> [String: Any] {
        var transcription: [String: Any] = [
            "languageCodes": GeminiLocaleCatalog.languageCodes(for: language),
            "mode": settings.mode == .smart ? "SMART" : "VERBATIM",
        ]
        if !settings.customVocabulary.isEmpty {
            transcription["customVocabulary"] = settings.customVocabulary
        }
        return [
            "setup": [
                "model": "models/\(Self.modelID)",
                "generationConfig": ["responseModalities": ["TEXT"]],
                "realtimeInputConfig": ["automaticActivityDetection": ["disabled": true]],
                "inputAudioTranscription": transcription,
            ]
        ]
    }

    private func waitForSetup(socket: URLSessionWebSocketTask) async throws {
        while true {
            let data = try await receiveData(socket: socket)
            let parsed = try parseMessage(data)
            if parsed.setupComplete { return }
            try consume(parsed)
        }
    }

    private func sendAudioLoop(socket: URLSessionWebSocketTask) async throws {
        while !Task.isCancelled {
            if let limit = lock.withLock({ startedAt?.addingTimeInterval(Self.maximumSessionSeconds) }), Date() >= limit {
                throw TranscriptionError.invalidResponse("Gemini Live sessions are limited to 10 minutes. Stop and retry to continue.")
            }
            let next = lock.withLock { () -> Data? in
                guard !queuedPCM.isEmpty else { return nil }
                return queuedPCM.removeFirst()
            }
            if let next {
                try await sendJSON(
                    [
                        "realtimeInput": [
                            "audio": [
                                "data": next.base64EncodedString(),
                                "mimeType": "audio/pcm;rate=16000",
                            ]
                        ]
                    ], socket: socket)
                continue
            }
            let shouldEndNow = lock.withLock { shouldEnd && !completion.didSendActivityEnd }
            if shouldEndNow {
                try await sendJSON(["realtimeInput": ["activityEnd": [:]]], socket: socket)
                lock.withLock { completion.markActivityEndSent() }
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw CancellationError()
    }

    private func receiveLoop(socket: URLSessionWebSocketTask) async throws {
        while !Task.isCancelled {
            let data = try await receiveData(socket: socket)
            try consume(try parseMessage(data))
        }
        throw CancellationError()
    }

    private func consume(_ parsed: ParsedMessage) throws {
        if let interim = parsed.interim, !interim.isEmpty { onEvent(.interim(interim)) }
        if let final = parsed.final, !final.isEmpty {
            lock.withLock { completion.appendFinal(final) }
            onEvent(.final(final))
        }
        if parsed.turnComplete { lock.withLock { completion.markTurnComplete() } }
        if let error = parsed.error { throw TranscriptionError.invalidResponse(error) }
        if parsed.goAway { throw TranscriptionError.networkError("Gemini Live session is ending. Please retry the recording.") }
    }

    private struct ParsedMessage {
        var setupComplete = false
        var interim: String?
        var final: String?
        var error: String?
        var goAway = false
        var turnComplete = false
    }

    static func parseServerMessage(_ data: Data) throws -> (setupComplete: Bool, interim: String?, final: String?, error: String?, goAway: Bool, turnComplete: Bool) {
        let parsed = try parseServerMessageInternal(data)
        return (parsed.setupComplete, parsed.interim, parsed.final, parsed.error, parsed.goAway, parsed.turnComplete)
    }

    private func parseMessage(_ data: Data) throws -> ParsedMessage {
        let p = try Self.parseServerMessageInternal(data)
        return ParsedMessage(setupComplete: p.setupComplete, interim: p.interim, final: p.final, error: p.error, goAway: p.goAway, turnComplete: p.turnComplete)
    }

    private static func parseServerMessageInternal(_ data: Data) throws -> ParsedMessage {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TranscriptionError.invalidResponse("Malformed Gemini Live response.")
        }
        let server = json["serverContent"] as? [String: Any]
        let interim = ((server?["interimInputTranscription"] as? [String: Any])?["text"] as? String)
        let final = ((server?["inputTranscription"] as? [String: Any])?["text"] as? String)
        let error: String? = {
            guard let raw = json["error"] else { return nil }
            if let string = raw as? String { return string }
            if let dict = raw as? [String: Any] { return dict["message"] as? String ?? "Gemini Live rejected the request." }
            return "Gemini Live rejected the request."
        }()
        return ParsedMessage(
            setupComplete: json["setupComplete"] != nil,
            interim: interim,
            final: final,
            error: error,
            goAway: json["goAway"] != nil,
            turnComplete: (server?["turnComplete"] as? Bool) == true
        )
    }

    private func sendJSON(_ object: [String: Any], socket: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: object)
        try await socket.send(.data(data))
    }

    private func receiveData(socket: URLSessionWebSocketTask) async throws -> Data {
        switch try await socket.receive() {
        case .data(let data): return data
        case .string(let string): return Data(string.utf8)
        @unknown default: throw TranscriptionError.invalidResponse("Unsupported Gemini Live message.")
        }
    }

    private func sanitized(_ error: Error) -> Error {
        if let t = error as? TranscriptionError { return t }
        return TranscriptionError.networkError(sanitizedMessage(error))
    }

    private func sanitizedMessage(_ error: Error) -> String {
        Self.sanitizedMessage(error)
    }

    private static func sanitizedMessage(_ error: Error) -> String {
        let raw = error.localizedDescription
        // URLSession may include the query string in an error; never let a key
        // escape into activity logs, history or a user-facing alert.
        return raw.replacingOccurrences(of: "key=[^&\\s]+", with: "key=REDACTED", options: .regularExpression)
    }
}
