import Foundation

@MainActor
final class TranscriptionJobEngine {

    private let transcriberFactory: @MainActor @Sendable (String, [String: String]) -> (any TranscriptionProvider)?
    private let textProcessor: @MainActor @Sendable (String, Bool) async throws -> String?
    private let onPersist: @MainActor @Sendable (TranscriptionJob, TranscriptionAttempt) -> Void
    private let clipboardWriter: @MainActor @Sendable (String) -> Void
    private let notifier: @MainActor @Sendable (String) -> Void
    private let isDelayed: @MainActor @Sendable () -> Bool
    private let durationEstimator: @Sendable (Data) -> TimeInterval
    private let onLog: @MainActor @Sendable (String, LogEntry.Level) -> Void
    private var cancelledJobs: Set<UUID> = []

    init(
        transcriberFactory: @MainActor @Sendable @escaping (String, [String: String]) -> (any TranscriptionProvider)? = { _, _ in nil },
        textProcessor: @MainActor @Sendable @escaping (String, Bool) async throws -> String? = { _, _ in nil },
        onPersist: @MainActor @Sendable @escaping (TranscriptionJob, TranscriptionAttempt) -> Void = { _, _ in },
        clipboardWriter: @MainActor @Sendable @escaping (String) -> Void = { text in ClipboardService.setText(text) },
        notifier: @MainActor @Sendable @escaping (String) -> Void = { _ in },
        isDelayed: @MainActor @Sendable @escaping () -> Bool = { false },
        durationEstimator: @Sendable @escaping (Data) -> TimeInterval = { data in TranscriptionJobEngine.defaultDurationEstimator(data: data) },
        onLog: @MainActor @Sendable @escaping (String, LogEntry.Level) -> Void = { _, _ in }
    ) {
        self.transcriberFactory = transcriberFactory
        self.textProcessor = textProcessor
        self.onPersist = onPersist
        self.clipboardWriter = clipboardWriter
        self.notifier = notifier
        self.isDelayed = isDelayed
        self.durationEstimator = durationEstimator
        self.onLog = onLog
    }

    nonisolated static func defaultDurationEstimator(data: Data) -> TimeInterval {
        guard data.count >= 44,
            data.prefix(4).elementsEqual(Data("RIFF".utf8)),
            data[8..<12].elementsEqual(Data("WAVE".utf8))
        else {
            let pcmBytes = max(0, data.count - 44)
            return Double(pcmBytes) / Double(16000 * 2)
        }
        func readU32LE(_ offset: Int) -> UInt32? {
            guard offset + 4 <= data.count else { return nil }
            return UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8) | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
        }
        func readU16LE(_ offset: Int) -> UInt16? {
            guard offset + 2 <= data.count else { return nil }
            return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
        }
        guard let sampleRate = readU32LE(24),
            let channels = readU16LE(22),
            let bitsPerSample = readU16LE(34),
            let dataSize = readU32LE(40),
            sampleRate > 0, channels > 0, bitsPerSample > 0
        else {
            let pcmBytes = max(0, data.count - 44)
            return Double(pcmBytes) / Double(16000 * 2)
        }
        let bytesPerSecond = Double(sampleRate) * Double(channels) * Double(bitsPerSample) / 8.0
        guard bytesPerSecond > 0 else {
            let pcmBytes = max(0, data.count - 44)
            return Double(pcmBytes) / Double(16000 * 2)
        }
        return Double(dataSize) / bytesPerSecond
    }

    var pendingCancelledCountForTesting: Int { cancelledJobs.count }

    func validate(job: TranscriptionJob, audioDuration: TimeInterval) -> ValidationResult {
        let descriptor = ProviderRegistry.shared.descriptor(for: job.providerID)
        return descriptor.validate(requestSeconds: audioDuration, options: job.providerOptions)
    }

    func cancel(jobID: UUID) {
        cancelledJobs.insert(jobID)
    }

    func run(job: TranscriptionJob, audioData: Data) async -> JobResult {
        defer { cancelledJobs.remove(job.id) }
        if cancelledJobs.contains(job.id) {
            let attempt = makeCancelledAttempt(for: job, duration: durationEstimator(audioData))
            onPersist(job, attempt)
            return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
        }

        let duration = durationEstimator(audioData)
        let validation = validate(job: job, audioDuration: duration)
        if case .incompatible(let reason) = validation {
            let attempt = TranscriptionAttempt(
                id: UUID(),
                providerID: job.providerID,
                modelName: job.modelName,
                languageCode: job.languageCode,
                providerOptions: job.providerOptions,
                applyTextProcessing: job.applyTextProcessing,
                rawText: nil,
                processedText: nil,
                authoritativeText: nil,
                status: .failed,
                failureReason: reason,
                createdAt: Date(),
                durationMs: Int(duration * 1000),
                processingOutcome: .notRequested,
                isTransientForRetry: false
            )
            onPersist(job, attempt)
            return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
        }

        if cancelledJobs.contains(job.id) {
            let attempt = makeCancelledAttempt(for: job, duration: duration)
            onPersist(job, attempt)
            return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
        }

        guard let transcriber = transcriberFactory(job.providerID, job.providerOptions) else {
            let reason = "No API key configured for \(job.providerID) or provider unavailable."
            let attempt = TranscriptionAttempt(
                id: UUID(),
                providerID: job.providerID,
                modelName: job.modelName,
                languageCode: job.languageCode,
                providerOptions: job.providerOptions,
                applyTextProcessing: job.applyTextProcessing,
                rawText: nil,
                processedText: nil,
                authoritativeText: nil,
                status: .failed,
                failureReason: reason,
                createdAt: Date(),
                durationMs: Int(duration * 1000),
                processingOutcome: .notRequested,
                isTransientForRetry: false
            )
            onPersist(job, attempt)
            return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
        }

        if cancelledJobs.contains(job.id) {
            let attempt = makeCancelledAttempt(for: job, duration: duration)
            onPersist(job, attempt)
            return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
        }

        do {
            let result = try await transcriber.transcribe(audioData: audioData, model: job.modelName, language: job.languageCode)

            if cancelledJobs.contains(job.id) {
                let attempt = makeCancelledAttempt(for: job, duration: duration)
                onPersist(job, attempt)
                return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
            }

            let raw = result.text
            let wordTimestamps = result.wordTimestamps
            var processed: String? = nil
            var authoritative = raw
            var outcome: ProcessingOutcome = .notRequested

            if job.applyTextProcessing {
                do {
                    if let p = try await textProcessor(raw, true), p != raw {
                        processed = p
                        authoritative = p
                        outcome = .processed
                    } else {
                        processed = nil
                        authoritative = raw
                        outcome = .unchanged
                    }
                } catch {
                    onLog("Post-processing failed: using raw transcript. \(error.localizedDescription)", .warn)
                    processed = nil
                    authoritative = raw
                    outcome = .failedFallback
                }
            } else {
                processed = nil
                authoritative = raw
                outcome = .notRequested
            }

            let attempt = TranscriptionAttempt(
                id: UUID(),
                providerID: job.providerID,
                modelName: job.modelName,
                languageCode: job.languageCode,
                providerOptions: job.providerOptions,
                applyTextProcessing: job.applyTextProcessing,
                rawText: raw,
                processedText: processed,
                authoritativeText: authoritative,
                status: .success,
                failureReason: nil,
                createdAt: Date(),
                durationMs: Int(duration * 1000),
                wordTimestamps: wordTimestamps,
                speakerTurns: result.speakerTurns,
                processingOutcome: outcome
            )

            onPersist(job, attempt)

            if isDelayed() {
                clipboardWriter(authoritative)
                notifier(authoritative)
            }

            return JobResult(jobID: job.id, attempt: attempt, authoritativeText: authoritative)
        } catch is CancellationError {
            let attempt = makeCancelledAttempt(for: job, duration: duration)
            onPersist(job, attempt)
            return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
        } catch {
            let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            let isTransient = TransientErrorClassifier.isTransient(error)
            let attempt = TranscriptionAttempt(
                id: UUID(),
                providerID: job.providerID,
                modelName: job.modelName,
                languageCode: job.languageCode,
                providerOptions: job.providerOptions,
                applyTextProcessing: job.applyTextProcessing,
                rawText: nil,
                processedText: nil,
                authoritativeText: nil,
                status: .failed,
                failureReason: reason,
                createdAt: Date(),
                durationMs: Int(duration * 1000),
                processingOutcome: .notRequested,
                isTransientForRetry: isTransient
            )
            onPersist(job, attempt)
            return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
        }
    }

    /// Persists and post-processes a result that arrived through a streaming
    /// transport. This deliberately shares the same immutable-job/history path
    /// as unary providers, so Live never creates a second history item.
    func complete(job: TranscriptionJob, audioData: Data, result: TranscriptionResult) async -> JobResult {
        defer { cancelledJobs.remove(job.id) }
        let duration = durationEstimator(audioData)
        if cancelledJobs.contains(job.id) {
            let attempt = makeCancelledAttempt(for: job, duration: duration)
            onPersist(job, attempt)
            return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
        }

        let raw = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            let attempt = TranscriptionAttempt(
                providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode,
                providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing,
                rawText: nil, processedText: nil, authoritativeText: nil, status: .failed,
                failureReason: "Empty transcript from Gemini Live", durationMs: Int(duration * 1000),
                processingOutcome: .notRequested, isTransientForRetry: false
            )
            onPersist(job, attempt)
            return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
        }

        var processed: String?
        var authoritative = raw
        var outcome: ProcessingOutcome = .notRequested
        if job.applyTextProcessing {
            do {
                if let value = try await textProcessor(raw, true), value != raw {
                    processed = value
                    authoritative = value
                    outcome = .processed
                } else {
                    outcome = .unchanged
                }
            } catch {
                onLog("Post-processing failed: using raw transcript. \(error.localizedDescription)", .warn)
                outcome = .failedFallback
            }
        }
        let attempt = TranscriptionAttempt(
            providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode,
            providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing,
            rawText: raw, processedText: processed, authoritativeText: authoritative, status: .success,
            failureReason: nil, durationMs: Int(duration * 1000), wordTimestamps: nil,
            processingOutcome: outcome
        )
        onPersist(job, attempt)
        if isDelayed() {
            clipboardWriter(authoritative)
            notifier(authoritative)
        }
        return JobResult(jobID: job.id, attempt: attempt, authoritativeText: authoritative)
    }

    /// Records a streaming failure without invoking a second provider request.
    func fail(job: TranscriptionJob, audioData: Data, error: Error) async -> JobResult {
        defer { cancelledJobs.remove(job.id) }
        let duration = durationEstimator(audioData)
        let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        let attempt = TranscriptionAttempt(
            providerID: job.providerID, modelName: job.modelName, languageCode: job.languageCode,
            providerOptions: job.providerOptions, applyTextProcessing: job.applyTextProcessing,
            rawText: nil, processedText: nil, authoritativeText: nil,
            status: cancelledJobs.contains(job.id) ? .cancelled : .failed,
            failureReason: cancelledJobs.contains(job.id) ? "Cancelled" : reason,
            durationMs: Int(duration * 1000), processingOutcome: .notRequested,
            isTransientForRetry: TransientErrorClassifier.isTransient(error)
        )
        onPersist(job, attempt)
        return JobResult(jobID: job.id, attempt: attempt, authoritativeText: "")
    }

    private func makeCancelledAttempt(for job: TranscriptionJob, duration: TimeInterval) -> TranscriptionAttempt {
        TranscriptionAttempt(
            id: UUID(),
            providerID: job.providerID,
            modelName: job.modelName,
            languageCode: job.languageCode,
            providerOptions: job.providerOptions,
            applyTextProcessing: job.applyTextProcessing,
            rawText: nil,
            processedText: nil,
            authoritativeText: nil,
            status: .cancelled,
            failureReason: "Cancelled",
            createdAt: Date(),
            durationMs: Int(duration * 1000),
            processingOutcome: .notRequested
        )
    }
}
