import Foundation

/// Everything one transcription needs, captured when recording stops so a
/// settings change mid-request cannot alter the in-flight run.
struct TranscriptionRun {
    let wavData: Data
    let recordDuration: TimeInterval
    let transcriber: any TranscriptionProvider
    let model: String
    let language: String
    let settings: AppSettings
    let liveSession: GeminiLiveSession?

    var adaptedLanguage: String {
        DictationPipeline.adaptLanguage(language, forProvider: transcriber.providerID)
    }

    var micOptions: [String: String] {
        DictationPipeline.micProviderOptions(
            for: transcriber.providerID, adaptedLanguage: adaptedLanguage,
            geminiSettings: settings.gemini)
    }

    var applyTextProcessing: Bool { settings.hasTextProcessing }

    var usesGeminiLive: Bool {
        liveSession != nil && model == GeminiLiveSession.modelID && transcriber is GeminiTranscriber
    }
}

/// A job-engine attempt failed. The recording is already in History as a
/// failed attempt, so the user can retry it there.
struct JobAttemptFailed: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

// Transcription after recording stops: the job-engine path (single provider,
// incl. Gemini Live) and the direct path (A/B comparison, or no engine).
extension DictationPipeline {
    /// Creates the pending History item up front so the recording survives a
    /// crash or failure mid-request.
    func makePendingMicJob(_ run: TranscriptionRun) -> TranscriptionJob {
        let jobID = UUID()
        let providerID = run.transcriber.providerID
        let assetID =
            onCreatePendingMicItem?(
                run.wavData, run.recordDuration, jobID, providerID, run.model,
                run.adaptedLanguage, run.micOptions, run.applyTextProcessing
            ) ?? UUID()
        return TranscriptionJob(
            id: jobID, audioAssetID: assetID, providerID: providerID,
            modelName: run.model, languageCode: run.adaptedLanguage, providerOptions: run.micOptions,
            applyTextProcessing: run.applyTextProcessing, createdAt: Date(), status: .queued
        )
    }

    // MARK: - Job engine path

    func runJobTranscription(
        _ run: TranscriptionRun, precreatedJob: TranscriptionJob?,
        engine: TranscriptionJobEngine
    ) async throws {
        let job = precreatedJob ?? makePendingMicJob(run)
        let jobResult = try await runJobWithLiveFallback(job, run: run, engine: engine)
        if jobResult.attempt.status == .failed {
            throw JobAttemptFailed(reason: jobResult.attempt.failureReason ?? "Transcription failed")
        }
        if jobResult.attempt.status == .cancelled {
            throw CancellationError()
        }
        stopwatch.mark("transcribe_stop")
        onLog?("Transcription done in \(transcribeMilliseconds) ms: \"\(jobResult.authoritativeText)\"", .ok)
        guard !Task.isCancelled else { return }

        let recordSeconds = stopwatch.delta("record_start", "record_stop") ?? 0
        // The pipeline went idle before the result landed (a delayed result):
        // the engine already saved it to History, so skip the paste.
        if case .idle = state {
            transcriptionTask = nil
            overlayPhase = .success(stopwatch.delta("transcribe_start", "transcribe_stop") ?? 0)
            lastLatency = Latency(
                recordSeconds: recordSeconds,
                transcribeSeconds: stopwatch.delta("transcribe_start", "transcribe_stop") ?? 0,
                pasteSeconds: 0,
                totalSeconds: stopwatch.delta("record_start", "transcribe_stop") ?? 0
            )
            return
        }

        guard await copyAndPaste(jobResult.authoritativeText, isDelayed: false),
            !Task.isCancelled
        else { return }
        finishPasted(recordSeconds: recordSeconds)
        onTranscription?(jobResult.authoritativeText)
        state = .idle
    }

    // MARK: - Direct path (A/B comparison or no engine)

    func runDirectTranscription(
        _ run: TranscriptionRun,
        secondary: (provider: any TranscriptionProvider, id: String, model: String, language: String)?,
        secondaryLanguage: String
    ) async throws {
        let transcriber = run.transcriber
        let wavData = run.wavData
        // A/B comparison: run both providers on the same audio concurrently.
        // Either failing degrades gracefully to single-provider flow.
        var secondaryOutcome: Result<TranscriptionResult, Error>?
        let result: TranscriptionResult
        if let secondary {
            async let secondTry: Result<TranscriptionResult, Error> = {
                do {
                    return .success(
                        try await secondary.provider.transcribe(
                            audioData: wavData, model: secondary.model, language: secondaryLanguage))
                } catch {
                    return .failure(error)
                }
            }()
            result = try await transcriber.transcribe(audioData: wavData, model: run.model, language: run.language)
            secondaryOutcome = await secondTry
        } else {
            result = try await transcriber.transcribe(audioData: wavData, model: run.model, language: run.language)
        }

        stopwatch.mark("transcribe_stop")
        let transcribeMs = transcribeMilliseconds
        onLog?("Transcription done in \(transcribeMs) ms: \"\(result.text)\"", .ok)
        logConfidence(result.avgLogprob)
        guard !Task.isCancelled else { return }

        let recordSeconds = stopwatch.delta("record_start", "record_stop") ?? 0

        // Hand off to the A/B chooser when both transcripts arrived:
        // pasting and history are the chooser's job in that case.
        if let secondary, let outcome = secondaryOutcome {
            switch outcome {
            case .success(let secondResult):
                let payload = ComparisonPayload(
                    primary: .init(
                        providerID: transcriber.providerID,
                        providerName: transcriber.displayName,
                        text: OutputProcessor.applyReplacements(result.text, settings: run.settings),
                        transcribeMs: transcribeMs,
                        avgLogprob: result.avgLogprob
                    ),
                    secondary: .init(
                        providerID: secondary.id,
                        providerName: secondary.provider.displayName,
                        text: OutputProcessor.applyReplacements(secondResult.text, settings: run.settings),
                        transcribeMs: transcribeMs,
                        avgLogprob: secondResult.avgLogprob
                    ),
                    wavData: wavData,
                    recordSeconds: recordSeconds
                )
                guard !Task.isCancelled else { return }
                transcriptionTask = nil
                onLog?("A/B: both transcripts ready, pick one in the chooser.", .info)
                state = .idle
                overlayPhase = nil  // the chooser panel takes over
                onComparisonReady?(payload)
                return
            case .failure(let error):
                onLog?("A/B: \(secondary.id) failed (\(error.localizedDescription)), continuing with \(transcriber.displayName).", .warn)
            }
        }

        let finalText = await postProcess(result.text, settings: run.settings)
        let rawText: String? = finalText == result.text ? nil : result.text
        guard !Task.isCancelled else { return }

        guard await copyAndPaste(finalText, isDelayed: false),
            !Task.isCancelled
        else { return }
        finishPasted(recordSeconds: recordSeconds)
        onTranscription?(finalText)
        onTranscriptionWithAudio?(finalText, rawText, wavData, recordSeconds)
        if let voiceProfile = result.voiceProfile {
            onVoiceProfile?(voiceProfile)
        }
        state = .idle
    }

    // MARK: - Shared steps

    private var transcribeMilliseconds: Int {
        Int((stopwatch.delta("transcribe_start", "transcribe_stop") ?? 0) * 1000)
    }

    /// Always surface model confidence so a wrong word can be traced to shaky
    /// audio rather than a bug. avg_logprob nearer 0 is confident; exp() maps it
    /// to an approximate 0-100% per-token score. Below ~-0.7 it is a warning.
    private func logConfidence(_ avgLogprob: Double?) {
        guard let lp = avgLogprob else { return }
        let pct = Int((exp(lp) * 100).rounded())
        if lp < -0.7 {
            onLog?(String(format: "Confidence: %d%% (avg_logprob %.2f), low. Try speaking closer to the mic, reducing noise, or setting a custom prompt.", pct, lp), .warn)
        } else {
            onLog?(String(format: "Confidence: %d%% (avg_logprob %.2f)", pct, lp), .info)
        }
    }

    /// Dictionary replacements, then the optional LLM pass. LLM failure must
    /// never block pasting: fall back to the replaced raw text.
    private func postProcess(_ text: String, settings snapshot: AppSettings) async -> String {
        let replaced = OutputProcessor.applyReplacements(text, settings: snapshot)
        guard snapshot.postProcessing.mode != .off else { return replaced }
        overlayPhase = .postProcessing(snapshot.postProcessing.mode.badge ?? "")
        onLog?("Post-processing (\(snapshot.postProcessing.mode.rawValue))…", .info)
        stopwatch.mark("post_start")
        do {
            let processed = try await OutputProcessor.applyLLMIfEnabled(replaced, settings: snapshot)
            stopwatch.mark("post_stop")
            let postMs = Int((stopwatch.delta("post_start", "post_stop") ?? 0) * 1000)
            onLog?("Post-processing done in \(postMs) ms.", .ok)
            return processed ?? replaced
        } catch {
            onLog?("Post-processing failed: pasting raw transcript. \(error.localizedDescription)", .warn)
            return replaced
        }
    }

    /// Copies, then pastes when the user's setting allows. Returns false when
    /// the task was cancelled before pasting.
    private func copyAndPaste(_ text: String, isDelayed: Bool) async -> Bool {
        stopwatch.mark("paste_start")
        ClipboardService.setText(text)
        // Brief delay so the clipboard is committed before paste simulation.
        try? await Task.sleep(for: .milliseconds(50))
        guard !Task.isCancelled else { return false }
        if Self.shouldPaste(isDelayed: isDelayed, afterTranscription: settings.afterTranscription) {
            PasteService.pasteViaCmdV()
        }
        stopwatch.mark("paste_stop")
        return true
    }

    /// Success flash, sound and latency. Latency is published BEFORE the
    /// caller's callbacks so consumers never read the previous run's values.
    private func finishPasted(recordSeconds: TimeInterval) {
        transcriptionTask = nil
        let totalSeconds = stopwatch.delta("record_start", "paste_stop") ?? 0
        let totalMs = Int(totalSeconds * 1000)
        overlayPhase = .success(Double(totalMs) / 1000)
        onLog?("Text pasted. Total time: \(totalMs) ms.", .ok)
        if playSoundFeedback { SoundService.shared.play(.transcriptionSuccess) }
        lastLatency = Latency(
            recordSeconds: recordSeconds,
            transcribeSeconds: stopwatch.delta("transcribe_start", "transcribe_stop") ?? 0,
            pasteSeconds: stopwatch.delta("paste_start", "paste_stop") ?? 0,
            totalSeconds: totalSeconds
        )
    }
}

// MARK: - Overlay failure text

extension DictationPipeline {
    /// One short line for the recording overlay. The full error goes to the log.
    nonisolated static func overlayFailureMessage(for error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return L10n.t("Couldn’t transcribe: you’re offline", "تعذّر التفريغ: لا يوجد اتصال")
            case .timedOut:
                return L10n.t("Couldn’t transcribe: the provider timed out", "تعذّر التفريغ: انتهت مهلة المزوّد")
            default:
                break
            }
        }
        if let error = error as? TranscriptionError {
            switch error {
            case .missingAPIKey:
                return L10n.t("Add an API key in Providers", "أضف مفتاح API في المزوّدين")
            case .serverError(let code, _) where code == 401 || code == 403:
                return L10n.t("The provider rejected your API key", "رفض المزوّد مفتاح API")
            case .serverError(let code, _) where code == 429:
                return L10n.t("Rate limited: try again shortly", "تجاوزت الحد: حاول بعد قليل")
            case .networkError:
                return L10n.t("Couldn’t reach the provider", "تعذّر الوصول إلى المزوّد")
            default:
                break
            }
        }
        if error is JobAttemptFailed {
            return L10n.t("Couldn’t transcribe: retry it from History", "تعذّر التفريغ: أعد المحاولة من السجلّ")
        }
        return L10n.t("Couldn’t transcribe: see the Activity Log", "تعذّر التفريغ: راجع سجلّ النشاط")
    }
}
