import Combine
import Foundation
import SwiftUI

// Dictation pipeline lifecycle, transcription persistence and A/B comparison.
extension AppState {
    // MARK: - Transcription persistence & A/B comparison

    /// Writes the audio to Recordings/ and appends a history entry. Audio-save
    /// failure never marks the (already pasted) transcription as failed.
    private func persistTranscription(
        text: String, rawText: String?, audioData: Data,
        providerID: String, modelName: String,
        duration: TimeInterval
    ) {
        Task { @MainActor in
            let asset: AudioAsset?
            do {
                let saved = try audioStore.saveWAVData(audioData, originalFileName: nil, source: .microphone)
                asset = AudioAsset(
                    id: saved.id,
                    source: saved.source,
                    internalFileName: saved.internalFileName,
                    originalFileName: saved.originalFileName,
                    durationSeconds: duration,
                    byteSize: audioData.count,
                    createdAt: saved.createdAt,
                    expiresAt: nil,
                    isPendingProtected: false
                )
                self.appendLog("Audio saved to internal storage: \(saved.internalFileName)", level: .ok)
            } catch {
                self.appendLog("Failed to save audio recording: \(error.localizedDescription)", level: .warn)
                asset = nil
            }
            let attempt = TranscriptionAttempt(
                id: UUID(),
                providerID: providerID,
                modelName: modelName,
                languageCode: self.settings.activeLanguage,
                providerOptions: [:],
                applyTextProcessing: rawText != nil,
                rawText: rawText,
                processedText: rawText != nil ? text : nil,
                authoritativeText: text,
                status: .success,
                failureReason: nil,
                createdAt: Date(),
                durationMs: Int(duration * 1000)
            )
            let item = HistoryItem(
                id: UUID(),
                audioAsset: asset,
                attempts: [attempt],
                authoritativeAttemptID: attempt.id,
                createdAt: Date()
            )
            self.appendHistory(item)
        }
    }

    /// Shows the A/B chooser; the picked transcript goes through the LLM pass
    /// (if enabled), is pasted, counted in the win stats, and saved to history.
    private func presentComparison(_ payload: DictationPipeline.ComparisonPayload) {
        comparisonManager.show(
            payload: payload,
            onChoose: { [weak self] candidate in
                self?.finalizeComparisonChoice(candidate, payload: payload)
            },
            onDismiss: { [weak self] in
                self?.appendLog("A/B: chooser dismissed, nothing pasted.", level: .info)
            }
        )
    }

    private func finalizeComparisonChoice(
        _ candidate: DictationPipeline.ComparisonPayload.Candidate,
        payload: DictationPipeline.ComparisonPayload
    ) {
        settings.abWins[candidate.providerID, default: 0] += 1
        appendLog("A/B: picked \(candidate.providerName). Wins: \(abWinsSummary)", level: .ok)
        saveSettings()  // config key unchanged → no pipeline restart

        let modelName =
            candidate.providerID == settings.activeProviderID
            ? settings.activeModel
            : ProviderRegistry.shared.descriptor(for: candidate.providerID).defaultModel

        Task { @MainActor in
            var finalText = candidate.text
            var rawText: String? = nil
            if settings.postProcessing.mode != .off {
                do {
                    if let processed = try await OutputProcessor.applyLLMIfEnabled(finalText, settings: settings) {
                        rawText = finalText
                        finalText = processed
                    }
                } catch {
                    appendLog("Post-processing failed: pasting raw transcript. \(error.localizedDescription)", level: .warn)
                }
            }

            ClipboardService.setText(finalText)
            try? await Task.sleep(for: .milliseconds(50))
            if settings.afterTranscription == .pasteViaCmdV {
                PasteService.pasteViaCmdV()
            }
            if settings.playSoundFeedback { SoundService.shared.play(.transcriptionSuccess) }
            persistTranscription(
                text: finalText, rawText: rawText, audioData: payload.wavData,
                providerID: candidate.providerID, modelName: modelName,
                duration: payload.recordSeconds
            )
        }
    }

    /// "Scribe 5 · Groq 2": providers the user picked in the A/B chooser.
    var abWinsSummary: String {
        guard !settings.abWins.isEmpty else { return L10n.t("No picks yet", "لا اختيارات بعد") }
        return settings.abWins
            .sorted { $0.value > $1.value }
            .map { "\(ProviderRegistry.shared.descriptor(for: $0.key).displayName) \($0.value)" }
            .joined(separator: " · ")
    }

    // MARK: - Pipeline Management

    /// Applies the effective conditioning prompt to Whisper-based transcribers.
    /// Centralized so every path (start, cache reuse, retry) gets the same prompt;
    /// the cached Groq struct copy predates prompt injection and must be refreshed.
    func withEffectivePrompt(_ transcriber: any TranscriptionProvider) -> any TranscriptionProvider {
        if var groqTranscriber = transcriber as? GroqTranscriber {
            groqTranscriber.initialPrompt = settings.effectivePrompt(
                userPrompt: settings.groq.initialPrompt,
                language: settings.groq.language
            )
            return groqTranscriber
        }
        if var openAITranscriber = transcriber as? OpenAITranscriber {
            openAITranscriber.initialPrompt = settings.effectivePrompt(
                userPrompt: settings.openAI.initialPrompt,
                language: settings.openAI.language
            )
            return openAITranscriber
        }
        if let whisperTranscriber = transcriber as? WhisperKitTranscriber {
            whisperTranscriber.initialPrompt = settings.effectivePrompt(
                userPrompt: settings.localWhisper.initialPrompt,
                language: settings.localWhisper.language
            )
        }
        return transcriber
    }

    func toggleDictation(enabled: Bool) {
        if enabled {
            guard PermissionService.isAccessibilityGranted else {
                lastError = "Accessibility permission required. Enable in System Settings → Privacy & Security → Accessibility."
                appendLog("Accessibility permission missing. Dictation disabled.", level: .error)
                revertListeningToggle()
                PermissionService.requestAccessibility()
                return
            }
            appendLog("Dictation enabled. Starting pipeline…")
            // The Dictate button may have left a pipeline without shortcuts.
            if pipelineState.isBusy {
                pendingPipelineRestart = true
                return
            }
            pipeline?.stop()
            startPipeline()
        } else {
            appendLog("Dictation disabled.")
            pipeline?.stop()
            pipeline = nil
            pipelineCancellables.removeAll()
            cachedTranscriber = nil
            cachedTranscriberKey = ""
            overlayManager.hide()
            audioLevel = 0
        }
    }

    /// Replaces the pipeline with one built from the current settings. With
    /// shortcut listening off the pipeline is dropped instead, and the Dictate
    /// button builds a new one on its next press.
    func rebuildPipeline() {
        pipeline?.stop()
        if isDictationEnabled {
            startPipeline()
        } else {
            pipeline = nil
            pipelineCancellables.removeAll()
            pendingPipelineRestart = false
        }
    }

    /// Call after an API key is saved or removed. A transcriber keeps the key
    /// it was built with, so the cached one and the running pipeline are
    /// rebuilt. A recording in progress finishes first.
    func apiKeyChanged(forProvider providerID: String) {
        // The cache can hold a provider that is no longer the active one.
        if cachedTranscriber?.providerID == providerID {
            cachedTranscriber = nil
            cachedTranscriberKey = ""
        }
        let isActive = providerID == settings.activeProviderID
        let isComparison = settings.abCompareEnabled && providerID == settings.abSecondProviderID
        guard isActive || isComparison else { return }
        if pipelineState.isBusy {
            pendingPipelineRestart = true
        } else if pipeline != nil {
            rebuildPipeline()
        }
    }

    /// Turns the Listen for Shortcut toggle back off after a failed start,
    /// without running `toggleDictation`. `@Published` publishes in willSet:
    /// when this runs inside the toggle's own sink, the assignment that is
    /// still in progress would overwrite it, so it is applied again on the
    /// next main-loop turn.
    func revertListeningToggle() {
        suppressToggle = true
        isDictationEnabled = false
        suppressToggle = false
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isDictationEnabled, self.pipeline == nil else { return }
            self.suppressToggle = true
            self.isDictationEnabled = false
            self.suppressToggle = false
        }
    }

    /// - Parameter registerHotkeys: false builds a pipeline for the Dictate
    ///   button only, with no keyboard event tap (shortcut listening is off).
    func startPipeline(registerHotkeys: Bool = true) {
        let descriptor = ProviderRegistry.shared.descriptor(for: settings.activeProviderID)

        // Build a cache key so we only recreate the transcriber when provider/model changes.
        // This keeps the WhisperKit pipeline alive across hotkey/mode/settings saves.
        let transcriberKey = settings.activeTranscriberCacheKey

        var transcriber: any TranscriptionProvider
        if let cached = cachedTranscriber, cachedTranscriberKey == transcriberKey {
            appendLog("Provider: \(descriptor.displayName) (reusing loaded model). Hotkey: \(settings.hotkey), Mode: \(settings.hotkeyMode.displayName)")
            transcriber = cached
        } else {
            if descriptor.id == "local-whisper" {
                appendLog("Local Whisper: loading model '\(settings.localWhisper.selectedModelID)'…")
            }

            guard let fresh = ProviderRegistry.shared.makeTranscriber(for: descriptor, settings: settings) else {
                if descriptor.id == "local-whisper" {
                    lastError = "No model downloaded for Local Whisper. Open Settings → Providers to download one."
                    appendLog("Local Whisper: model '\(settings.localWhisper.selectedModelID)' not found on disk.", level: .error)
                } else {
                    lastError = "No API key configured for \(descriptor.displayName). Set it in Settings → Providers."
                    appendLog("No API key for provider: \(descriptor.displayName)", level: .error)
                }
                // Do not keep a stopped pipeline that still holds the previous
                // provider or key: the Dictate button would record with it.
                pipeline = nil
                pipelineCancellables.removeAll()
                revertListeningToggle()
                return
            }

            cachedTranscriber = fresh
            cachedTranscriberKey = transcriberKey
            appendLog("Provider: \(descriptor.displayName). Hotkey: \(settings.hotkey), Mode: \(settings.hotkeyMode.displayName)")
            transcriber = fresh
        }

        // Set the effective prompt (user's custom prompt, or a built-in Arabic
        // default when dictating Arabic) so Whisper is primed toward correct
        // Arabic spelling/punctuation instead of transcribing "cold".
        transcriber = withEffectivePrompt(transcriber)

        // Preload local Whisper model in background so it's warm before first use.
        // Recording is blocked (via isLocalModelLoading) until this finishes.
        if let whisperTranscriber = transcriber as? WhisperKitTranscriber {
            isLocalModelLoading = true
            Task { [weak self] in
                defer { self?.isLocalModelLoading = false }
                do {
                    try await whisperTranscriber.preload()
                    self?.appendLog("Local Whisper model loaded and ready.", level: .ok)
                } catch {
                    self?.appendLog("Model preload failed: \(error.localizedDescription)", level: .error)
                }
            }
        }

        let newPipeline = DictationPipeline(transcriber: transcriber)
        newPipeline.updateSettings(settings)
        let engine = makeJobEngine(for: newPipeline)
        transcriptionJobEngine = engine
        newPipeline.setJobEngine(engine)
        newPipeline.onCreatePendingMicItem = { [weak self] wavData, duration, jobID, providerID, modelName, languageCode, providerOptions, applyTextProcessing in
            guard let self else { return UUID() }
            return self.createPendingMicHistoryItem(wavData: wavData, duration: duration, jobID: jobID, providerID: providerID, modelName: modelName, languageCode: languageCode, providerOptions: providerOptions, applyTextProcessing: applyTextProcessing)
        }

        lastError = nil

        newPipeline.onLog = { [weak self] message, level in
            self?.appendLog(message, level: level)
        }

        newPipeline.onError = { [weak self] message in
            self?.lastError = message
            self?.appendLog(message, level: .error)
        }

        newPipeline.onAudioLevel = { [weak self] level in
            self?.audioLevelSubject.send(level)
        }

        newPipeline.onVoiceProfile = { [weak self] profile in
            self?.lastVoiceProfile = profile
            self?.appendLog("Inworld Voice Profile updated.", level: .ok)
        }

        newPipeline.onTranscription = { [weak self] text in
            guard self != nil else { return }
            // Legacy callback, still used for simple history items or UI updates
        }

        newPipeline.onTranscriptionWithAudio = { [weak self] text, rawText, audioData, recordDuration in
            guard let self else { return }
            self.persistTranscription(
                text: text, rawText: rawText, audioData: audioData,
                providerID: self.settings.activeProviderID,
                modelName: self.settings.activeModel,
                duration: recordDuration
            )
        }

        newPipeline.onComparisonReady = { [weak self] payload in
            self?.presentComparison(payload)
        }

        // Wire up subscriptions before start() so no state changes are missed
        var pipelineCancellables = Set<AnyCancellable>()

        newPipeline.$isMicMutedWarning
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isWarning in
                self?.overlayManager.updateMicWarning(isWarning)
            }
            .store(in: &pipelineCancellables)

        newPipeline.$lastLatency
            .compactMap { $0 }
            .sink { [weak self] latency in
                self?.lastLatency = latency
            }
            .store(in: &pipelineCancellables)

        newPipeline.$livePreview
            .receive(on: DispatchQueue.main)
            .sink { [weak self] preview in
                self?.overlayManager.updateLivePreview(preview)
            }
            .store(in: &pipelineCancellables)

        // Overlay content follows the fine-grained phase; the success flash
        // lingers ~1.1s before fading so the user gets visual closure.
        newPipeline.$overlayPhase
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in
                guard let self else { return }
                self.overlayHideTask?.cancel()
                self.overlayHideTask = nil

                guard self.settings.showRecordingOverlay, let phase else {
                    self.overlayManager.hide()
                    return
                }

                if phase == .recording {
                    // Show the session's actual language: a secondary-hotkey
                    // recording may override the provider default.
                    let sessionLang = self.pipeline?.currentSessionLanguage ?? self.settings.activeLanguage
                    self.overlayManager.updateLanguage(AppSettings.languageDisplay(sessionLang))
                }
                self.overlayManager.update(phase: phase)

                // Success flashes briefly; a failure stays long enough to read.
                let lingerMilliseconds: Int? =
                    switch phase {
                    case .success: 1100
                    case .failed: 4000
                    default: nil
                    }
                if let lingerMilliseconds {
                    self.overlayHideTask = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(lingerMilliseconds))
                        guard !Task.isCancelled else { return }
                        self?.overlayManager.hide()
                    }
                }
            }
            .store(in: &pipelineCancellables)

        newPipeline.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self else { return }
                switch state {
                case .recording, .processing:
                    break
                case .idle, .error:
                    // Delivered a main-loop turn after the change: a new
                    // recording may already be running. Never act on a stale one.
                    guard !self.pipelineState.isBusy else { return }
                    self.audioLevel = 0
                    // Apply a restart that was deferred because dictation was active.
                    if self.pendingPipelineRestart {
                        self.pendingPipelineRestart = false
                        self.appendLog("Applying deferred settings change.", level: .info)
                        self.rebuildPipeline()
                    }
                }
            }
            .store(in: &pipelineCancellables)

        newPipeline.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        .store(in: &pipelineCancellables)

        // A/B comparison: build the second transcriber when the mode is on and
        // the comparison target differs from the active provider.
        if settings.abCompareEnabled, settings.abSecondProviderID != settings.activeProviderID {
            let secondDescriptor = ProviderRegistry.shared.descriptor(for: settings.abSecondProviderID)
            if let second = ProviderRegistry.shared.makeTranscriber(for: secondDescriptor, settings: settings) {
                newPipeline.updateSecondaryTranscriber(
                    withEffectivePrompt(second),
                    providerID: secondDescriptor.id,
                    model: settings.model(forProvider: secondDescriptor.id),
                    language: settings.language(forProvider: secondDescriptor.id)
                )
                appendLog("A/B comparison on: \(descriptor.displayName) vs \(secondDescriptor.displayName).", level: .info)
            } else {
                appendLog("A/B: \(secondDescriptor.displayName) isn't configured, comparison disabled.", level: .warn)
            }
        }

        self.pipeline = newPipeline
        self.pipelineCancellables = pipelineCancellables
        self.lastPipelineConfigKey = pipelineConfigKey
        self.pendingPipelineRestart = false

        var bindings: [DictationPipeline.HotkeyBindingConfig] =
            registerHotkeys ? [.init(id: "primary", hotkey: settings.hotkey, languageOverride: nil)] : []
        let secondCombo = settings.secondaryHotkey.trimmingCharacters(in: .whitespaces)
        if registerHotkeys, !secondCombo.isEmpty {
            bindings.append(
                .init(
                    id: "secondary", hotkey: secondCombo,
                    languageOverride: settings.secondaryHotkeyLanguage))
        }

        newPipeline.start(
            bindings: bindings,
            mode: settings.hotkeyMode,
            model: settings.activeModel,
            language: settings.activeLanguage
        )
    }
}
