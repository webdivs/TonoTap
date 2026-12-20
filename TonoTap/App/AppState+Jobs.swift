import Foundation
import Network

// Transcription jobs: engine wiring, pending-job persistence, retry coordinator and connectivity.
extension AppState {
    static func isDelayed(for pipelineState: PipelineState?, forceDelayed: Bool) -> Bool {
        if forceDelayed { return true }
        guard let state = pipelineState else { return false }
        if case .idle = state { return true }
        return false
    }

    /// Engine for dictation jobs: persists attempts, writes the clipboard and
    /// notifies when a result lands after the pipeline went idle.
    func makeJobEngine(for pipeline: DictationPipeline? = nil, forceDelayed: Bool = false) -> TranscriptionJobEngine {
        makeConfiguredJobEngine(
            onPersist: { [weak self] job, attempt in
                self?.persistJobAttempt(job: job, attempt: attempt)
            },
            clipboardWriter: { text in ClipboardService.setText(text) },
            notifier: { [weak self] _ in
                Task { @MainActor [weak self] in
                    await DelayedResultNotifier.notifyDelayedSuccess(onLog: { msg, level in
                        self?.appendLog(msg, level: level)
                    })
                }
            },
            isDelayed: { [weak pipeline] in
                AppState.isDelayed(for: pipeline?.state, forceDelayed: forceDelayed)
            }
        )
    }

    /// Shared transcriber + text-processing wiring for every job engine. The
    /// defaults suit one-off jobs (History replay, Transcribe File): no
    /// persistence, clipboard write or delayed notification.
    func makeConfiguredJobEngine(
        onPersist: @MainActor @Sendable @escaping (TranscriptionJob, TranscriptionAttempt) -> Void = { _, _ in },
        clipboardWriter: @MainActor @Sendable @escaping (String) -> Void = { _ in },
        notifier: @MainActor @Sendable @escaping (String) -> Void = { _ in },
        isDelayed: @MainActor @Sendable @escaping () -> Bool = { false }
    ) -> TranscriptionJobEngine {
        TranscriptionJobEngine(
            transcriberFactory: { [weak self] providerID, jobOptions in
                guard let self else { return nil }
                let descriptor = ProviderRegistry.shared.descriptor(for: providerID)
                guard let t = ProviderRegistry.shared.makeTranscriber(for: descriptor, settings: self.settings, jobOptions: jobOptions) else { return nil }
                return self.withEffectivePrompt(t)
            },
            textProcessor: { [weak self] text, apply in
                guard let self, apply else { return nil }
                var final = OutputProcessor.applyReplacements(text, settings: self.settings)
                do {
                    if let llm = try await OutputProcessor.applyLLMIfEnabled(final, settings: self.settings) {
                        final = llm
                    }
                } catch {
                    self.appendLog("Post-processing failed: using raw transcript. \(error.localizedDescription)", level: .warn)
                }
                return final == text ? nil : final
            },
            onPersist: onPersist,
            clipboardWriter: clipboardWriter,
            notifier: notifier,
            isDelayed: isDelayed,
            durationEstimator: { data in TranscriptionJobEngine.defaultDurationEstimator(data: data) },
            onLog: { [weak self] message, level in self?.appendLog(message, level: level) }
        )
    }

    func createPendingMicHistoryItem(wavData: Data, duration: TimeInterval, jobID: UUID, providerID: String, modelName: String, languageCode: String, providerOptions: [String: String], applyTextProcessing: Bool) -> UUID {
        do {
            let saved = try audioStore.saveWAVData(wavData, originalFileName: nil, source: .microphone)
            let asset = AudioAsset(id: saved.id, source: saved.source, internalFileName: saved.internalFileName, originalFileName: saved.originalFileName, durationSeconds: duration, byteSize: wavData.count, createdAt: saved.createdAt, expiresAt: nil, isPendingProtected: true)
            let pending = TranscriptionAttempt(
                id: jobID,
                providerID: providerID,
                modelName: modelName,
                languageCode: languageCode,
                providerOptions: providerOptions,
                applyTextProcessing: applyTextProcessing,
                rawText: nil,
                processedText: nil,
                authoritativeText: nil,
                status: .pending,
                failureReason: nil,
                createdAt: Date(),
                durationMs: Int(duration * 1000),
                processingOutcome: .notRequested
            )
            let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [pending], authoritativeAttemptID: nil, createdAt: Date())
            transcriptionHistory.insert(item, at: 0)
            saveHistoryToDisk()
            // Enforce the retention period and the storage limit with the new
            // file counted. It is pending-protected, so it is never the one removed.
            runRetentionCleanup()
            appendLog("Audio saved to internal storage: \(saved.internalFileName)", level: .ok)
            return asset.id
        } catch {
            appendLog("Failed to save audio: \(error.localizedDescription)", level: .warn)
            let assetID = UUID()
            let itemID = UUID()
            let pending = TranscriptionAttempt(
                id: jobID,
                providerID: providerID,
                modelName: modelName,
                languageCode: languageCode,
                providerOptions: providerOptions,
                applyTextProcessing: applyTextProcessing,
                rawText: nil,
                processedText: nil,
                authoritativeText: nil,
                status: .pending,
                failureReason: nil,
                createdAt: Date(),
                durationMs: Int(duration * 1000),
                processingOutcome: .notRequested
            )
            let item = HistoryItem(id: itemID, audioAsset: nil, attempts: [pending], authoritativeAttemptID: nil, createdAt: Date())
            transcriptionHistory.insert(item, at: 0)
            pendingSyntheticMap[assetID] = itemID
            saveHistoryToDisk()
            return assetID
        }
    }

    func createPendingMicHistoryItem(wavData: Data, duration: TimeInterval) -> UUID {
        createPendingMicHistoryItem(wavData: wavData, duration: duration, jobID: UUID(), providerID: "unknown", modelName: "", languageCode: "", providerOptions: [:], applyTextProcessing: false)
    }

    func isSameSnapshot(_ a: TranscriptionJob, _ b: TranscriptionJob) -> Bool {
        return a.audioAssetID == b.audioAssetID
            && a.providerID == b.providerID
            && a.modelName == b.modelName
            && a.languageCode == b.languageCode
            && a.providerOptions == b.providerOptions
            && a.applyTextProcessing == b.applyTextProcessing
    }

    func persistJobAttempt(job: TranscriptionJob, attempt: TranscriptionAttempt) {
        if let idx = transcriptionHistory.firstIndex(where: { $0.audioAsset?.id == job.audioAssetID }) {
            var item = transcriptionHistory[idx]
            if let pendingIdx = item.attempts.firstIndex(where: { $0.id == job.id && $0.status == .pending }) {
                item.attempts[pendingIdx] = attempt
            } else {
                item.attempts.append(attempt)
            }
            if attempt.status == .success {
                item.authoritativeAttemptID = attempt.id
            }
            transcriptionHistory[idx] = item
            // Coordinator handling before reconciliation: use preserved transient flag when available
            if attempt.status == .failed, let reason = attempt.failureReason {
                appendLog("Transcription failed: \(reason)", level: .error)
                let isTransient: Bool
                if let flag = attempt.isTransientForRetry {
                    isTransient = flag
                } else {
                    let fakeError = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: reason])
                    isTransient = TransientErrorClassifier.isTransient(fakeError)
                }
                if isTransient {
                    let transientError = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet, userInfo: [NSLocalizedDescriptionKey: reason])
                    if let asset = item.audioAsset {
                        retryCoordinator?.registerFailedJob(job, error: transientError, audioAsset: asset)
                    } else if let asset = transcriptionHistory.first(where: { $0.audioAsset?.id == job.audioAssetID })?.audioAsset {
                        retryCoordinator?.registerFailedJob(job, error: transientError, audioAsset: asset)
                    }
                }
            } else if attempt.status == .success {
                appendLog("Transcription saved via job engine.", level: .ok)
                retryCoordinator?.clearPending(jobID: job.id)
            } else if attempt.status == .cancelled {
                retryCoordinator?.clearPending(jobID: job.id)
            }
            // Reconcile protection from whole state
            if var asset = transcriptionHistory[idx].audioAsset {
                var item2 = transcriptionHistory[idx]
                let hasPendingAttempt = item2.attempts.contains(where: { $0.status == .pending })
                let hasPendingRetry = retryCoordinator?.pendingRecords().contains(where: { $0.audioAsset.id == asset.id }) ?? false
                asset.isPendingProtected = hasPendingAttempt || hasPendingRetry
                item2.audioAsset = asset
                transcriptionHistory[idx] = item2
            }
            saveHistoryToDisk()
        } else if let mappedItemID = pendingSyntheticMap[job.audioAssetID],
            let idx = transcriptionHistory.firstIndex(where: { $0.id == mappedItemID })
        {
            var item = transcriptionHistory[idx]
            if let pendingIdx = item.attempts.firstIndex(where: { $0.id == job.id && $0.status == .pending }) {
                item.attempts[pendingIdx] = attempt
            } else {
                item.attempts.append(attempt)
            }
            if attempt.status == .success {
                item.authoritativeAttemptID = attempt.id
            }
            transcriptionHistory[idx] = item
            if attempt.status == .failed, let reason = attempt.failureReason {
                appendLog("Transcription failed: \(reason)", level: .error)
                let fakeError = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: reason])
                if TransientErrorClassifier.isTransient(fakeError) {
                    // No asset to protect (synthetic has nil asset); still register if we had one? synthetic has no asset, so nothing to register
                }
            } else if attempt.status == .success {
                appendLog("Transcription saved via job engine.", level: .ok)
                retryCoordinator?.clearPending(jobID: job.id)
            } else if attempt.status == .cancelled {
                retryCoordinator?.clearPending(jobID: job.id)
            }
            // Synthetic items have nil asset, no protection to reconcile
            pendingSyntheticMap.removeValue(forKey: job.audioAssetID)
            saveHistoryToDisk()
        } else {
            let item = HistoryItem(id: UUID(), audioAsset: nil, attempts: [attempt], authoritativeAttemptID: attempt.status == .success ? attempt.id : nil, createdAt: Date())
            transcriptionHistory.insert(item, at: 0)
            saveHistoryToDisk()
            if attempt.status == .failed, let reason = attempt.failureReason {
                appendLog("Transcription failed: \(reason)", level: .error)
                let fakeError = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: reason])
                if TransientErrorClassifier.isTransient(fakeError) {
                    // No asset to register
                }
            } else if attempt.status == .success {
                appendLog("Transcription saved via job engine.", level: .ok)
                retryCoordinator?.clearPending(jobID: job.id)
            } else if attempt.status == .cancelled {
                retryCoordinator?.clearPending(jobID: job.id)
            }
        }
    }

    func setupRetryCoordinator() {
        let storage = Self.pendingJobsFile
        retryCoordinator = RetryCoordinator(
            storageURL: storage,
            isAutoRetryEnabled: settings.autoRetryEnabled,
            engineRunner: { [weak self] job, data in
                guard let self else { return nil }
                let engine = self.makeJobEngine(forceDelayed: true)
                let result = await engine.run(job: job, audioData: data)
                return result
            },
            audioLoader: { [weak self] asset async throws in
                guard let self else { throw NSError(domain: "AppState", code: 0, userInfo: [NSLocalizedDescriptionKey: "AppState deallocated"]) }
                return try self.audioStore.loadWAVData(for: asset)
            },
            onLog: { [weak self] msg, level in
                self?.appendLog(msg, level: level)
            }
        )
    }

    func restorePendingJobs() {
        guard let coordinator = retryCoordinator else { return }
        let records = coordinator.pendingRecords()
        if records.isEmpty { return }
        var restored = 0
        for rec in records {
            if transcriptionHistory.contains(where: { $0.audioAsset?.id == rec.audioAsset.id }) {
                if let idx = transcriptionHistory.firstIndex(where: { $0.audioAsset?.id == rec.audioAsset.id }) {
                    if var asset = transcriptionHistory[idx].audioAsset {
                        if !asset.isPendingProtected {
                            asset.isPendingProtected = true
                            var item = transcriptionHistory[idx]
                            item.audioAsset = asset
                            transcriptionHistory[idx] = item
                        }
                    }
                }
                continue
            }
            let failedAttempt = TranscriptionAttempt(
                id: rec.job.id,
                providerID: rec.job.providerID,
                modelName: rec.job.modelName,
                languageCode: rec.job.languageCode,
                providerOptions: rec.job.providerOptions,
                applyTextProcessing: rec.job.applyTextProcessing,
                rawText: nil,
                processedText: nil,
                authoritativeText: nil,
                status: .failed,
                failureReason: rec.failureReason ?? "Pending retry",
                createdAt: rec.job.createdAt,
                durationMs: nil
            )
            let item = HistoryItem(id: UUID(), audioAsset: rec.audioAsset, attempts: [failedAttempt], authoritativeAttemptID: nil, createdAt: rec.audioAsset.createdAt)
            transcriptionHistory.insert(item, at: 0)
            restored += 1
        }
        if restored > 0 {
            saveHistoryToDisk()
        }
        if !records.isEmpty {
            appendLog("Restored \(records.count) pending job(s) from previous session.", level: .info)
        }
    }

    static var disablePathMonitorForTesting = false

    func startPathMonitoring() {
        if Self.disablePathMonitorForTesting { return }
        if pathMonitor != nil { return }
        let monitor = NWPathMonitor()
        let queue = DispatchQueue(label: "com.webdivs.TonoTap.pathMonitor")
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor [weak self] in
                await self?.retryCoordinator?.handleConnectivityRestored()
            }
        }
        monitor.start(queue: queue)
        pathMonitor = monitor
    }

    func stopPathMonitoring() {
        pathMonitor?.cancel()
        pathMonitor = nil
    }
}
