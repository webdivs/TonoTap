import Foundation

// Transcription history: persistence, retry, re-transcription and retention.
extension AppState {
    // MARK: - Transcription History

    static var historyFileOverride: URL?
    static var historyFile: URL {
        if let historyFileOverride { return historyFileOverride }
        return AppPaths.supportDirectory.appendingPathComponent("history.json")
    }

    private static var recordingsDir: URL {
        AppPaths.supportDirectory.appendingPathComponent("Recordings")
    }

    func appendHistory(_ item: HistoryItem) {
        transcriptionHistory.insert(item, at: 0)
        saveHistoryToDisk()
    }

    func appendHistory(_ entry: TranscriptionEntry) {
        let data = try? JSONEncoder().encode([entry])
        if let data, let items = try? HistoryStore.decodeHistory(data: data), let first = items.first {
            appendHistory(first)
        }
    }

    func saveHistoryAtomically() throws {
        #if DEBUG
            if DebugFlags.readOnly { return }
        #endif
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(transcriptionHistory)
        let fileURL = Self.historyFile
        let tempURL = fileURL.appendingPathExtension("tmp")
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            try data.write(to: tempURL, options: .atomic)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                _ = try FileManager.default.replaceItem(at: fileURL, withItemAt: tempURL, backupItemName: nil, options: [], resultingItemURL: nil)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: fileURL)
            }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }

    func handleHistorySaveFailure(_ error: Error) {
        lastError = "Failed to save history: \(error.localizedDescription)"
        appendLog("Failed to save history: \(error.localizedDescription)", level: .error)
    }

    func saveHistoryToDisk() {
        do {
            try saveHistoryAtomically()
        } catch {
            handleHistorySaveFailure(error)
        }
    }

    func deleteHistoryEntry(_ item: HistoryItem) {
        transcriptionHistory.removeAll { $0.id == item.id }
        if let asset = item.audioAsset {
            do {
                try audioStore.deleteAsset(asset)
            } catch {
                appendLog("Failed to delete audio: \(error.localizedDescription)", level: .error)
            }
        }
        saveHistoryToDisk()
    }

    func deleteHistoryEntry(_ entry: TranscriptionEntry) {
        transcriptionHistory.removeAll { $0.id == entry.id }
        if let fileName = entry.audioFileName, !fileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let asset = AudioAsset(id: UUID(), source: .microphone, internalFileName: fileName, originalFileName: nil, durationSeconds: entry.duration, byteSize: nil, createdAt: entry.timestamp, expiresAt: nil, isPendingProtected: false)
            do {
                try audioStore.deleteAsset(asset)
            } catch {
                appendLog("Failed to delete audio: \(error.localizedDescription)", level: .error)
            }
        }
        saveHistoryToDisk()
    }

    func clearHistory() {
        transcriptionHistory.removeAll()
        let url = Self.historyFile
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        } catch {
            handleHistorySaveFailure(error)
        }
        let recDir = Self.recordingsDir
        do {
            if FileManager.default.fileExists(atPath: recDir.path) {
                try FileManager.default.removeItem(at: recDir)
            }
        } catch {
            handleHistorySaveFailure(error)
        }
        saveHistoryToDisk()
    }

    func audioURL(for item: HistoryItem) -> URL? {
        guard let asset = item.audioAsset else { return nil }
        return audioStore.url(for: asset)
    }

    func audioURL(for entry: TranscriptionEntry) -> URL? {
        guard let fileName = entry.audioFileName, !fileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let asset = AudioAsset(id: UUID(), source: .microphone, internalFileName: fileName, originalFileName: nil, durationSeconds: entry.duration, byteSize: nil, createdAt: entry.timestamp, expiresAt: nil, isPendingProtected: false)
        return audioStore.url(for: asset)
    }

    func isAudioAvailable(for item: HistoryItem) -> Bool {
        guard let asset = item.audioAsset else { return false }
        return audioStore.exists(asset)
    }

    func loadHistory() {
        let url = Self.historyFile
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let decoded: [HistoryItem]
        do {
            decoded = try HistoryStore.decodeHistory(data: Data(contentsOf: url))
        } catch {
            // Starting empty would let the next save overwrite the unreadable
            // file, so move it aside first and keep it for recovery.
            quarantineUnreadableHistory(at: url, error: error)
            return
        }
        #if DEBUG
            if DebugFlags.readOnly {
                transcriptionHistory = decoded
                return
            }  // no cleanup, no save
        #endif
        var mutable = decoded
        let before = mutable
        RetentionService.cleanupExpiredAssets(items: &mutable, settings: settings, store: audioStore)
        let removed = RetentionService.enforceStorageLimit(items: &mutable, settings: settings, store: audioStore)
        transcriptionHistory = mutable
        if mutable != before || !removed.isEmpty {
            saveHistoryToDisk()
        }
        if !removed.isEmpty {
            appendLog("Storage cleanup removed \(removed.count) audio file(s)", level: .info)
        }
    }

    private func quarantineUnreadableHistory(at url: URL, error: Error) {
        #if DEBUG
            if DebugFlags.readOnly { return }
        #endif
        let stamp = Int(Date().timeIntervalSince1970)
        let backup = url.deletingPathExtension()
            .appendingPathExtension("corrupt-\(stamp).json")
        do {
            try FileManager.default.moveItem(at: url, to: backup)
            appendLog("History file unreadable (\(error.localizedDescription)); moved to \(backup.lastPathComponent)", level: .error)
            lastError = L10n.t(
                "History could not be loaded. A backup was saved as \(backup.lastPathComponent).",
                "تعذّر تحميل السجلّ. حُفظت نسخة احتياطية باسم \(backup.lastPathComponent).")
        } catch let moveError {
            appendLog("History file unreadable (\(error.localizedDescription)) and backup failed: \(moveError.localizedDescription)", level: .error)
            lastError = L10n.t("History could not be loaded or backed up.", "تعذّر تحميل السجلّ أو حفظ نسخة احتياطية منه.")
        }
    }

    func recoverStalePendingAttempts() {
        let interruptedMessage = L10n.t("Interrupted: tap Retry to send", "تمت المقاطعة: اضغط إعادة المحاولة للإرسال")
        var needsSave = false
        for idx in transcriptionHistory.indices {
            var item = transcriptionHistory[idx]
            var updated = false
            for aIdx in item.attempts.indices {
                if item.attempts[aIdx].status == .pending {
                    let old = item.attempts[aIdx]
                    let failed = TranscriptionAttempt(
                        id: old.id,
                        providerID: old.providerID,
                        modelName: old.modelName,
                        languageCode: old.languageCode,
                        providerOptions: old.providerOptions,
                        applyTextProcessing: old.applyTextProcessing,
                        rawText: nil,
                        processedText: nil,
                        authoritativeText: nil,
                        status: .failed,
                        failureReason: interruptedMessage,
                        createdAt: old.createdAt,
                        durationMs: old.durationMs,
                        wordTimestamps: nil,
                        processingOutcome: .notRequested
                    )
                    item.attempts[aIdx] = failed
                    updated = true
                    needsSave = true
                }
            }
            if updated {
                if var asset = item.audioAsset {
                    asset.isPendingProtected = true
                    item.audioAsset = asset
                }
                transcriptionHistory[idx] = item
            }
        }
        if needsSave {
            saveHistoryToDisk()
            appendLog("Recovered interrupted transcription: tap Retry to send", level: .warn)
        }
        if let coordinator = retryCoordinator {
            for item in transcriptionHistory {
                guard let asset = item.audioAsset else { continue }
                for attempt in item.attempts where attempt.status == .failed && attempt.failureReason == interruptedMessage {
                    let job = TranscriptionJob(id: attempt.id, audioAssetID: asset.id, providerID: attempt.providerID, modelName: attempt.modelName, languageCode: attempt.languageCode, providerOptions: attempt.providerOptions, applyTextProcessing: attempt.applyTextProcessing)
                    let alreadyPending = coordinator.pendingRecords().contains { self.isSameSnapshot($0.job, job) }
                    if !alreadyPending {
                        let transientError = NSError(domain: NSURLErrorDomain, code: -1001, userInfo: [NSLocalizedDescriptionKey: interruptedMessage])
                        coordinator.registerFailedJob(job, error: transientError, audioAsset: asset)
                    }
                }
            }
        }
    }

    func runRetentionCleanup() {
        #if DEBUG
            if DebugFlags.readOnly { return }
        #endif
        RetentionService.cleanupExpiredAssets(items: &transcriptionHistory, settings: settings, store: audioStore)
        let removed = RetentionService.enforceStorageLimit(items: &transcriptionHistory, settings: settings, store: audioStore)
        if !removed.isEmpty {
            appendLog("Storage cleanup removed \(removed.count) audio file(s)", level: .info)
            saveHistoryToDisk()
        }
    }

    #if DEBUG
        func _setHistoryForTesting(_ items: [HistoryItem]) {
            transcriptionHistory = items
        }
    #endif

    var audioStore: AudioAssetStore {
        #if DEBUG
            if let o = Self.audioStoreOverride { return o }
        #endif
        return AudioAssetStore.shared
    }
}
