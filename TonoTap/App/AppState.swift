import Combine
import CoreAudio
import Foundation
import Network
import ServiceManagement
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    @Published var settings: AppSettings
    @Published var isDictationEnabled = false
    @Published var lastLatency: Latency?
    @Published var lastError: String?
    @Published var showPermissions = false
    @Published private(set) var activityLog: [LogEntry] = []
    @Published var transcriptionHistory: [HistoryItem] = []
    /// Connected recording devices, kept current as devices come and go.
    @Published var inputDevices: [AudioInputDevice] = AudioInputDevices.all()
    @Published var defaultInputDeviceID: AudioDeviceID? = AudioInputDevices.defaultInputID()
    /// True while a local Whisper model is being loaded into memory.
    /// UI should block recording until this becomes false.
    @Published var isLocalModelLoading = false
    /// Current microphone RMS level (0.0-1.0) while recording.
    @Published var audioLevel: Float = 0
    /// Latest Inworld Voice Profile analytics returned with a transcription.
    @Published var lastVoiceProfile: VoiceProfile?
    @Published var transcribeFileProgress: TranscribeFileProgressState = .idle
    @Published var transcribeFileResult: String?
    @Published var transcribeFileError: String?
    @Published var lastTranscribeFileHistoryID: UUID?
    @Published var lastTranscribeFileAttemptID: UUID?
    @Published var historyActionError: String?
    @Published var inFlightHistoryItemIDs: Set<UUID> = []

    func isHistoryItemInFlight(_ id: UUID) -> Bool {
        inFlightHistoryItemIDs.contains(id)
    }

    func clearHistoryActionError() {
        historyActionError = nil
    }

    let audioLevelSubject = PassthroughSubject<Float, Never>()
    let overlayManager = RecordingOverlayManager()
    let comparisonManager = ComparisonWindowManager()
    /// Delays hiding the overlay so the success flash stays visible briefly.
    var overlayHideTask: Task<Void, Never>?

    /// Oldest entries are trimmed automatically past this cap: the log is
    /// in-memory only, so nothing accumulates on disk between launches.
    private static let maxLogEntries = 500

    func appendLog(_ message: String, level: LogEntry.Level = .info) {
        let entry = LogEntry(date: Date(), level: level, message: message)
        activityLog.append(entry)
        if activityLog.count > Self.maxLogEntries {
            activityLog.removeFirst(activityLog.count - Self.maxLogEntries)
        }
    }

    func clearLog() {
        activityLog.removeAll()
    }

    var pipeline: DictationPipeline?
    var transcriptionJobEngine: TranscriptionJobEngine?
    var transcribeFileEngine: TranscriptionJobEngine?
    var transcribeFileCoordinatorImpl: TranscribeFileCoordinator?
    var pendingSyntheticMap: [UUID: UUID] = [:]
    var retryCoordinator: RetryCoordinator?
    var pathMonitor: NWPathMonitor?
    static var pendingJobsFileOverride: URL?
    static var pendingJobsFile: URL {
        if let pendingJobsFileOverride { return pendingJobsFileOverride }
        return RetryCoordinator.defaultStorageURL
    }

    /// Cached transcriber: kept alive across pipeline restarts so WhisperKit isn't reloaded.
    /// Invalidated when provider or model selection changes.
    var cachedTranscriber: (any TranscriptionProvider)?
    var cachedTranscriberKey: String = ""
    var cancellables = Set<AnyCancellable>()
    var pipelineCancellables = Set<AnyCancellable>()
    var suppressToggle = false
    /// Config snapshot the running pipeline was started with: restart only when it changes.
    var lastPipelineConfigKey = ""
    /// Set when a restart-worthy change arrives mid-recording; applied once idle.
    var pendingPipelineRestart = false

    /// Settings that require a pipeline restart to take effect (hotkey registration,
    /// transcriber identity, language/model passed to start, conditioning prompts).
    /// Everything else (sounds, overlay, paste mode, silence timeout) is read live
    /// from `settings` via `updateSettings` and needs no restart.
    var pipelineConfigKey: String {
        [
            settings.hotkey,
            settings.secondaryHotkey,
            settings.secondaryHotkeyLanguage,
            settings.hotkeyMode.rawValue,
            settings.activeTranscriberCacheKey,
            settings.activeLanguage,
            settings.activeModel,
            String(settings.abCompareEnabled),
            settings.abSecondProviderID,
            settings.transcriberCacheKey(forProvider: settings.abSecondProviderID),
            settings.model(forProvider: settings.abSecondProviderID),
            settings.language(forProvider: settings.abSecondProviderID),
            settings.effectivePrompt(
                userPrompt: settings.groq.initialPrompt,
                language: settings.groq.language),
            settings.effectivePrompt(
                userPrompt: settings.openAI.initialPrompt,
                language: settings.openAI.language),
            settings.effectivePrompt(
                userPrompt: settings.localWhisper.initialPrompt,
                language: settings.localWhisper.language),
        ].joined(separator: "|")
    }

    var pipelineState: PipelineState {
        pipeline?.state ?? .idle
    }

    init() {
        self.settings = AppSettings.load()
        L10n.lang = settings.uiLanguage
        #if DEBUG
            // Visual checks only: preview the other language without saving settings.
            if let lang = DebugFlags.lang { L10n.lang = lang }
        #endif
        settings.launchAtLogin = SMAppService.mainApp.status == .enabled
        AudioInputDevices.observeChanges { [weak self] in
            Task { @MainActor in self?.refreshInputDevices() }
        }

        // Check permissions on launch
        if !PermissionService.allPermissionsGranted {
            showPermissions = true
            appendLog("Permissions not granted: showing Permissions screen.", level: .warn)
        } else {
            appendLog("App started. Permissions OK.", level: .ok)
        }

        // Observe isDictationEnabled changes
        $isDictationEnabled
            .dropFirst()
            .sink { [weak self] enabled in
                guard let self, !self.suppressToggle else { return }
                self.toggleDictation(enabled: enabled)
            }
            .store(in: &cancellables)

        // Retention runs at launch and after each recording. The app can stay
        // open for weeks and files can arrive by other paths (imports, A/B),
        // so it also runs every hour.
        Timer.publish(every: 3600, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.runRetentionCleanup() }
            .store(in: &cancellables)

        // Auto-enable dictation on launch if permissions are granted,
        // so the hotkey works immediately without clicking the menu first.
        if PermissionService.allPermissionsGranted {
            isDictationEnabled = true
        }

        // Throttle audio updates to 15fps (66ms) to reduce UI thread work
        audioLevelSubject
            .throttle(for: .milliseconds(66), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] level in
                self?.audioLevel = level
                self?.overlayManager.updateAudioLevel(level)
            }
            .store(in: &cancellables)

        loadHistory()
        setupRetryCoordinator()
        restorePendingJobs()
        recoverStalePendingAttempts()
        startPathMonitoring()
    }

    var menuBarIcon: Image {
        if isLocalModelLoading {
            return Image(systemName: "arrow.down.and.line.horizontal.and.arrow.up")
        }
        switch pipelineState {
        case .idle:
            return Image(systemName: "mic.fill")
        case .recording:
            return Image(systemName: "mic.badge.plus")
        case .processing:
            return Image(systemName: "waveform.and.mic")
        case .error:
            return Image(systemName: "mic.badge.xmark")
        }
    }

    // MARK: - Manual Recording

    /// True when the pipeline is actively recording (button pressed).
    var isManuallyRecording: Bool {
        if case .recording = pipelineState { return true }
        return false
    }

    /// Starts a recording immediately. Boots the pipeline if needed.
    /// Blocked while local Whisper model is still loading.
    func manualStartDictation() {
        guard !isLocalModelLoading else {
            appendLog("Please wait: local model is still loading…", level: .warn)
            return
        }
        guard PermissionService.isAccessibilityGranted else {
            lastError = "Accessibility permission required."
            appendLog("Cannot record: Accessibility permission missing.", level: .error)
            return
        }
        if pipeline == nil {
            startPipeline(registerHotkeys: isDictationEnabled)
        } else if pipelineConfigKey != lastPipelineConfigKey, !pipelineState.isBusy {
            // Never record with a pipeline built for other settings: the audio
            // would go to the provider that was selected before.
            pipeline?.stop()
            startPipeline(registerHotkeys: isDictationEnabled)
        }
        overlayManager.updateLanguage(settings.activeLanguageDisplay)
        pipeline?.manualStart()
    }

    /// Stops the current recording and sends it to Groq.
    func manualStopDictation() {
        pipeline?.manualStop()
    }

    func saveSettings() {
        L10n.lang = settings.uiLanguage
        do {
            #if DEBUG
                if !DebugFlags.readOnly { try settings.save() }  // visual checks never write settings.json
            #else
                try settings.save()
            #endif
        } catch {
            lastError = "Failed to save settings: \(error.localizedDescription)"
        }

        retryCoordinator?.isAutoRetryEnabled = settings.autoRetryEnabled

        // The Dictate button keeps a pipeline alive while shortcut listening is
        // off, so settings must reach it too.
        guard pipeline != nil || isDictationEnabled else { return }

        // Behavior flags (sounds, paste mode, silence timeout, overlay) apply live.
        pipeline?.updateSettings(settings)

        // Only restart for changes that actually require it, and never mid-recording,
        // which would silently kill the user's dictation. Deferred restarts apply
        // when the pipeline returns to idle.
        let newKey = pipelineConfigKey
        guard newKey != lastPipelineConfigKey else { return }

        switch pipelineState {
        case .recording, .processing:
            pendingPipelineRestart = true
            appendLog("Settings changed during dictation: will apply when finished.", level: .info)
        case .idle, .error:
            rebuildPipeline()
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            settings.launchAtLogin = enabled
            saveSettings()
            appendLog("Launch at login \(enabled ? "enabled" : "disabled")", level: .ok)
        } catch {
            appendLog("Launch at login failed: \(error.localizedDescription)", level: .error)
        }
    }
}
