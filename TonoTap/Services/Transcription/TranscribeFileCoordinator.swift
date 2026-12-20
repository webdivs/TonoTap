import Foundation

@MainActor
final class TranscribeFileCoordinator: ObservableObject {
    @Published var progress: TranscribeFileProgressState = .idle
    @Published var resultText: String?
    @Published var errorMessage: String?

    private(set) var activeJob: TranscriptionJob?
    private(set) var activeHistoryID: UUID?
    private(set) var activePendingAttemptID: UUID?

    private let saveImportedAudio: (URL) async throws -> AudioAsset
    private let loadWAVData: (AudioAsset) throws -> Data
    private let deleteAsset: (AudioAsset) throws -> Void
    private let getHistory: () -> [HistoryItem]
    private let setHistory: ([HistoryItem]) -> Void
    private let saveHistory: () throws -> Void
    private let engineRunner: (TranscriptionJob, Data) async -> JobResult
    private let engineCanceller: (UUID) -> Void
    private let retryRegistrar: (TranscriptionJob, Error, AudioAsset) -> Void
    private let onLog: (String, LogEntry.Level) -> Void
    private var cancelledRequested = false
    private let onHistoryInserted: (HistoryItem) -> Void
    private var operationGeneration: UInt64 = 0
    private var currentGeneration: UInt64 = 0
    @Published private(set) var lastCompletedHistoryID: UUID?
    @Published private(set) var lastCompletedAttemptID: UUID?

    init(
        saveImportedAudio: @escaping (URL) async throws -> AudioAsset,
        loadWAVData: @escaping (AudioAsset) throws -> Data,
        deleteAsset: @escaping (AudioAsset) throws -> Void = { _ in },
        getHistory: @escaping () -> [HistoryItem],
        setHistory: @escaping ([HistoryItem]) -> Void,
        saveHistory: @escaping () throws -> Void,
        engineRunner: @escaping (TranscriptionJob, Data) async -> JobResult,
        engineCanceller: @escaping (UUID) -> Void,
        retryRegistrar: @escaping (TranscriptionJob, Error, AudioAsset) -> Void,
        onLog: @escaping (String, LogEntry.Level) -> Void,
        onHistoryInserted: @escaping (HistoryItem) -> Void = { _ in }
    ) {
        self.saveImportedAudio = saveImportedAudio
        self.loadWAVData = loadWAVData
        self.deleteAsset = deleteAsset
        self.getHistory = getHistory
        self.setHistory = setHistory
        self.saveHistory = saveHistory
        self.engineRunner = engineRunner
        self.engineCanceller = engineCanceller
        self.retryRegistrar = retryRegistrar
        self.onLog = onLog
        self.onHistoryInserted = onHistoryInserted
    }

    func transcribeFile(
        fileURL: URL,
        providerID: String,
        model: String,
        language: String,
        options: [String: String],
        applyTextProcessing: Bool
    ) async {
        if progress.isBusy {
            let msg = L10n.t("Already transcribing: please wait or cancel.", "جارٍ التفريغ بالفعل: انتظر أو ألغِ.")
            errorMessage = msg
            onLog(msg, .warn)
            return
        }
        operationGeneration &+= 1
        let myGeneration = operationGeneration
        currentGeneration = myGeneration
        cancelledRequested = false
        progress = .normalizing
        resultText = nil
        errorMessage = nil
        lastCompletedHistoryID = nil
        lastCompletedAttemptID = nil

        let asset: AudioAsset
        do {
            asset = try await saveImportedAudio(fileURL)
        } catch {
            if isStaleOrCancelled(myGeneration) {
                progress = .cancelled
                clearOperationState(generation: myGeneration)
                return
            }
            let msg = error.localizedDescription
            errorMessage = msg
            progress = .failed(msg)
            onLog(msg, .error)
            clearOperationState(generation: myGeneration)
            return
        }

        if isStaleOrCancelled(myGeneration) {
            if let err = tryDeleteLogging(asset) { onLog(err, .warn) }
            progress = .cancelled
            clearOperationState(generation: myGeneration)
            return
        }

        let pendingAttempt = TranscriptionAttempt(
            id: UUID(),
            providerID: providerID,
            modelName: model,
            languageCode: language,
            providerOptions: options,
            applyTextProcessing: applyTextProcessing,
            rawText: nil,
            processedText: nil,
            authoritativeText: nil,
            status: .pending,
            failureReason: nil,
            createdAt: Date(),
            durationMs: asset.durationSeconds.map { Int($0 * 1000) }
        )

        var assetForHistory = asset
        assetForHistory.isPendingProtected = true
        let historyItem = HistoryItem(
            id: UUID(),
            audioAsset: assetForHistory,
            attempts: [pendingAttempt],
            authoritativeAttemptID: nil,
            createdAt: Date()
        )

        let beforeHistory = getHistory()
        var history = beforeHistory
        history.insert(historyItem, at: 0)
        setHistory(history)
        do {
            try saveHistory()
        } catch {
            setHistory(beforeHistory)
            do {
                try deleteAsset(asset)
            } catch {
                onLog("Failed to delete asset after history save failure: \(error.localizedDescription)", .warn)
            }
            if isStaleOrCancelled(myGeneration) {
                progress = .cancelled
                clearOperationState(generation: myGeneration)
                return
            }
            let msg = L10n.t("Failed to save history: ", "فشل حفظ السجل: ") + error.localizedDescription
            errorMessage = msg
            progress = .failed(msg)
            onLog(msg, .error)
            clearOperationState(generation: myGeneration)
            return
        }
        onHistoryInserted(historyItem)

        activeHistoryID = historyItem.id
        activePendingAttemptID = pendingAttempt.id

        let job = TranscriptionJob(
            audioAssetID: asset.id,
            providerID: providerID,
            modelName: model,
            languageCode: language,
            providerOptions: options,
            applyTextProcessing: applyTextProcessing
        )
        activeJob = job
        progress = .transcribing

        let audioData: Data
        do {
            audioData = try loadWAVData(asset)
        } catch {
            if isStaleOrCancelled(myGeneration) {
                progress = .cancelled
                clearOperationState(generation: myGeneration)
                return
            }
            let msg = error.localizedDescription
            updatePendingAttempt(to: .failed, failureReason: msg, clearProtected: true)
            errorMessage = msg
            progress = .failed(msg)
            onLog(msg, .error)
            clearOperationState(generation: myGeneration)
            return
        }

        let result = await engineRunner(job, audioData)

        if isStaleOrCancelled(myGeneration) {
            progress = .cancelled
            clearOperationState(generation: myGeneration)
            return
        }

        guard let hid = activeHistoryID, let pendingID = activePendingAttemptID else {
            clearOperationState(generation: myGeneration)
            return
        }

        var updatedHistory = getHistory()
        guard let idx = updatedHistory.firstIndex(where: { $0.id == hid }) else {
            clearOperationState(generation: myGeneration)
            return
        }

        var item = updatedHistory[idx]
        if let attemptIdx = item.attempts.firstIndex(where: { $0.id == pendingID }) {
            item.attempts[attemptIdx] = result.attempt
        } else {
            item.attempts.append(result.attempt)
        }
        if result.attempt.status == .success {
            item.authoritativeAttemptID = result.attempt.id
            if var a = item.audioAsset {
                a.isPendingProtected = false
                item.audioAsset = a
            }
        } else if result.attempt.status == .failed {
            if let reason = result.attempt.failureReason {
                let fakeError = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: reason])
                let protectedSnapshot: AudioAsset
                if var a = item.audioAsset {
                    if TransientErrorClassifier.isTransient(fakeError) {
                        a.isPendingProtected = true
                        item.audioAsset = a
                        protectedSnapshot = a
                        retryRegistrar(job, fakeError, protectedSnapshot)
                    } else {
                        a.isPendingProtected = false
                        item.audioAsset = a
                    }
                }
            } else {
                if var a = item.audioAsset {
                    a.isPendingProtected = false
                    item.audioAsset = a
                }
            }
            onLog(result.attempt.failureReason ?? "Transcription failed", .error)
        } else if result.attempt.status == .cancelled {
            if var a = item.audioAsset {
                a.isPendingProtected = false
                item.audioAsset = a
            }
            onLog("Transcription cancelled", .info)
        } else if result.attempt.status == .pending {
            if var a = item.audioAsset {
                a.isPendingProtected = true
                item.audioAsset = a
            }
        }

        updatedHistory[idx] = item
        setHistory(updatedHistory)
        var finalSaveFailed = false
        var finalSaveError: String?
        do {
            try saveHistory()
        } catch {
            finalSaveFailed = true
            let msg = L10n.t("Failed to save history: ", "فشل حفظ السجل: ") + error.localizedDescription
            finalSaveError = msg
            errorMessage = msg
            onLog(msg, .error)
        }

        if finalSaveFailed {
            if result.attempt.status == .success {
                resultText = result.authoritativeText
                lastCompletedHistoryID = hid
                lastCompletedAttemptID = result.attempt.id
            }
            progress = .failed(finalSaveError ?? L10n.t("Failed to save history", "فشل حفظ السجل"))
            if errorMessage == nil {
                errorMessage = finalSaveError
            }
            clearOperationState(generation: myGeneration)
            return
        }

        switch result.attempt.status {
        case .success:
            resultText = result.authoritativeText
            lastCompletedHistoryID = hid
            lastCompletedAttemptID = result.attempt.id
            progress = .done
        case .cancelled:
            progress = .cancelled
        case .failed:
            errorMessage = result.attempt.failureReason ?? "Transcription failed"
            progress = .failed(errorMessage ?? "Failed")
        case .pending:
            errorMessage = result.attempt.failureReason
            progress = .failed(result.attempt.failureReason ?? "Pending")
        }

        clearOperationState(generation: myGeneration)
    }

    private func isStaleOrCancelled(_ generation: UInt64) -> Bool {
        generation != currentGeneration || cancelledRequested
    }

    private func clearOperationState(generation: UInt64) {
        if generation == currentGeneration {
            activeJob = nil
            activeHistoryID = nil
            activePendingAttemptID = nil
            cancelledRequested = false
        }
    }

    private func tryDeleteLogging(_ asset: AudioAsset) -> String? {
        do {
            try deleteAsset(asset)
            return nil
        } catch {
            return "Failed to delete asset after save failure: \(error.localizedDescription)"
        }
    }

    private func updatePendingAttempt(to status: AttemptStatus, failureReason: String?, clearProtected: Bool = false) {
        guard let hid = activeHistoryID, let pendingID = activePendingAttemptID else { return }
        var history = getHistory()
        guard let idx = history.firstIndex(where: { $0.id == hid }) else { return }
        var item = history[idx]
        if let attemptIdx = item.attempts.firstIndex(where: { $0.id == pendingID }) {
            let old = item.attempts[attemptIdx]
            let updated = TranscriptionAttempt(
                id: old.id,
                providerID: old.providerID,
                modelName: old.modelName,
                languageCode: old.languageCode,
                providerOptions: old.providerOptions,
                applyTextProcessing: old.applyTextProcessing,
                rawText: old.rawText,
                processedText: old.processedText,
                authoritativeText: old.authoritativeText,
                status: status,
                failureReason: failureReason,
                createdAt: old.createdAt,
                durationMs: old.durationMs
            )
            item.attempts[attemptIdx] = updated
            if clearProtected, var a = item.audioAsset {
                a.isPendingProtected = false
                item.audioAsset = a
            }
            history[idx] = item
            setHistory(history)
            do {
                try saveHistory()
            } catch {
                onLog("Failed to save history: \(error.localizedDescription)", .error)
            }
        }
    }

    func cancel() {
        if !progress.isBusy && activeJob == nil && activeHistoryID == nil {
            return
        }
        cancelledRequested = true
        if let job = activeJob {
            engineCanceller(job.id)
        }
        progress = .cancelling
        if let hid = activeHistoryID, let pendingID = activePendingAttemptID {
            var history = getHistory()
            if let idx = history.firstIndex(where: { $0.id == hid }) {
                var item = history[idx]
                if let attemptIdx = item.attempts.firstIndex(where: { $0.id == pendingID }) {
                    let old = item.attempts[attemptIdx]
                    if old.status == .pending {
                        let cancelled = TranscriptionAttempt(
                            id: old.id,
                            providerID: old.providerID,
                            modelName: old.modelName,
                            languageCode: old.languageCode,
                            providerOptions: old.providerOptions,
                            applyTextProcessing: old.applyTextProcessing,
                            rawText: nil,
                            processedText: nil,
                            authoritativeText: nil,
                            status: .cancelled,
                            failureReason: "Cancelled",
                            createdAt: old.createdAt,
                            durationMs: old.durationMs
                        )
                        item.attempts[attemptIdx] = cancelled
                        if var a = item.audioAsset {
                            a.isPendingProtected = false
                            item.audioAsset = a
                        }
                        history[idx] = item
                        setHistory(history)
                        do {
                            try saveHistory()
                        } catch {
                            onLog("Failed to save history: \(error.localizedDescription)", .error)
                        }
                        onLog("Transcription cancelled", .info)
                    }
                }
            }
        }
    }
}
