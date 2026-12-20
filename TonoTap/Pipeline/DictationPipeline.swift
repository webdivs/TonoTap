import CoreAudio
import Foundation

@MainActor
final class DictationPipeline: ObservableObject {
    @Published var state: PipelineState = .idle
    @Published var lastLatency: Latency?
    @Published var isMicMutedWarning = false
    /// Fine-grained lifecycle phase for the floating overlay (nil = hidden).
    /// Richer than `state`: names the transcriber, surfaces the LLM pass,
    /// and ends with a success flash carrying the total time.
    @Published var overlayPhase: OverlayPhase?

    let recorder = AudioRecorder()
    var transcriber: any TranscriptionProvider
    private var hotkeyManager: HotkeyManager?
    var transcriptionTask: Task<Void, Never>?
    var liveSession: GeminiLiveSession?
    var liveRecordingID: UUID?
    /// Replaceable interim text only. It is never persisted or pasted.
    @Published var livePreview = ""
    let stopwatch = Stopwatch()
    var settings: AppSettings = AppSettings()
    private var silenceTimer: Timer?
    private var silentMicTimer: Timer?
    private let audioOutputService = AudioOutputService()
    private var jobEngine: TranscriptionJobEngine?
    var onCreatePendingMicItem: ((Data, TimeInterval, UUID, String, String, String, [String: String], Bool) -> UUID)?

    func setJobEngine(_ engine: TranscriptionJobEngine) {
        jobEngine = engine
    }

    var onLog: ((String, LogEntry.Level) -> Void)? {
        didSet { audioOutputService.onLog = onLog }
    }
    var onError: ((String) -> Void)?
    var onAudioLevel: ((Float) -> Void)?
    var onTranscription: ((String) -> Void)?
    /// (finalText, rawText, wavData, recordDurationSeconds): rawText is the
    /// pre-processing transcript when replacements/LLM changed it, else nil.
    /// Duration is passed explicitly so history entries don't read a stale
    /// `lastLatency` from the previous run.
    var onTranscriptionWithAudio: ((String, String?, Data, TimeInterval) -> Void)?
    var onVoiceProfile: ((VoiceProfile) -> Void)?
    /// Fired instead of pasting when A/B comparison produced two transcripts.
    var onComparisonReady: ((ComparisonPayload) -> Void)?

    /// Both transcripts of one recording, for the A/B chooser.
    struct ComparisonPayload {
        struct Candidate {
            let providerID: String
            let providerName: String
            let text: String
            let transcribeMs: Int
            let avgLogprob: Double?
        }
        let primary: Candidate
        let secondary: Candidate
        let wavData: Data
        let recordSeconds: TimeInterval
    }

    /// Second transcriber for A/B comparison mode (nil = mode off).
    /// Carries its OWN model + language: sending the active provider's model
    /// (or an empty one) to a different API returns 404 "model not found".
    var secondaryTranscriber: (provider: any TranscriptionProvider, id: String, model: String, language: String)?

    func updateSecondaryTranscriber(
        _ transcriber: (any TranscriptionProvider)?,
        providerID: String?,
        model: String = "",
        language: String = "auto"
    ) {
        if let transcriber, let providerID {
            secondaryTranscriber = (transcriber, providerID, model, language)
        } else {
            secondaryTranscriber = nil
        }
    }

    /// Language for the secondary A/B transcriber this session. A hotkey
    /// language override (e.g. the English hotkey) wins, adapted to the
    /// secondary provider's format; otherwise its configured language is used.
    private func secondaryLanguage(for secondary: (provider: any TranscriptionProvider, id: String, model: String, language: String)) -> String {
        guard currentSessionLanguage != defaultLanguage else { return secondary.language }
        return Self.adaptLanguage(currentSessionLanguage, forProvider: secondary.id)
    }

    /// Maps a short language code onto the format a provider expects
    /// (Google Speech requires BCP-47 codes; Gemini requires BCP-47 with ar-EG).
    nonisolated static func micProviderOptions(for providerID: String, adaptedLanguage: String, geminiSettings: GeminiProviderSettings) -> [String: String] {
        if providerID == "google-gemini" {
            var gemini = geminiSettings
            let effective = adaptedLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
            gemini.language = effective.isEmpty ? "auto" : effective
            return gemini.toProviderOptions()
        }
        return [:]
    }

    nonisolated static func adaptLanguage(_ lang: String, forProvider id: String) -> String {
        if lang == "auto" || lang.contains("-") { return lang }
        switch id {
        case "google":
            switch lang.lowercased() {
            case "ar": return "ar-SA"
            case "en": return "en-US"
            default: return lang
            }
        case "google-gemini", "azure-speech":
            switch lang.lowercased() {
            case "ar": return "ar-EG"
            case "en": return "en-US"
            default: return lang
            }
        default:
            return lang
        }
    }

    static func shouldPaste(isDelayed: Bool, afterTranscription: AfterTranscriptionAction) -> Bool {
        guard !isDelayed else { return false }
        return afterTranscription == .pasteViaCmdV
    }

    /// Sound feedback follows the user's setting (was a separate flag that
    /// nothing ever set, making the "Play sounds" toggle a no-op).
    var playSoundFeedback: Bool { settings.playSoundFeedback }

    init(transcriber: any TranscriptionProvider) {
        self.transcriber = transcriber
    }

    func updateTranscriber(_ newTranscriber: any TranscriptionProvider) {
        self.transcriber = newTranscriber
    }

    /// The saved microphone, or nil for the system default. A saved device that
    /// is not connected falls back to the default and says so in the log.
    private func resolvedInputDevice() -> AudioDeviceID? {
        switch AudioInputDevices.resolve(savedUID: settings.inputDeviceUID, available: AudioInputDevices.all()) {
        case .systemDefault:
            return nil
        case .device(let id):
            return id
        case .missing:
            let name = settings.inputDeviceName.isEmpty ? settings.inputDeviceUID : settings.inputDeviceName
            onLog?("Microphone \"\(name)\" is not connected. Using the system default.", .warn)
            return nil
        }
    }

    func updateSettings(_ newSettings: AppSettings) {
        self.settings = newSettings
    }

    /// One hotkey combo and the dictation language it forces (nil = the default).
    struct HotkeyBindingConfig {
        let id: String
        let hotkey: String
        let languageOverride: String?
    }

    func start(bindings: [HotkeyBindingConfig], mode: HotkeyMode, model: String, language: String) {
        self.currentModel = model
        self.defaultLanguage = language
        self.currentSessionLanguage = language
        self.bindingLanguages = Dictionary(uniqueKeysWithValues: bindings.map { ($0.id, $0.languageOverride) })
        hotkeyManager?.stop()
        hotkeyManager = nil

        // No bindings: shortcut listening is off. The pipeline then serves the
        // Dictate button only and installs no keyboard event tap.
        guard !bindings.isEmpty else { return }

        guard
            let newManager = HotkeyManager(
                bindings: bindings.map { (id: $0.id, hotkey: $0.hotkey) },
                mode: mode,
                onStart: { [weak self] bindingID in
                    Task { @MainActor in
                        self?.beginSession(bindingID: bindingID)
                    }
                },
                onStop: { [weak self] in
                    Task { @MainActor in
                        self?.stopAndTranscribe()
                    }
                }
            )
        else {
            let primary = bindings.first?.hotkey ?? ""
            let msg = "Invalid hotkey: \"\(primary)\". Use e.g. F6 or Ctrl+Shift+R."
            state = .error(msg)
            onLog?(msg, .error)
            onError?(msg)
            return
        }

        if !newManager.invalidHotkeys.isEmpty {
            onLog?("Skipped invalid hotkey combo(s): \(newManager.invalidHotkeys.joined(separator: ", "))", .warn)
        }

        // Wire hotkey debug logging to the pipeline's log stream
        newManager.onLog = { [weak self] message in
            Task { @MainActor in
                self?.onLog?(message, .info)
            }
        }

        hotkeyManager = newManager
        hotkeyManager?.start()

        let combos = newManager.bindings
            .map { "\($0.hotkey)\(bindingLanguages[$0.id].flatMap { $0 }.map { " → \($0)" } ?? "")" }
            .joined(separator: " · ")
        onLog?("Hotkey listener started (\(mode.displayName) mode): \(combos)", .ok)
    }

    /// Overlay label while transcribing: friendly model name ("Scribe v2"),
    /// provider name as fallback, or "A/B" when comparing two providers.
    private var transcribingLabel: String {
        if let secondary = secondaryTranscriber {
            return "A/B · \(transcriber.displayName) ⇄ \(secondary.provider.displayName)"
        }
        let friendly = ModelCatalog.displayName(for: currentModel)
        return friendly == currentModel ? transcriber.displayName : friendly
    }

    /// Starts a recording for the binding that fired, applying its language override.
    private func beginSession(bindingID: String) {
        currentSessionLanguage = bindingLanguages[bindingID].flatMap { $0 } ?? defaultLanguage
        startRecording()
    }

    func stop() {
        transcriptionTask?.cancel()
        transcriptionTask = nil

        hotkeyManager?.stop()
        hotkeyManager = nil

        if case .recording = state {
            _ = try? recorder.stop()
        }
        recorder.onPCMChunk = nil
        liveSession?.cancel()
        liveSession = nil
        liveRecordingID = nil
        livePreview = ""
        silenceTimer?.invalidate()
        silenceTimer = nil
        silentMicTimer?.invalidate()
        silentMicTimer = nil
        isMicMutedWarning = false
        if settings.muteAudioWhileRecording { audioOutputService.restore() }
        state = .idle
        overlayPhase = nil
    }

    // MARK: - Manual trigger (button-based, no hotkey required)

    /// Starts a recording immediately, ignoring the hotkey. Safe to call when idle.
    func manualStart() {
        currentSessionLanguage = defaultLanguage
        startRecording()
    }

    /// Stops the current recording and transcribes. Safe to call when recording.
    func manualStop() { stopAndTranscribe() }

    // MARK: - Recording Flow

    private func startRecording() {
        // A failed attempt leaves `.error` so the UI can show it. It must not
        // block the next attempt. No intermediate `.idle` is published here:
        // observers get state changes a main-loop turn later and would act on
        // it while the recording is already running.
        guard !state.isBusy else { return }

        stopwatch.reset()
        stopwatch.mark("record_start")
        isMicMutedWarning = false

        recorder.onAudioLevel = { [weak self] level in
            self?.onAudioLevel?(level)
            self?.updateSilenceTimer(audioLevel: level)
            if level > 0.01 {
                self?.resetSilentMicTimer()
            }
        }

        configureLiveSessionIfNeeded()

        do {
            try recorder.start(inputDeviceID: resolvedInputDevice())
            state = .recording
            overlayPhase = .recording
            if self.playSoundFeedback { SoundService.shared.play(.recordingStart) }
            onLog?("Recording started…", .info)
            if settings.silenceTimeoutSeconds > 0 {
                startSilenceTimer()
            }
            startSilentMicTimer()

            // Mute system audio if setting is enabled
            if settings.muteAudioWhileRecording {
                audioOutputService.mute()
            }
        } catch {
            recorder.onAudioLevel = nil
            recorder.onPCMChunk = nil
            liveSession?.cancel()
            liveSession = nil
            state = .error(error.localizedDescription)
            onLog?(error.localizedDescription, .error)
            onError?(error.localizedDescription)
        }
    }

    private func startSilenceTimer() {
        silenceTimer = Timer.scheduledTimer(withTimeInterval: settings.silenceTimeoutSeconds, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.silenceTimeoutReached()
            }
        }
    }

    private func updateSilenceTimer(audioLevel: Float) {
        guard settings.silenceTimeoutSeconds > 0 else { return }
        if audioLevel > 0.05 {
            silenceTimer?.invalidate()
            startSilenceTimer()
        }
    }

    private func startSilentMicTimer() {
        silentMicTimer?.invalidate()
        silentMicTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.isMicMutedWarning = true
                self?.onLog?("Mic level very low. Is it muted?", .warn)
            }
        }
    }

    private func resetSilentMicTimer() {
        isMicMutedWarning = false
        silentMicTimer?.invalidate()
        startSilentMicTimer()
    }

    private func silenceTimeoutReached() {
        guard case .recording = state else { return }
        onLog?("Silence timeout reached. Auto-stopping recording.", .info)
        stopAndTranscribe()
    }

    private static let minimumRecordingSeconds: TimeInterval = 0.2

    private func stopAndTranscribe() {
        guard case .recording = state else { return }

        recorder.onAudioLevel = nil
        silenceTimer?.invalidate()
        silenceTimer = nil
        silentMicTimer?.invalidate()
        silentMicTimer = nil
        isMicMutedWarning = false
        if settings.muteAudioWhileRecording { audioOutputService.restore() }

        stopwatch.mark("record_stop")
        let recordDuration = stopwatch.delta("record_start", "record_stop") ?? 0
        onLog?(String(format: "Recording stopped. Duration: %.2fs", recordDuration), .info)

        guard recordDuration >= Self.minimumRecordingSeconds else {
            _ = try? recorder.stop()
            recorder.onPCMChunk = nil
            liveSession?.cancel()
            liveSession = nil
            liveRecordingID = nil
            state = .idle
            overlayPhase = .failed(
                L10n.t(
                    "Too short: hold the shortcut a little longer",
                    "قصير جداً: اضغط الاختصار مدة أطول"))
            let msg = "Recording too short (\(Int(recordDuration * 1000)) ms). Hold the hotkey longer."
            onLog?(msg, .warn)
            onError?(msg)
            return
        }

        let wavData: Data
        do {
            wavData = try recorder.stop()
            recorder.onPCMChunk = nil
        } catch {
            recorder.onPCMChunk = nil
            state = .error(error.localizedDescription)
            overlayPhase = nil
            onError?(error.localizedDescription)
            return
        }

        let recordedLiveSession = liveSession
        liveSession = nil
        liveRecordingID = nil
        livePreview = ""

        // WAV Size Guard: Check that there's actual audio data (WAV header is ~44 bytes)
        // 1000 bytes at 16kHz mono is ~30ms of audio.
        guard wavData.count > 1000 else {
            recordedLiveSession?.cancel()
            state = .idle
            overlayPhase = .failed(
                L10n.t(
                    "No audio captured: check your microphone",
                    "لم يُلتقط صوت: تحقق من الميكروفون"))
            let msg = "No audio data captured. Please check your microphone settings."
            onLog?(msg, .error)
            onError?(msg)
            return
        }

        state = .processing
        overlayPhase = .transcribing(transcribingLabel)
        onLog?("Sending audio to \(transcriber.displayName) for transcription…", .info)

        // Opt-in debug copy of the audio (see saveLastAudioChunk).
        #if DEBUG
            saveLastAudioChunk(wavData)
        #endif

        let run = TranscriptionRun(
            wavData: wavData, recordDuration: recordDuration, transcriber: transcriber,
            model: currentModel, language: currentSessionLanguage, settings: settings,
            liveSession: recordedLiveSession
        )
        let secondary = secondaryTranscriber
        let resolvedSecondaryLanguage = secondary.map { secondaryLanguage(for: $0) } ?? "auto"
        // A Live run records its pending History item now, before the socket
        // finishes, so the audio is kept even if the app dies mid-stream.
        let precreatedJob = run.usesGeminiLive && jobEngine != nil ? makePendingMicJob(run) : nil

        transcriptionTask = Task { [weak self] in
            do {
                self?.stopwatch.mark("transcribe_start")
                if secondary == nil, let engine = self?.jobEngine {
                    try await self?.runJobTranscription(run, precreatedJob: precreatedJob, engine: engine)
                } else {
                    try await self?.runDirectTranscription(run, secondary: secondary, secondaryLanguage: resolvedSecondaryLanguage)
                }
            } catch is CancellationError {
                self?.transcriptionTask = nil
                self?.state = .idle
                self?.overlayPhase = nil
            } catch {
                // Primary failed, if A/B mode captured a successful secondary,
                // we could still salvage it, but the simple rule is: primary
                // errors surface as errors (the user picked that provider).
                self?.transcriptionTask = nil
                self?.state = .error(error.localizedDescription)
                self?.overlayPhase = .failed(Self.overlayFailureMessage(for: error))
                self?.onError?(error.localizedDescription)
                if self?.playSoundFeedback == true { SoundService.shared.play(.transcriptionError) }
            }
        }
    }

    // MARK: - Current transcription settings

    var currentModel: String = "whisper-large-v3"
    /// Language used when no binding override applies (the provider's setting).
    private var defaultLanguage: String = "en"
    /// Language override per hotkey binding id (nil = use default).
    private var bindingLanguages: [String: String?] = [:]
    /// Language of the in-flight/last session: read by the overlay badge.
    private(set) var currentSessionLanguage: String = "en"

    // MARK: - Debug helpers

    #if DEBUG
        /// Debug builds started with `TONOTAP_DEBUG_KEEP_LAST_RECORDING=1` keep
        /// the most recent recording as `last_recording.wav` in the app's
        /// support folder. Off by default: that file is outside History, so
        /// the retention setting and Delete All do not remove it.
        private func saveLastAudioChunk(_ wavData: Data) {
            guard DebugFlags.keepLastRecording, !DebugFlags.readOnly else { return }
            let dir = AppPaths.supportDirectory
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? wavData.write(to: dir.appendingPathComponent("last_recording.wav"), options: .atomic)
        }
    #endif
}
