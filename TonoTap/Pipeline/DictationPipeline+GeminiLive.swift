import Foundation

// Gemini Live microphone streaming: session setup, interim preview and the
// one-shot fallback to the recorded-audio model.
extension DictationPipeline {
    /// Only transport/session failures get one unary retry. Credentials,
    /// validation and intentional cancellation should surface honestly rather
    /// than consuming a second request with the same bad configuration.
    nonisolated static func canFallbackFromLive(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        if let error = error as? TranscriptionError {
            switch error {
            case .networkError: return true
            case .serverError(let code, _): return code == 408 || code == 429 || code >= 500
            case .missingAPIKey, .invalidResponse: return false
            }
        }
        if let url = error as? URLError {
            return url.code != .cancelled && url.code != .userAuthenticationRequired
        }
        return false
    }

    var shouldUseGeminiLive: Bool {
        currentModel == GeminiLiveSession.modelID && secondaryTranscriber == nil && settings.gemini.microphoneModel == .live && !settings.gemini.enableDiarization && !settings.gemini.enableTimestamps && transcriber is GeminiTranscriber
    }

    /// Starts the socket independently of the recorder. PCM arrives after the
    /// microphone starts and is buffered by the transport until setup completes.
    func configureLiveSessionIfNeeded() {
        liveSession?.cancel()
        liveSession = nil
        liveRecordingID = nil
        livePreview = ""
        recorder.onPCMChunk = nil
        guard shouldUseGeminiLive, let gemini = transcriber as? GeminiTranscriber else { return }
        let recordingID = UUID()
        let language = Self.adaptLanguage(currentSessionLanguage, forProvider: gemini.providerID)
        let session = gemini.makeLiveSession(language: language) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleLiveEvent(event, recordingID: recordingID)
            }
        }
        liveRecordingID = recordingID
        liveSession = session
        recorder.onPCMChunk = { [weak session] pcm in session?.enqueuePCM(pcm) }
        session.start()
    }

    private func handleLiveEvent(_ event: GeminiLiveSession.Event, recordingID: UUID) {
        guard liveRecordingID == recordingID else { return }
        switch event {
        case .ready:
            onLog?("Gemini Live connected.", .ok)
        case .interim(let text):
            // Bound the preview so a pathological server message cannot churn
            // the floating UI. Finals remain the only authoritative text.
            livePreview = String(text.suffix(240))
        case .final:
            livePreview = ""
        case .failed(let message):
            onLog?("Gemini Live unavailable; the recording will use its safe fallback if eligible. \(message)", .warn)
        }
    }

    /// Finishes the Live session when one ran. A transport failure falls back
    /// once to the recorded-audio model; any other failure is recorded as-is.
    func runJobWithLiveFallback(
        _ job: TranscriptionJob, run: TranscriptionRun,
        engine: TranscriptionJobEngine
    ) async throws -> JobResult {
        guard run.usesGeminiLive, let session = run.liveSession else {
            return await engine.run(job: job, audioData: run.wavData)
        }
        do {
            let text = try await session.finishAndWait()
            let result = TranscriptionResult(
                text: text, language: run.adaptedLanguage, duration: nil,
                provider: run.transcriber.displayName)
            return await engine.complete(job: job, audioData: run.wavData, result: result)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard Self.canFallbackFromLive(error) else {
                return await engine.fail(job: job, audioData: run.wavData, error: error)
            }
            onLog?("Gemini Live did not complete; falling back once to Gemini recorded-audio transcription.", .warn)
            let fallback = TranscriptionJob(
                id: job.id, audioAssetID: job.audioAssetID, providerID: run.transcriber.providerID,
                modelName: GeminiMicrophoneModel.recordedModelID, languageCode: run.adaptedLanguage,
                providerOptions: run.micOptions, applyTextProcessing: run.applyTextProcessing,
                createdAt: job.createdAt, status: .queued
            )
            return await engine.run(job: fallback, audioData: run.wavData)
        }
    }
}
