import Foundation

// Transcribe File pane: engine and coordinator wiring.
extension AppState {
    // MARK: - Transcribe File

    private func makeTranscribeFileEngine() -> TranscriptionJobEngine {
        let engine = makeConfiguredJobEngine()
        transcribeFileEngine = engine
        return engine
    }

    var transcribeFileCoordinator: TranscribeFileCoordinator {
        if let c = transcribeFileCoordinatorImpl { return c }
        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: { [weak self] url in
                guard let self else { throw NSError(domain: "AppState", code: 0, userInfo: [NSLocalizedDescriptionKey: "AppState deallocated"]) }
                return try await self.audioStore.saveImportedAudio(fileAt: url)
            },
            loadWAVData: { [weak self] asset in
                guard let self else { throw NSError(domain: "AppState", code: 0, userInfo: [NSLocalizedDescriptionKey: "AppState deallocated"]) }
                return try self.audioStore.loadWAVData(for: asset)
            },
            deleteAsset: { [weak self] asset in
                guard let self else { throw NSError(domain: "AppState", code: 0, userInfo: [NSLocalizedDescriptionKey: "AppState deallocated"]) }
                try self.audioStore.deleteAsset(asset)
            },
            getHistory: { [weak self] in self?.transcriptionHistory ?? [] },
            setHistory: { [weak self] items in self?.transcriptionHistory = items },
            saveHistory: { [weak self] in
                guard let self else { throw NSError(domain: "AppState", code: 0, userInfo: [NSLocalizedDescriptionKey: "AppState unavailable"]) }
                try self.saveHistoryAtomically()
            },
            engineRunner: { [weak self] job, data in
                guard let self else {
                    return JobResult(jobID: job.id, attempt: TranscriptionAttempt(id: UUID(), providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode, providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "AppState unavailable", createdAt: Date(), durationMs: nil), authoritativeText: "")
                }
                let engine = self.makeTranscribeFileEngine()
                return await engine.run(job: job, audioData: data)
            },
            engineCanceller: { [weak self] jobID in
                self?.transcribeFileEngine?.cancel(jobID: jobID)
            },
            retryRegistrar: { [weak self] job, error, asset in
                self?.retryCoordinator?.registerFailedJob(job, error: error, audioAsset: asset)
            },
            onLog: { [weak self] msg, level in self?.appendLog(msg, level: level) }
        )
        transcribeFileCoordinatorImpl = coordinator
        coordinator.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        coordinator.$progress.sink { [weak self] p in
            self?.transcribeFileProgress = p
        }.store(in: &cancellables)
        coordinator.$resultText.sink { [weak self] t in
            self?.transcribeFileResult = t
        }.store(in: &cancellables)
        coordinator.$errorMessage.sink { [weak self] e in
            self?.transcribeFileError = e
        }.store(in: &cancellables)
        coordinator.$lastCompletedHistoryID.sink { [weak self] id in
            self?.lastTranscribeFileHistoryID = id
        }.store(in: &cancellables)
        coordinator.$lastCompletedAttemptID.sink { [weak self] id in
            self?.lastTranscribeFileAttemptID = id
        }.store(in: &cancellables)
        return coordinator
    }

    #if DEBUG
        func _setTranscribeFileCoordinatorForTesting(_ coordinator: TranscribeFileCoordinator) {
            transcribeFileCoordinatorImpl = coordinator
            coordinator.objectWillChange.sink { [weak self] _ in
                self?.objectWillChange.send()
            }.store(in: &cancellables)
            coordinator.$progress.sink { [weak self] p in self?.transcribeFileProgress = p }.store(in: &cancellables)
            coordinator.$resultText.sink { [weak self] t in self?.transcribeFileResult = t }.store(in: &cancellables)
            coordinator.$errorMessage.sink { [weak self] e in self?.transcribeFileError = e }.store(in: &cancellables)
            coordinator.$lastCompletedHistoryID.sink { [weak self] id in self?.lastTranscribeFileHistoryID = id }.store(in: &cancellables)
            coordinator.$lastCompletedAttemptID.sink { [weak self] id in self?.lastTranscribeFileAttemptID = id }.store(in: &cancellables)
        }
    #endif

    func transcribeFile(fileURL: URL, providerID: String, model: String, language: String, options: [String: String], applyTextProcessing: Bool) async {
        await transcribeFileCoordinator.transcribeFile(fileURL: fileURL, providerID: providerID, model: model, language: language, options: options, applyTextProcessing: applyTextProcessing)
    }

    func cancelTranscribeFile() {
        transcribeFileCoordinator.cancel()
    }
}
