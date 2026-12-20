import XCTest

@testable import TonoTap

@MainActor
final class AudioAssetStoreTests: XCTestCase {

    private var tempDir: URL!
    private var store: AudioAssetStore!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("AudioAssetStoreTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        Task { @MainActor in
            self.store = AudioAssetStore(recordingsDirectory: self.tempDir)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        if store == nil {
            store = AudioAssetStore(recordingsDirectory: tempDir)
        }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    func test_saveAndLoadRoundTrip() throws {
        let data = Data([0x52, 0x49, 0x46, 0x46, 0x00, 0x00, 0x00, 0x00])
        let asset = try store.saveWAVData(data, originalFileName: "original.mp3", source: .importedFile)
        XCTAssertTrue(store.exists(asset))
        let loaded = try store.loadWAVData(for: asset)
        XCTAssertEqual(loaded, data)
        XCTAssertEqual(asset.originalFileName, "original.mp3")
        XCTAssertEqual(asset.source, .importedFile)
        XCTAssertTrue(store.url(for: asset).path.hasPrefix(tempDir.path))
    }

    func test_sevenDayExpirationDeletesAudioButKeepsText() throws {
        let data = Data(repeating: 0x00, count: 1024)
        let saved = try store.saveWAVData(data, originalFileName: nil, source: .microphone)
        let eightDaysAgo = Date().addingTimeInterval(-8 * 86400)
        let asset = AudioAsset(id: saved.id, source: .microphone, internalFileName: saved.internalFileName, originalFileName: nil, durationSeconds: 2.0, byteSize: 1024, createdAt: eightDaysAgo, expiresAt: nil, isPendingProtected: false)
        let attempt = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: "keep this text", status: .success, failureReason: nil, createdAt: eightDaysAgo, durationMs: 2000)
        var items = [HistoryItem(id: UUID(), audioAsset: asset, attempts: [attempt], authoritativeAttemptID: attempt.id, createdAt: eightDaysAgo)]
        var settings = AppSettings()
        settings.audioRetention = .sevenDays
        settings.storageLimit = .unlimited
        XCTAssertTrue(store.exists(asset))
        RetentionService.cleanupExpiredAssets(items: &items, settings: settings, store: store)
        XCTAssertFalse(store.exists(asset), "Expired audio should be deleted")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].attempts.count, 1)
        XCTAssertEqual(items[0].attempts.first?.authoritativeText, "keep this text")
        XCTAssertEqual(items[0].attempts.first?.status, .success)
    }

    func test_storageLimitSkipsPendingAssets() throws {
        let data = Data(repeating: 0x01, count: 64)
        let a1 = try store.saveWAVData(data, originalFileName: nil, source: .microphone)
        let a2 = try store.saveWAVData(data, originalFileName: nil, source: .microphone)
        let a3 = try store.saveWAVData(data, originalFileName: nil, source: .microphone)

        let base = Date().addingTimeInterval(-1000)
        let asset1 = AudioAsset(id: a1.id, source: .microphone, internalFileName: a1.internalFileName, originalFileName: nil, durationSeconds: 1, byteSize: 800 * 1024 * 1024, createdAt: base, expiresAt: nil, isPendingProtected: false)
        let asset2 = AudioAsset(id: a2.id, source: .microphone, internalFileName: a2.internalFileName, originalFileName: nil, durationSeconds: 1, byteSize: 800 * 1024 * 1024, createdAt: base.addingTimeInterval(10), expiresAt: nil, isPendingProtected: false)
        let asset3 = AudioAsset(id: a3.id, source: .microphone, internalFileName: a3.internalFileName, originalFileName: nil, durationSeconds: 1, byteSize: 1500 * 1024 * 1024, createdAt: base.addingTimeInterval(20), expiresAt: nil, isPendingProtected: true)

        let att1 = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: "one", status: .success, failureReason: nil, createdAt: base, durationMs: 1000)
        let att2 = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: "two", status: .success, failureReason: nil, createdAt: base.addingTimeInterval(10), durationMs: 1000)
        let att3 = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: "pending", status: .pending, failureReason: nil, createdAt: base.addingTimeInterval(20), durationMs: 1000)

        var items = [
            HistoryItem(id: UUID(), audioAsset: asset1, attempts: [att1], authoritativeAttemptID: att1.id, createdAt: base),
            HistoryItem(id: UUID(), audioAsset: asset2, attempts: [att2], authoritativeAttemptID: att2.id, createdAt: base.addingTimeInterval(10)),
            HistoryItem(id: UUID(), audioAsset: asset3, attempts: [att3], authoritativeAttemptID: att3.id, createdAt: base.addingTimeInterval(20)),
        ]
        var settings = AppSettings()
        settings.audioRetention = .forever
        settings.storageLimit = .gb1

        let removed = RetentionService.enforceStorageLimit(items: &items, settings: settings, store: store)

        XCTAssertEqual(removed.count, 2, "Should delete two oldest successful, never pending")
        XCTAssertFalse(store.exists(asset1))
        XCTAssertFalse(store.exists(asset2))
        XCTAssertTrue(store.exists(asset3), "Pending protected asset must never be removed")
        XCTAssertEqual(items.count, 3, "Text/history items must never be deleted by storage cleanup")
        XCTAssertEqual(items[0].attempts.first?.authoritativeText, "one")
        XCTAssertEqual(items[2].attempts.first?.authoritativeText, "pending")
    }

    func test_totalBytesRespectsOnlyExistingFiles() throws {
        let data = Data(repeating: 0x02, count: 512)
        let saved = try store.saveWAVData(data, originalFileName: nil, source: .microphone)
        let existingAsset = AudioAsset(id: saved.id, source: .microphone, internalFileName: saved.internalFileName, originalFileName: nil, durationSeconds: 1, byteSize: 512, createdAt: Date(), expiresAt: nil, isPendingProtected: false)
        let missingAsset = AudioAsset(id: UUID(), source: .microphone, internalFileName: "nonexistent_\(UUID().uuidString).wav", originalFileName: nil, durationSeconds: 1, byteSize: 999999, createdAt: Date(), expiresAt: nil, isPendingProtected: false)
        let att = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: "a", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1000)
        var items = [
            HistoryItem(id: UUID(), audioAsset: existingAsset, attempts: [att], authoritativeAttemptID: att.id, createdAt: Date()),
            HistoryItem(id: UUID(), audioAsset: missingAsset, attempts: [att], authoritativeAttemptID: att.id, createdAt: Date()),
        ]
        var settings = AppSettings()
        settings.audioRetention = .forever
        settings.storageLimit = .mb500
        XCTAssertTrue(store.exists(existingAsset))
        XCTAssertFalse(store.exists(missingAsset))
        XCTAssertEqual(store.totalBytesUsed(), 512)
        let beforeCount = items.count
        RetentionService.cleanupExpiredAssets(items: &items, settings: settings, store: store)
        let removed = RetentionService.enforceStorageLimit(items: &items, settings: settings, store: store)
        XCTAssertEqual(items.count, beforeCount, "Missing file should be 0 bytes, not crash")
        XCTAssertEqual(removed.count, 0)
    }

    func test_internalFileNameTraversalIsConfined() throws {
        let outsideFile = FileManager.default.temporaryDirectory.appendingPathComponent("tonotap_outside_\(UUID().uuidString).wav")
        let secretData = Data("secret".utf8)
        try secretData.write(to: outsideFile)
        defer { try? FileManager.default.removeItem(at: outsideFile) }

        let traversalNames = [
            "../\(outsideFile.lastPathComponent)",
            "../../\(outsideFile.lastPathComponent)",
            "/tmp/\(outsideFile.lastPathComponent)",
            "/etc/passwd",
            "..",
            ".",
            "a/b/c.wav",
            "a\\b\\c.wav",
            "",
        ]
        for raw in traversalNames {
            let asset = AudioAsset(id: UUID(), source: .microphone, internalFileName: raw, originalFileName: nil, durationSeconds: 1, byteSize: 10, createdAt: Date(), expiresAt: nil, isPendingProtected: false)
            let url = store.url(for: asset)
            XCTAssertTrue(url.path.hasPrefix(tempDir.path), "url for '\(raw)' must stay inside recordings dir, got \(url.path)")
            XCTAssertFalse(url.path.contains("etc/passwd"))
            XCTAssertFalse(store.exists(asset), "Invalid name '\(raw)' must report exists == false")
            XCTAssertThrowsError(try store.loadWAVData(for: asset), "Traversal name '\(raw)' should not load outside file")
            XCTAssertThrowsError(try store.exportAsset(asset, to: tempDir.appendingPathComponent("export_\(raw.hashValue).wav")), "Export with invalid name '\(raw)' must throw")
            XCTAssertThrowsError(try store.deleteAsset(asset), "Delete with invalid name '\(raw)' must throw without touching files")
            XCTAssertTrue(FileManager.default.fileExists(atPath: outsideFile.path), "Outside file must not be deleted by traversal delete")
            if raw == "/etc/passwd" {
                XCTAssertNotEqual(url.path, "/etc/passwd")
            }
        }
        let data = Data(repeating: 0x03, count: 100)
        let saved = try store.saveWAVData(data, originalFileName: nil, source: .microphone)
        let traversalAsset = AudioAsset(id: UUID(), source: .microphone, internalFileName: "../\(saved.internalFileName)", originalFileName: nil, durationSeconds: 1, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: false)
        let traversalURL = store.url(for: traversalAsset)
        XCTAssertTrue(traversalURL.path.hasPrefix(tempDir.path))
        XCTAssertNotEqual(traversalURL.lastPathComponent, "../\(saved.internalFileName)")
        XCTAssertFalse(store.exists(traversalAsset), "../alias must not report exists")
        XCTAssertThrowsError(try store.loadWAVData(for: traversalAsset))
        XCTAssertThrowsError(try store.exportAsset(traversalAsset, to: tempDir.appendingPathComponent("export.wav")))
        XCTAssertThrowsError(try store.deleteAsset(traversalAsset))
        XCTAssertTrue(store.exists(saved), "Valid recording must remain after invalid alias operations")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: saved).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("export.wav").path))
    }

    func test_storageLimitPrioritizesSuccessfulOverOlderFailed() throws {
        let data = Data(repeating: 0x04, count: 100)
        let failedSaved = try store.saveWAVData(data, originalFileName: nil, source: .microphone)
        let successSaved = try store.saveWAVData(data, originalFileName: nil, source: .microphone)
        let base = Date().addingTimeInterval(-1000)
        let failedAsset = AudioAsset(id: failedSaved.id, source: .microphone, internalFileName: failedSaved.internalFileName, originalFileName: nil, durationSeconds: 1, byteSize: 400, createdAt: base, expiresAt: nil, isPendingProtected: false)
        let successAsset = AudioAsset(id: successSaved.id, source: .microphone, internalFileName: successSaved.internalFileName, originalFileName: nil, durationSeconds: 1, byteSize: 400, createdAt: base.addingTimeInterval(20), expiresAt: nil, isPendingProtected: false)
        let failedAttempt = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: "failed", status: .failed, failureReason: "network", createdAt: base, durationMs: 1000)
        let successAttempt = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: base.addingTimeInterval(20), durationMs: 1000)
        var items = [
            HistoryItem(id: UUID(), audioAsset: failedAsset, attempts: [failedAttempt], authoritativeAttemptID: failedAttempt.id, createdAt: base),
            HistoryItem(id: UUID(), audioAsset: successAsset, attempts: [successAttempt], authoritativeAttemptID: successAttempt.id, createdAt: base.addingTimeInterval(20)),
        ]
        let removed = RetentionService.enforceStorageLimit(items: &items, limitBytes: 500, store: store)
        XCTAssertEqual(removed.count, 1)
        XCTAssertTrue(removed.contains(items[1].id) || removed.contains(items[0].id))
        XCTAssertFalse(store.exists(successAsset), "Older failed must not be chosen before newer successful")
        XCTAssertTrue(store.exists(failedAsset))
        XCTAssertFalse(removed.contains(items[0].id), "Failed older item should remain when successful is available")
    }

    func test_storageLimitAccountsForOrphanFiles() throws {
        let data = Data(repeating: 0x05, count: 100)
        let trackedSaved = try store.saveWAVData(data, originalFileName: nil, source: .microphone)
        let trackedAsset = AudioAsset(id: trackedSaved.id, source: .microphone, internalFileName: trackedSaved.internalFileName, originalFileName: nil, durationSeconds: 1, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: false)
        let orphanURL = tempDir.appendingPathComponent("orphan_\(UUID().uuidString).wav")
        let orphanData = Data(repeating: 0x06, count: 400)
        try orphanData.write(to: orphanURL)
        let attempt = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: "t", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1000)
        var items = [HistoryItem(id: UUID(), audioAsset: trackedAsset, attempts: [attempt], authoritativeAttemptID: attempt.id, createdAt: Date())]
        let initialTotal = store.totalBytesUsed()
        XCTAssertGreaterThanOrEqual(initialTotal, 500, "Orphan file must make total exceed limit")
        let removed = RetentionService.enforceStorageLimit(items: &items, limitBytes: 200, store: store)
        XCTAssertEqual(removed.count, 1)
        XCTAssertFalse(store.exists(trackedAsset))
        XCTAssertTrue(FileManager.default.fileExists(atPath: orphanURL.path), "Orphan must remain and keep total over limit")
        XCTAssertGreaterThan(store.totalBytesUsed(), 200)
    }

    func test_atomicWriteDoesNotDiscardInMemoryOnFailure() throws {
        let parentFile = FileManager.default.temporaryDirectory.appendingPathComponent("AtomicFailFile-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: parentFile.path, contents: Data("x".utf8))
        let dirAsFile = parentFile.appendingPathComponent("history.json")
        let previous = AppState.historyFileOverride
        AppState.historyFileOverride = dirAsFile
        defer {
            AppState.historyFileOverride = previous
            try? FileManager.default.removeItem(at: parentFile)
        }
        let appState = AppState()
        let attempt = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: "hello atomic", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1000)
        let asset = AudioAsset(id: UUID(), source: .microphone, internalFileName: "atomic.wav", originalFileName: nil, durationSeconds: 1, byteSize: 10, createdAt: Date(), expiresAt: nil, isPendingProtected: false)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [attempt], authoritativeAttemptID: attempt.id, createdAt: Date())
        appState._setHistoryForTesting([item])
        let countBefore = appState.transcriptionHistory.count
        XCTAssertThrowsError(try appState.saveHistoryAtomically(), "Saving to a directory path should throw")
        XCTAssertEqual(appState.transcriptionHistory.count, countBefore, "In-memory history must not be discarded on save failure")
        XCTAssertEqual(appState.transcriptionHistory.first?.attempts.first?.authoritativeText, "hello atomic")
    }

    func test_atomicWriteCreatesFileWhenNotExistAndReplacesExisting() throws {
        let historyTemp = FileManager.default.temporaryDirectory.appendingPathComponent("history-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: historyTemp) }
        let previous = AppState.historyFileOverride
        AppState.historyFileOverride = historyTemp
        defer { AppState.historyFileOverride = previous }

        let appState = AppState()
        appState._setHistoryForTesting([])
        let att1 = TranscriptionAttempt(id: UUID(), providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: "first", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1000)
        let item1 = HistoryItem(id: UUID(), audioAsset: nil, attempts: [att1], authoritativeAttemptID: att1.id, createdAt: Date())
        appState._setHistoryForTesting([item1])
        XCTAssertNoThrow(try appState.saveHistoryAtomically())
        XCTAssertTrue(FileManager.default.fileExists(atPath: historyTemp.path))
        let data1 = try Data(contentsOf: historyTemp)
        XCTAssertTrue(String(data: data1, encoding: .utf8)?.contains("first") == true)

        let att2 = TranscriptionAttempt(id: UUID(), providerID: "openai", modelName: "m2", languageCode: "en", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: "second", status: .success, failureReason: nil, createdAt: Date(), durationMs: 1000)
        let item2 = HistoryItem(id: UUID(), audioAsset: nil, attempts: [att2], authoritativeAttemptID: att2.id, createdAt: Date())
        appState._setHistoryForTesting([item1, item2])
        XCTAssertNoThrow(try appState.saveHistoryAtomically())
        let data2 = try Data(contentsOf: historyTemp)
        let decoded = try HistoryStore.decodeHistory(data: data2)
        XCTAssertEqual(decoded.count, 2)
    }

    func test_audioRetentionDefaultsAndStorageLimitDefaults() {
        let settings = AppSettings()
        XCTAssertEqual(settings.audioRetention, .sevenDays)
        XCTAssertEqual(settings.storageLimit, .gb2)
        XCTAssertNotNil(settings.audioExpirationDate(from: Date()))
        XCTAssertEqual(settings.storageLimitBytes(), 2 * 1024 * 1024 * 1024)
        var forever = AppSettings()
        forever.audioRetention = .forever
        XCTAssertNil(forever.audioExpirationDate(from: Date()))
        var unlimited = AppSettings()
        unlimited.storageLimit = .unlimited
        XCTAssertNil(unlimited.storageLimitBytes())
    }

    func test_backwardCompatibleDecodingKeepsDefaults() throws {
        let json = Data(
            """
            {"active_provider_id":"groq","groq":{"model":"whisper-large-v3","language":"ar"}}
            """.utf8)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: json)
        XCTAssertEqual(decoded.audioRetention, .sevenDays)
        XCTAssertEqual(decoded.storageLimit, .gb2)
    }
}
