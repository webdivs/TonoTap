# 06: Models & Data Types

## Gemini microphone model

`GeminiProviderSettings.microphoneModel` decodes defensively (by string, so saved 3.5 IDs map to Live/recorded and unknown values to Live) and defaults to Live. `PostProcessingSettings` holds `model` (one of `PostProcessingSettings.models`: `openai/gpt-oss-120b` default, `openai/gpt-oss-20b`; anything else falls back and is logged) and `reasoning_effort` (low/medium/high, default low). `AppSettings.activeModel` uses it only for microphone dictation; `model(forProvider: "google-gemini")` remains unary `gemini-3.5-transcribe` for imported files, History/retry/re-transcribe and A/B. This keeps timestamp/diarization-capable flows replayable.

`GeminiLocaleCatalog.arabicEnglish` is the stored bilingual picker value. `languageCodes(for:)` expands it to `ar-EG` and `en-US` for both Live and recorded-audio requests while preserving existing saved single-language and Auto settings.

## AppSettings

**File:** `TonoTap/Models/AppSettings.swift`

### Purpose
User-configurable settings for the application. Persisted as JSON in Application Support.

### Definition
```swift
struct AppSettings: Codable, Sendable {
    var activeProviderID: String        // one of the registered provider IDs
    var groq: GroqProviderSettings      // Groq-specific model + language
    var google: GoogleProviderSettings  // Google-specific model + language
    var inworld: InworldProviderSettings // Inworld model, language, Voice Profile options
    var cohere: CohereProviderSettings  // Cohere's exact Arabic model + language
    var localWhisper: LocalWhisperSettings // local model ID + language
    var hotkey: String                  // e.g. "Ctrl+Cmd+G"
    var hotkeyMode: HotkeyMode          // .toggle (default) or .pushToTalk
    var showRecordingOverlay: Bool      // show floating HUD while recording (default true)
}
```

### Computed Helpers
```swift
var activeModel: String    // returns the active provider's selected model
var activeLanguage: String // returns the active provider's language setting
var activeTranscriberCacheKey: String // includes provider-specific knobs that affect transcriber behavior
```

Used by `AppState.startPipeline()` to pass the correct values to `DictationPipeline`.

### Defaults
```swift
static let `default` = AppSettings()
// activeProviderID: "groq"
// groq.model: "whisper-large-v3", groq.language: "en"
// google.model: "latest_long", google.languageCode: "en-US"
// inworld.model: "inworld/inworld-stt-1", inworld.language: "en"
// inworld.enableVoiceProfile: false, topN: 3, threshold: 0.5
// cohere.model: "cohere-transcribe-2.0", cohere.language: "en"
// localWhisper.selectedModelID: "large-v3-v20240930", localWhisper.language: "en"
// hotkey: "Ctrl+Cmd+G", hotkeyMode: .toggle
// showRecordingOverlay: true
```

### JSON Representation
Stored at: `~/Library/Application Support/TonoTap/settings.json`

```json
{
  "active_provider_id": "groq",
  "groq": {
    "language": "en",
    "model": "whisper-large-v3"
  },
  "google": {
    "languageCode": "en-US",
    "model": "latest_long"
  },
  "inworld": {
    "enableVoiceProfile": false,
    "language": "en",
    "model": "inworld/inworld-stt-1",
    "voiceProfileThreshold": 0.5,
    "voiceProfileTopN": 3
  },
  "cohere": {
    "language": "en",
    "model": "cohere-transcribe-2.0"
  },
  "local_whisper": {
    "selectedModelID": "large-v3-v20240930",
    "language": "en"
  },
  "hotkey": "Ctrl+Cmd+G",
  "hotkey_mode": "toggle",
  "show_recording_overlay": true
}
```

### Migration
Old `settings.json` files (pre-multi-provider) had top-level `model` and `language` keys. The loader falls back to `AppSettings.default` if the shape is too old to decode. For newer multi-provider files that simply lack newly-added provider sections such as `inworld`, `init(from:)` fills the missing section with defaults so existing user settings are preserved. API keys in Keychain are unaffected.

### Persistence API
```swift
static func load() -> AppSettings   // reads from file; returns .default on missing/error
func save() throws                  // writes pretty-printed JSON atomically
```

---

## GroqProviderSettings

**File:** `TonoTap/Models/AppSettings.swift`

```swift
struct GroqProviderSettings: Codable, Sendable {
    var model: String = "whisper-large-v3"
    var language: String = "en"          // ISO 639-1 code
}
```

Language codes accepted by Groq: `ar`, `en`, `es`, `fr`, `de`, `it`, `ja`, `ko`, `pt`, `ru`, `zh`.

---

## GoogleProviderSettings

**File:** `TonoTap/Models/AppSettings.swift`

```swift
struct GoogleProviderSettings: Codable, Sendable {
    var languageCode: String = "en-US"   // BCP-47 code
    var model: String = "latest_long"
}
```

Language codes accepted by Google Speech are **BCP-47** (e.g. `ar-SA`, not `ar`). See `05-SERVICES.md` for the full list of supported Arabic dialect codes.

---

## CohereProviderSettings

**File:** `TonoTap/Models/AppSettings.swift`

```swift
struct CohereProviderSettings: Codable, Sendable {
    var model: String = "cohere-transcribe-2.0"
    var language: String = "en"
}
```

The app intentionally exposes only `ar` and `en`: Cohere requires an explicit language and this Arabic-specialized model supports Arabic plus English.

---

## InworldProviderSettings

**File:** `TonoTap/Models/AppSettings.swift`

```swift
struct InworldProviderSettings: Codable, Sendable {
    var model: String = "inworld/inworld-stt-1"
    var language: String = "en"            // "auto" omits language for detection
    var enableVoiceProfile: Bool = false
    var voiceProfileTopN: Int = 3
    var voiceProfileThreshold: Double = 0.5
}
```

Supported app language choices are `auto`, `ar`, and `en`. `en` is the default; `auto` lets Inworld detect Arabic or English.

---

## HotkeyMode

**File:** `TonoTap/Models/HotkeyMode.swift`

```swift
enum HotkeyMode: String, Codable, CaseIterable, Sendable {
    case pushToTalk = "push_to_talk"  // hold to record, release to transcribe
    case toggle = "toggle"            // press once to start, press again to stop
}
```

| Mode | User Action | Best For |
|------|------------|---------|
| Push to Talk | Hold key → speak → release | Short phrases, frequent use |
| Toggle | Press once → speak → press again | Longer dictation sessions |

---

## Latency

**File:** `TonoTap/Models/Latency.swift`

Captures timing measurements for a single dictation cycle.

```swift
struct Latency: Sendable {
    let recordSeconds: TimeInterval      // time user was recording
    let transcribeSeconds: TimeInterval  // time Groq took to respond
    let pasteSeconds: TimeInterval       // time to copy + paste
    let totalSeconds: TimeInterval       // end-to-end from record_start to paste_stop
}
```

`formatted` property returns a multi-line string displayed in the menu bar popup.

---

## LogEntry

**File:** `TonoTap/App/AppState.swift`

```swift
struct LogEntry: Identifiable, Sendable {
    let id: UUID
    let date: Date
    let level: Level
    let message: String

    enum Level: String, Sendable {
        case info  = "INFO"
        case ok    = "OK"
        case warn  = "WARN"
        case error = "ERROR"
    }
}
```

### Log Levels & Colors (in LogPane)
| Level | Color | When used |
|-------|-------|-----------|
| `.info` | Secondary (grey) | Routine events (recording started, sending audio) |
| `.ok` | Teal (`AppColors.brand`) | Successful completions (API key valid, text pasted) |
| `.warn` | Orange | Non-fatal issues (recording too short, key cleared) |
| `.error` | Red | Failures (invalid key, permission missing, API error) |

### Capacity
`AppState` keeps a maximum of 200 log entries (controlled by `AppState.maxLogEntries`). Older entries are dropped from the front of the array.

---

## PipelineState

**File:** `TonoTap/App/AppState.swift`

```swift
enum PipelineState: Sendable {
    case idle
    case recording
    case processing
    case error(String)     // associated value = human-readable error message
}
```

### Menu Bar Icon Mapping
| State | SF Symbol |
|-------|-----------|
| `.idle` | `circle.fill` |
| `.recording` | `record.circle.fill` |
| `.processing` | `hourglass` |
| `.error` | `exclamationmark.circle.fill` |

### Helper
```swift
var isError: Bool { if case .error = self { true } else { false } }
```
Used to prevent duplicate error display (don't show `lastError` banner when `pipelineState` already shows the error).

---

## TranscriptionResult

**File:** `TonoTap/Services/Transcription/TranscriptionProvider.swift`

```swift
struct TranscriptionResult: Sendable {
    let text: String           // the transcribed text
    let language: String?      // detected/requested language when provided
    let duration: TimeInterval? // audio duration when provided
    let provider: String       // provider display name
    let voiceProfile: VoiceProfile? // Inworld speaker analytics when returned
    let wordTimestamps: [WordTimestamp]? // Gemini verbatim word-level timestamps when requested (nil otherwise, never invented)
}
struct WordTimestamp: Codable, Sendable, Equatable { let word: String; let startSeconds: Double; let endSeconds: Double }
```

---

## VoiceProfile

**File:** `TonoTap/Services/Transcription/TranscriptionProvider.swift`

```swift
struct VoiceProfile: Decodable, Sendable, Equatable {
    let age: [ClassLabel]
    let accent: [ClassLabel]
    let emotion: [ClassLabel]
    let vocalStyle: [ClassLabel]
    let pitch: [ClassLabel]
}
```

Each `ClassLabel` contains a `label` and `confidence` score. The model is intentionally decode-only because the app displays the latest analytics in memory and does not persist them to settings or history.

---

## LocalWhisperSettings

**File:** `TonoTap/Models/AppSettings.swift`

```swift
struct LocalWhisperSettings: Codable, Sendable {
    var selectedModelID: String = "large-v3-v20240930"
    var language: String = "en"          // ISO 639-1 code
}
```

Stored under the `"local_whisper"` key in `settings.json`. Defaults to `large-v3-v20240930` with English.

---

## WhisperModelManager.ModelInfo

**File:** `TonoTap/Services/Transcription/WhisperModelManager.swift`

```swift
struct ModelInfo: Identifiable, Sendable {
    let id: String
    let displayName: String
    let sizeLabel: String
    let arabicQuality: String
}
```

The full model catalog is defined as `WhisperModelManager.availableModels` (static). Five models are offered:

| `id` | `displayName` | `sizeLabel` | `arabicQuality` |
|------|--------------|------------|----------------|
| `large-v3-turbo` | Large V3 Turbo | ~1.6 GB | Excellent: recommended for Arabic |
| `large-v3` | Large V3 | ~6 GB | Best accuracy, slowest |
| `small` | Small | ~1 GB | Good: fast downloads |
| `base` | Base | ~300 MB | Fair: quick testing |
| `tiny` | Tiny | ~150 MB | Low: pipeline testing only |

---

## HistoryItem, TranscriptionAttempt, AudioAsset, HistoryItemViewModel

**Files:** `TonoTap/Models/HistoryItem.swift`, `TranscriptionAttempt.swift`, `AudioAsset.swift`, `TonoTap/ViewModels/HistoryItemViewModel.swift`, `TonoTap/Services/Audio/AudioAssetStoreProtocol.swift`

```swift
enum AudioSource: String, Codable, Sendable { case microphone, importedFile }
struct AudioAsset: Codable, Sendable, Identifiable, Equatable { let id: UUID; let source: AudioSource; let internalFileName: String; let originalFileName: String?; let durationSeconds: TimeInterval?; let byteSize: Int?; let createdAt: Date; let expiresAt: Date?; var isPendingProtected: Bool }
enum AttemptStatus: String, Codable, Sendable { case success, failed, pending, cancelled }
enum ProcessingOutcome: String, Codable, Sendable, Equatable { case notRequested, processed, unchanged, failedFallback }
struct WordTimestamp: Codable, Sendable, Equatable { let word: String; let startSeconds: Double; let endSeconds: Double }
struct TranscriptionAttempt: Codable, Sendable, Identifiable, Equatable { let id: UUID; let providerID: String; let modelName: String; let languageCode: String; let providerOptions: [String:String]; let applyTextProcessing: Bool; let rawText: String?; let processedText: String?; let authoritativeText: String?; let status: AttemptStatus; let failureReason: String?; let createdAt: Date; let durationMs: Int?; let wordTimestamps: [WordTimestamp]?; let processingOutcome: ProcessingOutcome? }
struct HistoryItem: Codable, Sendable, Identifiable, Equatable { let id: UUID; var audioAsset: AudioAsset?; var attempts: [TranscriptionAttempt]; var authoritativeAttemptID: UUID?; var createdAt: Date; func authoritativeAttempt() -> TranscriptionAttempt?; mutating func setAuthoritativeAttempt(id: UUID) }
@MainActor protocol AudioAssetStoreProtocol: Sendable { func exists(_ asset: AudioAsset) -> Bool; func url(for asset: AudioAsset) -> URL }
@MainActor struct HistoryItemViewModel: Sendable { let item: HistoryItem; let store: any AudioAssetStoreProtocol; let whisperAvailable: Bool; var isAudioAvailable: Bool; var audioUnavailableTooltip: String?; var chronologicalAttempts: [TranscriptionAttempt]; var authoritativePreview: String?; var canRetry: Bool; var canReTranscribe: Bool; var showsOfflineFallback: Bool }
```

`HistoryItem` groups by `AudioAsset.id`; `audioAsset == nil` or missing file keeps text but `HistoryItemViewModel.isAudioAvailable==false` disables Retry/Re-transcribe with `L10n.t("Audio unavailable", "الصوت غير متاح")`. `showsOfflineFallback` true only for failed cloud attempt/item when a WhisperKit model is downloaded. `HistoryStore.decodeHistory` handles legacy `[TranscriptionEntry]` fallback with metadata-only asset. Per-attempt text: `rawText` always persisted; `processedText` only when `applyTextProcessing==true` and processor returns distinct non-nil, `authoritativeText` resolves to processed when present else raw, `processingOutcome` records `notRequested`/`processed`/`unchanged`/`failedFallback` (backward-compatible `nil` for old history; pending/failed/cancelled never claim `processed`). `WordTimestamp` is optional per attempt, populated only by truthful Gemini parsing of official `steps[].content[].annotations[]` where `type=="word_info"` with `text`/`start_offset`/`end_offset` duration strings like `"0.100s"` (plain `output_text` or top-level `words`/`timestamps` never invent; any malformed word annotation fails closed → nil, all-or-nothing), validated by `TranscriptExporter` (all entries must be finite/nonnegative/`end>=start`/non-empty word or SRT/VTT disabled); old history decodes with nil timestamps. `TranscriptExporter` gates TXT/Markdown on authoritative text and SRT/VTT on validated timestamps, maps each format to correct `UTType` (txt→plainText, md/srt/vtt→filenameExtension), and uses one shared `NSSavePanel` helper. `TranscribeFile` export binds to stable `lastCompletedHistoryID/AttemptID` retained after active clear, never `.first`, so concurrent mic inserts do not affect completed file’s export.

## AppColors (Design Tokens)

**File:** `TonoTap/Utilities/DesignTokens.swift`

```swift
enum AppColors {
    static let brand       = Color(red: 0.051, green: 0.58,  blue: 0.533)  // #0D9488 teal
    static let brandLight  = Color(red: 0.082, green: 0.72,  blue: 0.651)  // #14B8A6
    static let brandAccent = Color(red: 0.976, green: 0.451, blue: 0.086)  // #F97316 orange
}
```

> **Rule:** Never use raw hex or `Color(red:green:blue:)` literals in view files. Always reference `AppColors.*`. This ensures a single point of truth for all colors.
