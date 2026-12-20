import UserNotifications
import XCTest

@testable import TonoTap

@MainActor
final class DelayedResultNotifierTests: XCTestCase {

    private final class MockScheduler: NotificationScheduling, @unchecked Sendable {
        var lastRequest: UNNotificationRequest?
        var shouldThrowAuth = false
        var shouldReturnFalseAuth = false
        var shouldThrowAdd = false
        var authError = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "auth denied"])
        var addError = NSError(domain: "test", code: 2, userInfo: [NSLocalizedDescriptionKey: "add failed"])

        func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
            if shouldThrowAuth { throw authError }
            if shouldReturnFalseAuth { return false }
            return true
        }

        func add(_ request: UNNotificationRequest) async throws {
            if shouldThrowAdd { throw addError }
            lastRequest = request
        }
    }

    override func tearDown() async throws {
        DelayedResultNotifier.scheduler = SystemNotificationScheduler()
        try await super.tearDown()
    }

    func test_delayedNotificationIsGenericWithoutTranscript() async {
        let mock = MockScheduler()
        DelayedResultNotifier.scheduler = mock
        var logs: [(String, LogEntry.Level)] = []
        await DelayedResultNotifier.notifyDelayedSuccess(onLog: { msg, level in logs.append((msg, level)) })
        XCTAssertNotNil(mock.lastRequest, "Should have scheduled a notification")
        let body = mock.lastRequest?.content.body ?? ""
        let title = mock.lastRequest?.content.title ?? ""
        XCTAssertFalse(body.contains("transcript-secret"), "Body must not embed transcript content")
        XCTAssertFalse(title.contains("transcript-secret"), "Title must not embed transcript content")
        let transcript = "transcript-secret-xyz"
        XCTAssertFalse(body.contains(transcript))
        XCTAssertEqual(body, L10n.t("Transcription ready and copied to clipboard", "النسخ جاهز وتم نسخه إلى الحافظة"))
        XCTAssertEqual(title, L10n.t("Transcription ready", "النسخ جاهز"))
        XCTAssertTrue(logs.contains(where: { $0.0 == "Transcription ready and copied to clipboard" && $0.1 == .ok }), "Success log must be generic without transcript")
        XCTAssertFalse(logs.contains(where: { $0.0.contains(transcript) }), "Log must not contain transcript")
    }

    func test_notificationAuthorizationFailureSurfacesAsWarning() async {
        let mock = MockScheduler()
        mock.shouldThrowAuth = true
        DelayedResultNotifier.scheduler = mock
        var logs: [(String, LogEntry.Level)] = []
        await DelayedResultNotifier.notifyDelayedSuccess(onLog: { msg, level in logs.append((msg, level)) })
        XCTAssertNil(mock.lastRequest, "No request should be added when auth throws")
        XCTAssertTrue(logs.contains(where: { $0.1 == .warn && $0.0.contains("Notification authorization failed") }), "Thrown auth failure must be surfaced as warn")
        XCTAssertFalse(logs.contains(where: { $0.1 == .error }), "Must not be error level")
    }

    func test_notificationDenialFalseSurfacesAsWarningWithoutAdd() async {
        let mock = MockScheduler()
        mock.shouldReturnFalseAuth = true
        DelayedResultNotifier.scheduler = mock
        var logs: [(String, LogEntry.Level)] = []
        await DelayedResultNotifier.notifyDelayedSuccess(onLog: { msg, level in logs.append((msg, level)) })
        XCTAssertNil(mock.lastRequest, "No request should be added when authorization returns false")
        XCTAssertTrue(logs.contains(where: { $0.1 == .warn && $0.0.contains("not authorized") }), "False authorization must emit generic not-authorized warn")
        XCTAssertFalse(logs.contains(where: { $0.0.contains("Notification authorization failed") }), "False case must be distinct from thrown error")
    }

    func test_notificationAddFailureSurfacesAsWarningWithoutThrowing() async {
        let mock = MockScheduler()
        mock.shouldThrowAdd = true
        DelayedResultNotifier.scheduler = mock
        var logs: [(String, LogEntry.Level)] = []
        await DelayedResultNotifier.notifyDelayedSuccess(onLog: { msg, level in logs.append((msg, level)) })
        XCTAssertNil(mock.lastRequest, "Request not stored when add throws (mock behavior)")
        XCTAssertTrue(logs.contains(where: { $0.1 == .warn }), "Add failure must surface as warn")
    }

    func test_engineNotifierSeamRemainsInjectable() async {
        var notified: String?
        let engine = TranscriptionJobEngine(
            transcriberFactory: { _, _ in MockTranscriberForNotifier(providerID: "groq", resultText: "secret transcript") },
            textProcessor: { _, _ in nil },
            onPersist: { _, _ in },
            clipboardWriter: { _ in },
            notifier: { text in notified = text },
            isDelayed: { true },
            durationEstimator: { _ in 1 },
            onLog: { _, _ in }
        )
        let job = TranscriptionJob(audioAssetID: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
        let wav = makeWAVDataForNotifier(durationSeconds: 1)
        _ = await engine.run(job: job, audioData: wav)
        XCTAssertEqual(notified, "secret transcript", "Notifier seam must still receive transcript for clipboard, but production implementation ignores it for notification content")
    }

    private func makeWAVDataForNotifier(durationSeconds: TimeInterval) -> Data {
        let sampleRate: UInt32 = 16000
        let channels: UInt16 = 1
        let bytesPerSecond = Int(sampleRate) * Int(channels) * 2
        let pcmBytes = Int(durationSeconds * Double(bytesPerSecond))
        return WAVBuilder.buildWAV(pcmData: Data(count: pcmBytes), sampleRate: sampleRate, channels: channels)
    }

    private struct MockTranscriberForNotifier: TranscriptionProvider {
        var providerID: String
        var displayName: String { providerID }
        var requiresNetwork: Bool { true }
        var requiresAPIKey: Bool { true }
        var supportedLanguages: [String] { ["ar"] }
        var availableModels: [String] { ["whisper-large-v3"] }
        var resultText: String
        func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
            TranscriptionResult(text: resultText, language: language, duration: nil, provider: providerID)
        }
    }
}
