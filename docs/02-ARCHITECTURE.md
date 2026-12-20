# 02: Architecture

## Layer Diagram

```
┌─────────────────────────────────────────────────────────────┐
│                        SwiftUI Scenes                        │
│  MenuBarExtra  │  Window("settings")  │  Window("permissions")│
└───────┬────────┴──────────┬───────────┴──────────┬───────────┘
        │                   │                       │
┌───────▼────────────────────▼───────────────────────▼─────────┐
│                          Views Layer                          │
│  MenuBarView  │  SettingsView  │  PermissionsView             │
│  DictateButton  │  LogPane  │  WaveformView  │  StatusBadge   │
└───────────────────────────┬──────────────────────────────────┘
                            │  @ObservedObject
┌───────────────────────────▼──────────────────────────────────┐
│                      AppState  (@MainActor)                   │
│  isDictationEnabled  │  pipelineState  │  lastError           │
│  activityLog  │  settings  │  lastLatency                     │
└───────┬───────────────────────────────────────────────────────┘
        │  owns
┌───────▼──────────────────────────────────────────────────────┐
│              DictationPipeline  (@MainActor)                  │
│  state: PipelineState  │  lastLatency: Latency                │
│  manualStart()  │  manualStop()  │  start(hotkey:)  │  stop() │
└───┬───────────┬──────────────────────┬────────────────────────┘
    │           │                      │
┌───▼───┐  ┌───▼───────────┐  ┌───────▼──────────────────────┐
│Audio  │  │Transcription  │  │Hotkey                         │
│Recorder│ │GroqTranscriber│  │HotkeyManager + KeyCodeMapping │
└───────┘  └───────────────┘  └──────────────────────────────┘

┌─────────────────────────────────────────────────────────────┐
│                    System Services Layer                     │
│  KeychainService  │  PermissionService                       │
│  ClipboardService  │  PasteService                           │
└─────────────────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────────┐
│                       Utilities                              │
│  WAVBuilder  │  WindowBringer  │  DesignTokens               │
└─────────────────────────────────────────────────────────────┘
```

---

## Data Flow: Full Dictation Cycle

```
1. USER TRIGGERS (hotkey keyDown OR button tap)
        │
        ▼
2. HotkeyManager.onStart() callback fires
        │  dispatches to @MainActor
        ▼
3. DictationPipeline.startRecording()
        │  state → .recording
        │  AudioRecorder.start()
        │  AVAudioEngine installs tap on inputNode
        ▼
4. USER STOPS (hotkey keyUp OR button tap)
        │
        ▼
5. DictationPipeline.stopAndTranscribe()
        │  state → .processing
        │  AudioRecorder.stop() → Data (WAV)
        │
        ▼ (Swift Task: background)
6. GroqTranscriber.transcribe(audioData:model:language:)
        │  HTTPS POST multipart/form-data → Groq API
        │  Awaits response
        ▼
7. TranscriptionResult.text returned
        │  await MainActor.run
        ▼
8. ClipboardService.setText(text)
        │  50 ms delay
        ▼
9. PasteService.pasteViaCmdV()
        │  CGEvent Cmd+V injected into system
        ▼
10. state → .idle
    Latency recorded → AppState.lastLatency
    Log entry appended → AppState.activityLog
```

---

## Scene Graph

```
TonoTapApp (@main)
│
├── @NSApplicationDelegateAdaptor → AppDelegate
│       └── applicationDidFinishLaunching
│               └── posts .appReadyToShowPermissions (after 0.4 s)
│
├── MenuBarExtra
│   ├── label: MenuBarIconView
│   │       └── observes .appReadyToShowPermissions
│   │           → opens Window("permissions") if needed
│   └── content: MenuBarView
│
├── Window("settings", id: "settings")
│   └── SettingsView
│       ├── GeneralSettingsPane
│       └── LogPane
│
└── Window("permissions", id: "permissions")
    └── PermissionsView
```

---

## Dependency Map

```
AppState
  ├── depends on: AppSettings (load/save)
  ├── depends on: PermissionService (checks on init)
  ├── depends on: KeychainService (gets API key)
  ├── owns: DictationPipeline
  │     ├── owns: AudioRecorder
  │     ├── owns: HotkeyManager
  │     └── uses: GroqTranscriber (TranscriptionProvider)
  │           └── uses: WAVBuilder (via AudioRecorder output)
  └── observed by: all Views via @ObservedObject

Views
  ├── MenuBarView → DictateButton, StatusBadge, WaveformView
  ├── SettingsView → GeneralSettingsPane, LogPane, SettingsCard, SettingsRow
  └── PermissionsView → step(), permissionCard()

Utilities (no dependencies on app code)
  ├── WAVBuilder: pure Data → Data
  ├── WindowBringer: NSWindow manipulation
  └── DesignTokens (AppColors): Color constants
```

---

## Imported-Audio Normalization

Imported files (`wav`/`mp3`/`m4a`/`aac`/`aiff`/`aif`) are normalized before persistence and transcription:

```
file URL → AudioNormalizer.validateExtension → AVAudioFile + AVAudioConverter → WAVBuilder (16 kHz mono 16-bit PCM, 44-byte header) → AudioAssetStore.saveImportedAudio → TranscriptionJobEngine
```

The converter streams 4096-frame source chunks via `AVAudioConverterInputBlock` into 8192-frame float32 targets, collecting all frames (no truncation) on a detached task so `@MainActor` is never blocked. `AudioAssetStore.saveImportedAudio(fileAt:)` is the sole imported entry point; `saveWAVData` stays synchronous for microphone data that is already canonical. `ProviderCapabilities` documents that every provider receives this normalized WAV, so no per-provider branching or chunking exists.

## Transcribe File Flow

```
file URL → TranscribeFileViewModel.handleDrop → FilePreview (name/format/duration/size) → provider/model/language/options snapshot (Gemini Auto/locale Smart/Verbatim, applyTextProcessing=false) → AppState.transcribeFile → AudioAssetStore.saveImportedAudio (normalize to 16k mono WAV) → HistoryItem + pending TranscriptionAttempt persisted atomically → TranscriptionJob (immutable snapshot) → TranscriptionJobEngine.run (validate duration/capability/key, no silent chunking) → JobResult (raw/processed/authoritative) → update same HistoryItem, authoritative text, copy explicitly, never auto-paste, cancel via engine.cancel persisting .cancelled, transient via RetryCoordinator pending-protected
```

Settings sidebar adds `Transcribe File` (`waveform.badge.plus`, `L10n.t("Transcribe File","تفريغ ملف")`) alongside General/Providers/Processing/History/Log. `TranscribeFileViewModel` owns preview/options snapshot (testable without SwiftUI); `TranscribeFileCoordinator` owned by `AppState` owns the ordering and persistence seam (injectable for tests); `TranscribeFilePane`/`TranscribeFileDropZone` are thin SwiftUI drop+picker+progress+result views using `AppColors`/`L10n`.

## Threading Model

| Context | Actor / Thread |
|---------|---------------|
| All UI updates | `@MainActor` (main thread) |
| `AppState` | `@MainActor` |
| `DictationPipeline` | `@MainActor` |
| `AudioRecorder` | `@unchecked Sendable`: uses `NSLock` internally; audio tap callback fires on AVAudioEngine's internal thread |
| `GroqTranscriber` | Swift concurrency task: runs on cooperative thread pool |
| `HotkeyManager` | `@unchecked Sendable`: runs its own `Thread` with a `CFRunLoop` for the CGEvent tap |
| Clipboard / Paste | Called via `await MainActor.run` from within the transcription task |

---

## State Machine: PipelineState

```
        ┌──────────────────────────────┐
        │             idle             │◄──────────────────────┐
        └──────┬───────────────────────┘                       │
               │ startRecording()                              │
               ▼                                               │
        ┌─────────────┐                                        │
        │  recording  │──── duration < 200 ms ─────────────────┤
        └──────┬──────┘                                        │
               │ stopAndTranscribe()                           │
               ▼                                               │
        ┌─────────────┐                                        │
        │  processing │──── success ───────────────────────────┘
        └──────┬──────┘
               │ error / cancellation
               ▼
        ┌─────────────┐
        │    error    │──── next action resets to idle
        └─────────────┘
```
