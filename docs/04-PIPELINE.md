# 04: Dictation Pipeline

## Overview

`DictationPipeline` is the core orchestrator of the dictation cycle. It coordinates three sub-systems (audio recording, transcription, and text pasting) and exposes a simple state machine to the rest of the app.

**Files:** `TonoTap/Pipeline/DictationPipeline.swift` (state, recording, dispatch), `DictationPipeline+Transcription.swift` (job-engine and A/B/direct paths, paste), `DictationPipeline+GeminiLive.swift` (Live session and fallback)

---

## Class Summary

```swift
@MainActor
final class DictationPipeline: ObservableObject {
    @Published var state: PipelineState      // drives menu bar icon and UI
    @Published var lastLatency: Latency?     // reported after each success

    var onLog: ((String, LogEntry.Level) -> Void)?   // feeds AppState.activityLog
    var onError: ((String) -> Void)?                  // feeds AppState.lastError
    var onVoiceProfile: ((VoiceProfile) -> Void)?     // optional Inworld speaker analytics
}
```

The class is `@MainActor` because it publishes state that drives SwiftUI views. All methods that modify state must be called on the main actor.

---

## Trigger Modes

### Hotkey mode (via `start(hotkey:mode:model:language:)`)

```swift
func start(hotkey: String, mode: HotkeyMode, model: String, language: String)
```

Creates and starts a `HotkeyManager`. When the hotkey is pressed/released:
- `onStart` callback → `startRecording()`
- `onStop` callback → `stopAndTranscribe()`

Both callbacks are dispatched to `@MainActor` via `Task { @MainActor in }`.

### Manual mode (button-based)

```swift
func manualStart()  // calls startRecording() directly
func manualStop()   // calls stopAndTranscribe() directly
```

Used by `DictateButton` in both the menu bar and the Settings window. Works even if the hotkey isn't configured or the pipeline wasn't previously started: `AppState.manualStartDictation()` boots the pipeline if necessary.

---

## State Machine

| State | Meaning | Transitions to |
|-------|---------|---------------|
| `.idle` | Waiting for trigger | `.recording` on start |
| `.recording` | Microphone is active | `.processing` on stop; `.idle` if too short |
| `.processing` | Awaiting the active transcription provider response | `.idle` on success; `.error` on failure |
| `.error(String)` | Something went wrong | `.idle` on next trigger |

The guard `guard case .idle = state else { return }` in `startRecording()` prevents double-starts. The guard `guard case .recording = state else { return }` in `stopAndTranscribe()` prevents stopping when not recording.

---

## Recording Flow: Step by Step

### 1. `startRecording()`

```
state = .idle (guard)
stopwatch.reset() + mark("record_start")
AudioRecorder.start()
    → AVAudioEngine installs tap on inputNode
    → PCM buffers accumulate in memory
state = .recording
onLog("Recording started…", .info)
```

### Audio retention & pending protection

`AudioAssetStore` owns `TonoTap/Recordings/rec_*.wav` (microphone canonical, imported via `saveImportedAudio` after `AudioNormalizer`), `saveHistoryAtomically`, `RetentionService.cleanupExpiredAssets` (7-day default removes audio only, text stays) and `enforceStorageLimit` (2 GB default; oldest successful first, pending-protected `isPendingProtected == true` excluded). `RetryCoordinator` persists pending `TranscriptionJob` in `pending_jobs.json` and restores on launch; auto-retry is opt-in (`autoRetryEnabled` default false, `auto_retry_enabled` JSON key) and fires once per transient failure (offline/timeout/408/429/5xx) on `NWPathMonitor` satisfied, never for permanent (401/validation/unsupported/corrupt/audio unavailable).

### Authoritative result

`HistoryItem.authoritativeAttemptID` points to one `TranscriptionAttempt`; `authoritativeAttempt()?.authoritativeText ?? rawText` governs Copy and export. TXT/Markdown always gated on authoritative text; SRT/VTT only when `TranscriptExporter.canExportSubtitles` validates all `wordTimestamps` (from Gemini verbatim `word_info` annotations) as finite/nonnegative/`end>=start`/non-empty.

### 2. `stopAndTranscribe()`: hands WAV to TranscriptionJobEngine (immutable snapshot)

```
state = .recording (guard)
stopwatch.mark("record_stop")
recordDuration = delta("record_start", "record_stop")
onLog("Recording stopped. Duration: Xs")

if recordDuration < 0.2 s:
    recorder.stop()          ← important: always stop the engine
    state = .idle
    onError("Recording too short…")
    return

state = .processing
onLog("Sending audio to active provider…")

wavData = try recorder.stop()   ← encodes 16 kHz mono WAV

Task { [weak self] in
    // --- via TranscriptionJobEngine (immutable TranscriptionJob snapshot) ---
    // AppState.createPendingMicHistoryItem(wavData,duration:)->HistoryItem(pending) saved atomically before network;
    // engine.validate(job,audioDuration) checks ProviderCapabilities (Google 60s) & key before hitting network
    stopwatch.mark("transcribe_start")
    result = try await engine.run(job: job, audioData: wavData) // == transcriber.transcribe for mic path; delayed completion copies to clipboard + DelayedResultNotifier only, never PasteService
    stopwatch.mark("transcribe_stop")

    await MainActor.run {
        onLog("Transcription done in Xms: \"text\"")
    }

    await MainActor.run {
        ClipboardService.setText(result.text)
    }
    await Task.sleep(50 ms)     ← wait for clipboard to commit

    await MainActor.run {
        PasteService.pasteViaCmdV()
    }
    stopwatch.mark("paste_stop")

    await MainActor.run {
        lastLatency = Latency(...)
        onVoiceProfile?(result.voiceProfile)  // only when provider returned analytics
        state = .idle
        onLog("Text pasted. Total: Xms")
    }
}
```

### Why `await MainActor.run` for clipboard/paste?
`ClipboardService` uses `NSPasteboard` and `PasteService` uses `CGEvent`: both are AppKit APIs that must run on the main thread. The transcription `Task` runs on Swift's cooperative thread pool, so explicit marshalling back to `@MainActor` is required.

### Why 50 ms sleep before paste?
`NSPasteboard.setString` is asynchronous at the OS level. Without a brief delay, the `Cmd+V` event fires before the pasteboard has committed the new content, resulting in the previous clipboard value being pasted.

---

## Cancellation

## Gemini Live microphone path

When Google Gemini's **Microphone Model** is `gemini-transcribe-live-1` (Dec 2026; saved `gemini-3.5-transcribe-live` loads as Live), the pipeline starts the recorder and WebSocket together. Canonical PCM is buffered until `setupComplete`, then sent with manual VAD (`activityStart` once and `activityEnd` once). Interim text is a bounded overlay preview only; final `inputTranscription` segments are the sole persisted/pasted result. If Google does not send `turnComplete`, the pipeline waits 1.2 seconds after the latest final/activity end before committing, allowing late code-switch corrections to arrive. A recoverable socket/setup/final-timeout failure falls back once to unary `gemini-3.5-transcribe`; authentication, validation and intentional cancellation do not. Live sessions stop before the documented 10-minute cap.

`transcriptionTask` is a `Task<Void, Never>` stored as a property. When `stop()` is called:

```swift
transcriptionTask?.cancel()
transcriptionTask = nil
```

The task's `do { } catch is CancellationError { }` block handles clean cancellation, resetting state to `.idle` without showing an error.

---

## Minimum Recording Duration

```swift
private static let minimumRecordingSeconds: TimeInterval = 0.2
```

Recordings shorter than 200 ms are discarded. This prevents accidental key taps from wasting API quota. The recorder is always stopped even for short recordings to release the audio engine properly.

---

## Latency Measurement

The `Stopwatch` utility records wall-clock timestamps at named marks. After a successful dictation:

```swift
Latency(
    recordSeconds:     delta("record_start",     "record_stop"),
    transcribeSeconds: delta("transcribe_start",  "transcribe_stop"),
    pasteSeconds:      delta("paste_start",       "paste_stop"),
    totalSeconds:      delta("record_start",      "paste_stop")
)
```

This is published to `AppState.lastLatency` and displayed in the menu bar.

---

## Callbacks

| Callback | When fired | Consumer |
|----------|-----------|----------|
| `onLog(message, level)` | Every significant event | `AppState.appendLog` |
| `onError(message)` | On failures | `AppState.lastError` + `AppState.appendLog(.error)` |
| `onAudioLevel(Float)` | Each audio tap buffer (~15 FPS while recording) | `AppState.audioLevel` + `RecordingOverlayManager` |

All callbacks are set by `AppState.startPipeline()` before calling `pipeline.start()`.

`onAudioLevel` is wired inside `startRecording()` via `recorder.onAudioLevel` and cleared in `stopAndTranscribe()` so no spurious level events fire during processing.

---

## Audio Level Metering

`DictationPipeline` forwards RMS audio levels from `AudioRecorder` to its consumer via `onAudioLevel`:

```
startRecording()
  └── recorder.onAudioLevel = { [weak self] level in self?.onAudioLevel?(level) }

stopAndTranscribe()
  └── recorder.onAudioLevel = nil   ← clear immediately on stop
```

The level value (0.0-1.0) is computed inside `AudioRecorder`'s `installTap` callback using `vDSP_rmsqv` and dispatched to the main thread.
