import Foundation

// History attempts: retry, re-transcribe, offline WhisperKit and choosing the
// authoritative result.
extension AppState {
    private enum HistoryAuthoritativePolicy { case retryExact, never }

    private func validateHistoryProvider(providerID: String, model: String) -> String? {
        let descriptor = ProviderRegistry.shared.descriptor(for: providerID)
        if let override = Self.historyProviderAvailabilityOverride {
            if !override(providerID, model) {
                return L10n.t("Missing API key: set in Providers → ", "مفتاح API مفقود: اضبطه في المزوّدون ← ") + descriptor.displayName + "."
            }
            return nil
        }
        if descriptor.id == "local-whisper" {
            if WhisperModelManager.downloadedModelPath(for: model) == nil {
                return L10n.t("Local model not downloaded: download in Providers.", "النموذج المحلي غير منزّل: نزّله من المزوّدين.")
            }
        } else if !descriptor.keychainAccount.isEmpty {
            if KeychainService.getAPIKey(for: descriptor.keychainAccount) == nil {
                return L10n.t("Missing API key: set in Providers → ", "مفتاح API مفقود: اضبطه في المزوّدون ← ") + descriptor.displayName + "."
            }
        }
        return nil
    }

    private func runHistoryAttempt(historyID: UUID, sourceAttemptID: UUID, providerID: String, model: String, language: String, options: [String: String], applyTextProcessing: Bool, policy: HistoryAuthoritativePolicy, expectedDuration: TimeInterval?) async {
        historyActionError = nil
        guard let historyIdx = transcriptionHistory.firstIndex(where: { $0.id == historyID }) else {
            let msg = L10n.t("History item not found", "عنصر السجل غير موجود")
            lastError = msg
            historyActionError = msg
            appendLog(msg, level: .error)
            return
        }
        let itemSnap = transcriptionHistory[historyIdx]
        guard itemSnap.attempts.contains(where: { $0.id == sourceAttemptID }) else {
            let msg = L10n.t("Attempt not found", "المحاولة غير موجودة")
            lastError = msg
            historyActionError = msg
            appendLog(msg, level: .error)
            return
        }
        guard let asset = itemSnap.audioAsset, isAudioAvailable(for: itemSnap) else {
            let msg = L10n.t("Audio unavailable", "الصوت غير متاح")
            lastError = msg
            historyActionError = msg
            appendLog(msg, level: .error)
            return
        }
        guard !inFlightHistoryItemIDs.contains(historyID) else {
            let msg = L10n.t("Already in progress", "قيد التنفيذ بالفعل")
            historyActionError = msg
            appendLog(msg, level: .warn)
            return
        }
        inFlightHistoryItemIDs.insert(historyID)
        defer { inFlightHistoryItemIDs.remove(historyID) }

        if let msg = validateHistoryProvider(providerID: providerID, model: model) {
            lastError = msg
            historyActionError = msg
            appendLog(msg, level: .error)
            return
        }
        let duration = expectedDuration ?? asset.durationSeconds ?? itemSnap.attempts.first(where: { $0.id == sourceAttemptID })?.durationMs.map { Double($0) / 1000.0 } ?? 0
        let descriptor = ProviderRegistry.shared.descriptor(for: providerID)
        let validation = descriptor.validate(requestSeconds: duration, options: options)
        if case .incompatible(let reason) = validation {
            lastError = reason
            historyActionError = reason
            appendLog(reason, level: .error)
            return
        }

        let pendingID = UUID()
        let pending = TranscriptionAttempt(
            id: pendingID,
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
        guard let historyIdx2 = transcriptionHistory.firstIndex(where: { $0.id == historyID }) else {
            let msg = L10n.t("History item not found", "عنصر السجل غير موجود")
            lastError = msg
            historyActionError = msg
            appendLog(msg, level: .error)
            return
        }
        var updatedItem = transcriptionHistory[historyIdx2]
        updatedItem.attempts.append(pending)
        if var a = updatedItem.audioAsset {
            a.isPendingProtected = true
            updatedItem.audioAsset = a
        }
        let before = transcriptionHistory
        transcriptionHistory[historyIdx2] = updatedItem
        do {
            try saveHistoryAtomically()
        } catch {
            transcriptionHistory = before
            handleHistorySaveFailure(error)
            let msg = L10n.t("Failed to save history: ", "فشل حفظ السجل: ") + error.localizedDescription
            lastError = msg
            historyActionError = msg
            appendLog(msg, level: .error)
            return
        }

        let audioData: Data
        do {
            if let loader = Self.historyAudioLoader {
                audioData = try await loader(asset)
            } else {
                audioData = try audioStore.loadWAVData(for: asset)
            }
        } catch {
            if let idx = transcriptionHistory.firstIndex(where: { $0.id == historyID }),
                let pendingIdx = transcriptionHistory[idx].attempts.firstIndex(where: { $0.id == pendingID })
            {
                var it = transcriptionHistory[idx]
                let failed = TranscriptionAttempt(
                    id: pendingID,
                    providerID: providerID,
                    modelName: model,
                    languageCode: language,
                    providerOptions: options,
                    applyTextProcessing: applyTextProcessing,
                    rawText: nil,
                    processedText: nil,
                    authoritativeText: nil,
                    status: .failed,
                    failureReason: error.localizedDescription,
                    createdAt: pending.createdAt,
                    durationMs: pending.durationMs
                )
                it.attempts[pendingIdx] = failed
                var sideEffect: (() -> Void)?
                if var a = it.audioAsset {
                    let fake = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: error.localizedDescription])
                    let isTransient = TransientErrorClassifier.isTransient(fake)
                    a.isPendingProtected = isTransient
                    it.audioAsset = a
                    if isTransient {
                        let jobForRetry = TranscriptionJob(id: pendingID, audioAssetID: asset.id, providerID: providerID, modelName: model, languageCode: language, providerOptions: options, applyTextProcessing: applyTextProcessing)
                        sideEffect = { [weak self] in self?.retryCoordinator?.registerFailedJob(jobForRetry, error: fake, audioAsset: a) }
                    }
                }
                transcriptionHistory[idx] = it
                do {
                    if Self.shouldFailHistoryFinalSave {
                        throw NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to save history"])
                    }
                    try saveHistoryAtomically()
                    sideEffect?()
                } catch {
                    handleHistorySaveFailure(error)
                    let msg = L10n.t("Failed to save history: ", "فشل حفظ السجل: ") + error.localizedDescription
                    lastError = msg
                    historyActionError = msg
                    if let errMsg = historyActionError { appendLog(errMsg, level: .error) }
                    return
                }
            }
            let msg = error.localizedDescription
            lastError = msg
            historyActionError = msg
            appendLog(msg, level: .error)
            return
        }

        let job = TranscriptionJob(id: UUID(), audioAssetID: asset.id, providerID: providerID, modelName: model, languageCode: language, providerOptions: options, applyTextProcessing: applyTextProcessing)
        let result: JobResult
        if let runner = Self.historyEngineRunner {
            result = await runner(job, audioData)
        } else {
            let engine = makeConfiguredJobEngine()
            result = await engine.run(job: job, audioData: audioData)
        }

        guard let finalIdx = transcriptionHistory.firstIndex(where: { $0.id == historyID }),
            let pendingIdx2 = transcriptionHistory[finalIdx].attempts.firstIndex(where: { $0.id == pendingID })
        else {
            return
        }
        var finalItem = transcriptionHistory[finalIdx]
        finalItem.attempts[pendingIdx2] = result.attempt
        var coordinatorAction: (() -> Void)?
        if result.attempt.status == .success {
            switch policy {
            case .retryExact:
                let hasSuccessfulAuthoritative = finalItem.authoritativeAttempt()?.status == .success
                if !hasSuccessfulAuthoritative {
                    finalItem.authoritativeAttemptID = result.attempt.id
                }
            case .never:
                break
            }
            if var a = finalItem.audioAsset {
                a.isPendingProtected = false
                finalItem.audioAsset = a
            }
            coordinatorAction = { [weak self] in
                self?.retryCoordinator?.clearPending(exactMatchFor: job)
            }
        } else if result.attempt.status == .failed {
            let reason = result.attempt.failureReason ?? ""
            let fake = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: reason])
            let isTransient = TransientErrorClassifier.isTransient(fake)
            if var a = finalItem.audioAsset {
                a.isPendingProtected = isTransient
                finalItem.audioAsset = a
                if isTransient {
                    coordinatorAction = { [weak self] in self?.retryCoordinator?.registerFailedJob(job, error: fake, audioAsset: a) }
                } else {
                    coordinatorAction = { [weak self] in self?.retryCoordinator?.clearPending(jobID: job.id) }
                }
            }
        } else if result.attempt.status == .cancelled {
            if var a = finalItem.audioAsset {
                a.isPendingProtected = false
                finalItem.audioAsset = a
            }
            coordinatorAction = { [weak self] in self?.retryCoordinator?.clearPending(jobID: job.id) }
        }
        transcriptionHistory[finalIdx] = finalItem
        do {
            if Self.shouldFailHistoryFinalSave {
                throw NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to save history"])
            }
            try saveHistoryAtomically()
            coordinatorAction?()
        } catch {
            handleHistorySaveFailure(error)
            let msg = L10n.t("Failed to save history: ", "فشل حفظ السجل: ") + error.localizedDescription
            lastError = msg
            historyActionError = msg
            if let m = historyActionError { appendLog(m, level: .error) }
            return
        }
        historyActionError = nil
        if result.attempt.status == .success {
            switch policy {
            case .retryExact:
                appendLog(L10n.t("Retry successful", "نجحت إعادة المحاولة"), level: .ok)
            case .never:
                appendLog(L10n.t("Re-transcribe successful", "نجح التفريغ مجدداً"), level: .ok)
            }
        } else if result.attempt.status == .failed {
            lastError = result.attempt.failureReason
            historyActionError = result.attempt.failureReason
            if let msg = result.attempt.failureReason { appendLog(msg, level: .error) }
        }
    }

    func retryFailedAttempt(historyID: UUID, attemptID: UUID) async {
        guard let idx = transcriptionHistory.firstIndex(where: { $0.id == historyID }),
            let src = transcriptionHistory[idx].attempts.first(where: { $0.id == attemptID })
        else {
            let msg = L10n.t("Attempt not found", "المحاولة غير موجودة")
            lastError = msg
            historyActionError = msg
            appendLog(msg, level: .error)
            return
        }
        guard src.status == .failed else {
            let msg = L10n.t("Only failed attempts can be retried", "يمكن إعادة محاولة المحاولات الفاشلة فقط")
            historyActionError = msg
            appendLog(msg, level: .warn)
            return
        }
        let replayModel = GeminiMicrophoneModel.recordedModel(providerID: src.providerID, model: src.modelName)
        await runHistoryAttempt(historyID: historyID, sourceAttemptID: attemptID, providerID: src.providerID, model: replayModel, language: src.languageCode, options: src.providerOptions, applyTextProcessing: src.applyTextProcessing, policy: .retryExact, expectedDuration: nil)
    }

    func reTranscribe(historyID: UUID, attemptID: UUID, providerID: String, model: String, language: String, options: [String: String], applyTextProcessing: Bool) async {
        let replayModel = GeminiMicrophoneModel.recordedModel(providerID: providerID, model: model)
        await runHistoryAttempt(historyID: historyID, sourceAttemptID: attemptID, providerID: providerID, model: replayModel, language: language, options: options, applyTextProcessing: applyTextProcessing, policy: .never, expectedDuration: nil)
    }

    func setAuthoritativeResult(historyID: UUID, attemptID: UUID) {
        guard let idx = transcriptionHistory.firstIndex(where: { $0.id == historyID }) else {
            let msg = L10n.t("History item not found", "عنصر السجل غير موجود")
            lastError = msg
            historyActionError = msg
            appendLog(msg, level: .error)
            return
        }
        let beforeItem = transcriptionHistory[idx]
        var item = beforeItem
        guard let attempt = item.attempts.first(where: { $0.id == attemptID }) else {
            let msg = L10n.t("Attempt not found", "المحاولة غير موجودة")
            lastError = msg
            historyActionError = msg
            appendLog(msg, level: .error)
            return
        }
        guard attempt.status == .success else {
            let msg = L10n.t("Only successful results can be set as authoritative", "يمكن تعيين النتائج الناجحة فقط كنتيجة معتمدة")
            historyActionError = msg
            appendLog(msg, level: .warn)
            return
        }
        item.authoritativeAttemptID = attemptID
        transcriptionHistory[idx] = item
        do {
            if Self.shouldFailHistoryFinalSave {
                throw NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to save history"])
            }
            try saveHistoryAtomically()
            historyActionError = nil
            appendLog(L10n.t("Authoritative result updated", "تم تحديث النتيجة المعتمدة"), level: .ok)
        } catch {
            transcriptionHistory[idx] = beforeItem
            handleHistorySaveFailure(error)
            let msg = L10n.t("Failed to save history: ", "فشل حفظ السجل: ") + error.localizedDescription
            lastError = msg
            historyActionError = msg
            appendLog(msg, level: .error)
        }
    }

    func transcribeOfflineWithWhisperKit(historyID: UUID) async {
        guard let idx = transcriptionHistory.firstIndex(where: { $0.id == historyID }) else {
            let msg = L10n.t("History item not found", "عنصر السجل غير موجود")
            lastError = msg
            historyActionError = msg
            appendLog(msg, level: .error)
            return
        }
        let item = transcriptionHistory[idx]
        guard item.audioAsset != nil, isAudioAvailable(for: item) else {
            let msg = L10n.t("Audio unavailable", "الصوت غير متاح")
            lastError = msg
            historyActionError = msg
            appendLog(msg, level: .error)
            return
        }
        let model = settings.localWhisper.selectedModelID
        let language = settings.localWhisper.language
        let whisperPath: String?
        if let override = Self.whisperAvailabilityTestOverride {
            whisperPath = override ? "/tmp/fake" : nil
        } else {
            whisperPath = WhisperModelManager.downloadedModelPath(for: model)
        }
        guard whisperPath != nil else {
            let msg = L10n.t("Local model not downloaded: download in Providers.", "النموذج المحلي غير منزّل: نزّله من المزوّدين.")
            lastError = msg
            historyActionError = msg
            appendLog(msg, level: .error)
            return
        }
        let latestAttemptID = item.attempts.last?.id ?? item.attempts.first?.id ?? UUID()
        await runHistoryAttempt(historyID: historyID, sourceAttemptID: latestAttemptID, providerID: "local-whisper", model: model, language: language, options: [:], applyTextProcessing: false, policy: .never, expectedDuration: nil)
    }

    @available(*, deprecated, message: "Use retryFailedAttempt(historyID:attemptID:) with job engine")
    func retryTranscription(for entry: TranscriptionEntry) {
        appendLog(L10n.t("Legacy retry not supported: use History grouped retry", "إعادة المحاولة القديمة غير مدعومة"), level: .warn)
    }

    // MARK: - Test seams

    #if DEBUG
        static var historyAudioLoaderOverride: (@MainActor @Sendable (AudioAsset) async throws -> Data)?
        static var historyEngineRunnerOverride: (@MainActor @Sendable (TranscriptionJob, Data) async -> JobResult)?
        static var providerAvailabilityOverride: (@Sendable (String, String) -> Bool)?
        static var whisperAvailabilityOverride: Bool?
        static var historyFinalSaveShouldFailForTesting = false
        static var audioStoreOverride: AudioAssetStore?
        static func _resetHistoryOverridesForTesting() {
            historyAudioLoaderOverride = nil
            historyEngineRunnerOverride = nil
            providerAvailabilityOverride = nil
            whisperAvailabilityOverride = nil
            historyFinalSaveShouldFailForTesting = false
            audioStoreOverride = nil
        }
    #endif

    private static var historyProviderAvailabilityOverride: (@Sendable (String, String) -> Bool)? {
        #if DEBUG
            return providerAvailabilityOverride
        #else
            return nil
        #endif
    }

    private static var historyAudioLoader: (@MainActor @Sendable (AudioAsset) async throws -> Data)? {
        #if DEBUG
            return historyAudioLoaderOverride
        #else
            return nil
        #endif
    }

    private static var historyEngineRunner: (@MainActor @Sendable (TranscriptionJob, Data) async -> JobResult)? {
        #if DEBUG
            return historyEngineRunnerOverride
        #else
            return nil
        #endif
    }

    private static var whisperAvailabilityTestOverride: Bool? {
        #if DEBUG
            return whisperAvailabilityOverride
        #else
            return nil
        #endif
    }

    private static var shouldFailHistoryFinalSave: Bool {
        #if DEBUG
            return historyFinalSaveShouldFailForTesting
        #else
            return false
        #endif
    }
}
