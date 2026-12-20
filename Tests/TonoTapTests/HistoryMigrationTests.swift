import XCTest

@testable import TonoTap

final class HistoryMigrationTests: XCTestCase {

    func test_legacyEntryDecodesIntoGroupedItem() throws {
        let id = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        let json = """
            [{
                "id": "\(id.uuidString)",
                "text": "مرحبا بالعالم",
                "rawText": null,
                "timestamp": \(timestamp.timeIntervalSinceReferenceDate),
                "providerID": "groq",
                "modelName": "whisper-large-v3",
                "duration": 2.5,
                "audioFileName": "rec_1700000000_ABCDEF.wav",
                "status": "success"
            }]
            """.data(using: .utf8)!

        let items = try HistoryStore.decodeHistory(data: json)

        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.id, id)
        XCTAssertEqual(item.createdAt.timeIntervalSince1970, timestamp.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(item.attempts.count, 1)
        let attempt = try XCTUnwrap(item.attempts.first)
        XCTAssertEqual(attempt.providerID, "groq")
        XCTAssertEqual(attempt.modelName, "whisper-large-v3")
        XCTAssertEqual(attempt.authoritativeText, "مرحبا بالعالم")
        XCTAssertEqual(attempt.status, .success)
        XCTAssertEqual(item.authoritativeAttemptID, attempt.id)
        XCTAssertNotNil(item.audioAsset)
        XCTAssertEqual(item.audioAsset?.internalFileName, "rec_1700000000_ABCDEF.wav")
        XCTAssertEqual(item.audioAsset?.source, .microphone)
    }

    @MainActor
    func test_legacyWithMissingAudioFilePreservesTextAndDefersExistenceCheck() throws {
        let json = """
            [{
                "id": "\(UUID().uuidString)",
                "text": "hello world",
                "timestamp": 1700000000,
                "providerID": "groq",
                "modelName": "whisper-large-v3",
                "duration": 1.0,
                "audioFileName": "missing_file_123.wav",
                "status": "success"
            }]
            """.data(using: .utf8)!

        let items = try HistoryStore.decodeHistory(data: json)
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        let attempt = try XCTUnwrap(item.attempts.first)
        XCTAssertEqual(attempt.authoritativeText, "hello world")
        XCTAssertEqual(attempt.status, .success)

        let asset = try XCTUnwrap(item.audioAsset)
        XCTAssertEqual(asset.internalFileName, "missing_file_123.wav")
        XCTAssertFalse(AudioAssetStore.shared.exists(asset), "Missing file should report exists == false, but text must remain intact")
    }

    func test_legacyWithMissingAudioFilePreservesTextAndNilAsset() throws {
        let jsonWithEmpty = """
            [{
                "id": "\(UUID().uuidString)",
                "text": "no audio",
                "timestamp": 1700000000,
                "providerID": "groq",
                "modelName": "whisper-large-v3",
                "status": "success"
            }]
            """.data(using: .utf8)!

        let itemsEmpty = try HistoryStore.decodeHistory(data: jsonWithEmpty)
        XCTAssertEqual(itemsEmpty.count, 1)
        XCTAssertNil(itemsEmpty[0].audioAsset)
        XCTAssertEqual(itemsEmpty[0].attempts.first?.authoritativeText, "no audio")

        let jsonExplicitEmpty = """
            [{
                "id": "\(UUID().uuidString)",
                "text": "empty name",
                "timestamp": 1700000000,
                "providerID": "groq",
                "modelName": "whisper-large-v3",
                "audioFileName": "",
                "status": "success"
            }]
            """.data(using: .utf8)!

        let itemsExplicit = try HistoryStore.decodeHistory(data: jsonExplicitEmpty)
        XCTAssertEqual(itemsExplicit.count, 1)
        XCTAssertNil(itemsExplicit[0].audioAsset, "Empty audioFileName must map to nil, never internalFileName \"\"")
    }

    func test_roundTripPreservesAttemptOrdering() throws {
        let asset = AudioAsset(id: UUID(), source: .microphone, internalFileName: "rec.wav", originalFileName: nil, durationSeconds: 3, byteSize: 1234, createdAt: Date(timeIntervalSince1970: 1000), expiresAt: nil, isPendingProtected: false)
        let a1 = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: "first", status: .failed, failureReason: "timeout", createdAt: Date(timeIntervalSince1970: 1001), durationMs: 1000)
        let a2 = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .pending, failureReason: nil, createdAt: Date(timeIntervalSince1970: 1002), durationMs: nil)
        let a3 = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: true, rawText: "raw", processedText: "third", authoritativeText: "third", status: .success, failureReason: nil, createdAt: Date(timeIntervalSince1970: 1003), durationMs: 1200)
        var item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [a1, a2, a3], authoritativeAttemptID: a3.id, createdAt: Date(timeIntervalSince1970: 1000))

        let data = try JSONEncoder().encode([item])
        let decoded = try HistoryStore.decodeHistory(data: data)

        XCTAssertEqual(decoded.count, 1)
        let roundTripped = decoded[0]
        XCTAssertEqual(roundTripped.attempts.count, 3)
        XCTAssertEqual(roundTripped.attempts[0].id, a1.id)
        XCTAssertEqual(roundTripped.attempts[1].id, a2.id)
        XCTAssertEqual(roundTripped.attempts[2].id, a3.id)
        XCTAssertEqual(roundTripped.authoritativeAttemptID, a3.id)
        XCTAssertEqual(roundTripped.audioAsset, asset)
        XCTAssertEqual(roundTripped.createdAt.timeIntervalSince1970, 1000, accuracy: 0.001)
    }

    func test_authoritativeSelectionOnlyChangesPointer() {
        let a1 = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "m1", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: "one", status: .success, failureReason: nil, createdAt: Date(), durationMs: nil)
        let a2 = TranscriptionAttempt(id: UUID(), providerID: "openai", modelName: "m2", languageCode: "en", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: "two", status: .success, failureReason: nil, createdAt: Date(), durationMs: nil)
        var item = HistoryItem(id: UUID(), audioAsset: nil, attempts: [a1, a2], authoritativeAttemptID: a1.id, createdAt: Date())
        let originalAttempts = item.attempts

        item.setAuthoritativeAttempt(id: a2.id)

        XCTAssertEqual(item.authoritativeAttemptID, a2.id)
        XCTAssertEqual(item.attempts, originalAttempts, "setAuthoritativeAttempt must not mutate attempts order or count")
        XCTAssertEqual(item.attempts.count, 2)
        XCTAssertEqual(item.authoritativeAttempt()?.id, a2.id)
    }

    func test_currentFormatRoundTripsWithoutLegacyFallback() throws {
        let asset = AudioAsset(id: UUID(), source: .importedFile, internalFileName: "imported.wav", originalFileName: "original.mp3", durationSeconds: 5.5, byteSize: 88000, createdAt: Date(timeIntervalSince1970: 2000), expiresAt: nil, isPendingProtected: true)
        let attempt = TranscriptionAttempt(id: UUID(), providerID: "elevenlabs", modelName: "scribe_v2", languageCode: "ar", providerOptions: ["opt": "val"], applyTextProcessing: false, rawText: "raw", processedText: nil, authoritativeText: "hello", status: .success, failureReason: nil, createdAt: Date(timeIntervalSince1970: 2001), durationMs: 5500)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [attempt], authoritativeAttemptID: attempt.id, createdAt: Date(timeIntervalSince1970: 2000))

        let data = try JSONEncoder().encode([item])
        let decoded = try HistoryStore.decodeHistory(data: data)
        XCTAssertEqual(decoded, [item])
    }
}
