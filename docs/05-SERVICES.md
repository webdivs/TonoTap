# 05: Services

## AudioRecorder

**File:** `TonoTap/Services/Audio/AudioRecorder.swift`  
**Thread safety:** `@unchecked Sendable`, uses `NSLock` internally.

### Purpose
Captures microphone audio using `AVAudioEngine`, converts it to 16 kHz mono 16-bit PCM, and packages it as a WAV file.

### Key Parameters
| Parameter | Value |
|-----------|-------|
| Target sample rate | 16,000 Hz |
| Target channels | 1 (mono) |
| Target bit depth | Int16 (16-bit) |
| Buffer tap size | 4096 frames |

### API

```swift
func start() throws         // starts AVAudioEngine, installs tap
func stop() throws -> Data  // stops engine, converts + returns WAV Data
var onAudioLevel: ((Float) -> Void)?  // real-time RMS level, 0.0-1.0, ~15 FPS
var onPCMChunk: ((Data) -> Void)?     // 16 kHz mono PCM16, ~100 ms frames
```

### Audio Level Metering

`AudioRecorder` computes RMS level for each captured buffer using Apple's Accelerate framework (`vDSP_rmsqv`). This runs on the audio thread, inside the `installTap` callback:

```swift
vDSP_rmsqv(channelData[0], 1, &rms, frameCount)
let normalised = min(rms * 10, 1.0)   // speech RMS ~0.01-0.1 → scaled to 0-1
DispatchQueue.main.async { self.onAudioLevel?(normalised) }
```

When `stop()` is called the callback fires once with `0.0` to reset the overlay waveform.

### Internal Flow

**`start()`**
1. Lock checks `isRecording`: throws `alreadyRecording` if true.
2. Gets `inputNode` from `AVAudioEngine` and reads its hardware format.
3. Installs a tap that appends `AVAudioPCMBuffer` to `self.buffers` and fires `onAudioLevel`.
4. Starts the engine.

**`stop()`**
1. Lock sets `isRecording = false`.
2. Removes the tap, stops the engine.
3. Fires `onAudioLevel(0)` on main thread.
4. Concatenates all captured buffers.
5. Creates an `AVAudioConverter` from hardware format → 16 kHz mono Int16.
6. Converts each buffer, concatenates PCM bytes.
7. Calls `WAVBuilder.buildWAV(pcmData:sampleRate:channels:)` to wrap in WAV container.
8. Returns the `Data`.

### Error Types
```swift
enum AudioRecorderError: LocalizedError {
    case alreadyRecording
    case notRecording
    case engineSetupFailed(String)
    case conversionFailed(String)
}
```

## GeminiLiveSession

**File:** `Services/Transcription/GeminiLiveTranscriber.swift`

Uses `URLSessionWebSocketTask` with Gemini Live Transcribe. The microphone tap only enqueues PCM; JSON/base64/WebSocket work happens off that thread. It sends the documented setup and manual VAD messages, separates replaceable interim text from committed finals, sanitizes key-bearing URL errors, and never sends `audioStreamEnd`. The bilingual language selection expands to `languageCodes: ["ar-EG", "en-US"]`; Auto remains an empty array.

---

## AudioNormalizer

**File:** `TonoTap/Services/Audio/AudioNormalizer.swift`
**Thread safety:** Stateless `enum`, `Sendable`; decode/conversion runs off MainActor via `Task.detached`.

### Purpose
Normalizes imported audio files to the canonical format every provider already expects (signed little-endian PCM WAV, 16 kHz, mono, 16-bit, canonical 44-byte header) so microphone and imported paths converge before persistence and transcription.

### Supported inputs
`wav`, `mp3`, `m4a`, `aac`, `aiff`, `aif` (case-insensitive, validated via `validateExtension`).

### API
```swift
enum AudioNormalizerError: LocalizedError, Sendable { case unsupportedFormat(String), corruptFile(String), conversionFailed(String) }

enum AudioNormalizer {
    static let supportedExtensions: Set<String> = ["wav","mp3","m4a","aac","aiff","aif"]
    static let targetSampleRate: Double = 16000
    static let targetChannels: Int = 1
    static let targetBitsPerSample: Int = 16
    static func normalize(fileAt url: URL) async throws -> Data
    static func normalize(data: Data, fileExtension: String) async throws -> Data
    static func probeDurationSeconds(fileAt url: URL) throws -> TimeInterval
    static func validateExtension(_ ext: String) throws
    static func durationSeconds(forWAVData data: Data) -> TimeInterval?
}
```

### Behavior
- **Validation** is case-insensitive and actionable: unsupported throws `unsupportedFormat` naming the input/extension and listing `WAV, MP3, M4A, AAC, AIFF, AIF`. A supported-but-unreadable/corrupt file throws `corruptFile` (distinct case) with underlying `AVAudioFile` error.
- **Decode** uses `AVAudioFile(forReading:)` on the source, `AVAudioConverter(from: processingFormat, to: pcmFormatFloat32 16k mono)` with `sampleRateConverterQuality = .max` and `Mastering` algorithm, streaming via an `AVAudioConverterInputBlock` that reads 4096-frame chunks until `endOfStream` and drains remaining frames, all frames are collected (not a one-buffer truncation). Channel downmix and sample-rate conversion are handled by CoreAudio.
- **Encode** converts float32 [-1,1] to Int16 little-endian via clamped scaling and wraps with `WAVBuilder.buildWAV(pcmData:sampleRate:channels:)` to produce the canonical header.
- **Duration** probe returns `Double(file.length) / sampleRate` with finite non-negative guard; normalized WAV duration is parsed from its own header.
- **Non-blocking:** both `normalize` entry points hop to `Task.detached(priority: .userInitiated)` so callers on `@MainActor` do not block UI.

### MP3 fixture note
macOS AVFoundation decodes MP3 but cannot encode it deterministically (no `kAudioFormatMPEGLayer3` encoder via `AVAudioFile`/`afconvert`). Tests therefore decode a small checked-in MP3 fixture (0.5 s sine, base64 embedded, generated once via `ffmpeg -codec:a libmp3lame`) rather than encoding at test time. The decode/normalization path is fully exercised; the limitation is documented and no test is silently skipped. M4A/AAC decode similarly via embedded fixtures; AIFF/AIF via `AVAudioFile`-generated PCM fixtures.

## AudioAssetStore (imported entry point)

**File:** `TonoTap/Services/Audio/AudioAssetStore.swift` (`@MainActor`)

### Imported-audio persistence
```swift
func saveWAVData(_ data: Data, originalFileName: String?, source: AudioSource) throws -> AudioAsset  // microphone, synchronous, already canonical
func saveImportedAudio(fileAt url: URL) async throws -> AudioAsset  // imported, async, normalizes first
```

`saveImportedAudio(fileAt:)` calls `AudioNormalizer.normalize(fileAt:)` before persistence, then writes the normalized 44-byte WAV to `TonoTap/Recordings/rec_*.wav` and returns `AudioAsset(source: .importedFile, originalFileName: url.lastPathComponent, durationSeconds: headerDuration, byteSize: normalized.count)`.

**Why a separate `fileAt:` method instead of normalizing inside `saveWAVData`:** `Data` has no extension so validation cannot distinguish unsupported vs corrupt; microphone recordings are already canonical (re-normalizing would be wasteful); making `saveWAVData` async would churn every microphone call-site. The dedicated async method keeps the microphone path synchronous and keeps validation extension-aware.

### Provider contract
All transcription providers receive the same 16 kHz mono 16-bit PCM WAV regardless of original import format. `ProviderCapabilities` documents this contract: no per-provider branching or chunking is needed. Duration limits remain provider-specific via `maxDurationSeconds`.

## TranscribeFileCoordinator

**Files:** `TonoTap/Services/Transcription/TranscribeFileCoordinator.swift` (`@MainActor final class, ObservableObject`), wired by `TonoTap/App/AppState.swift`

### Purpose
Orchestrates one-file-at-a-time imported transcription while keeping history durable and job snapshots immutable. Extracted so `AppState` stays thin and orchestration order is behavior-testable via injected closures.

### Published state
`@Published var progress: TranscribeFileProgressState` (`idle`/`.normalizing`/`.preparing`/`.transcribing`/`.done`/`.failed(String)`/`.cancelled`), `@Published var resultText`, `@Published var errorMessage`, `activeJob`/`activeHistoryID`/`activePendingAttemptID`.

### Entry points (called by `AppState`)
```swift
@MainActor func transcribeFile(fileURL: URL, providerID: String, model: String, language: String, options: [String:String], applyTextProcessing: Bool) async
@MainActor func cancel() // cancels exact active job via engine.cancel, persists .cancelled, never touches microphone jobs
```

### Ordering
1. `saveImportedAudio(fileAt:)` via `AudioAssetStore` (normalize to canonical WAV). If it throws, surface `failed` without creating a fake `HistoryItem`.
2. Create `HistoryItem` with one `TranscriptionAttempt(status:.pending)` and `audioAsset.isPendingProtected = true`, insert at top of `transcriptionHistory`, `saveHistoryAtomically()`, survives navigation/restart before any network.
3. Create immutable `TranscriptionJob(audioAssetID, providerID, modelName, languageCode, providerOptions, applyTextProcessing)`.
4. `loadWAVData(for:)` then `engineRunner(job,data)` through shared `TranscriptionJobEngine` (never duplicates provider logic; `clipboardWriter` is no-op, `isDelayed` false, so imported completion never pastes; result viewer shows authoritative text, explicit Copy only).
5. Replace pending attempt in place with `result.attempt`, set `authoritativeAttemptID` on success and clear pending protection; on `failed` classify via `TransientErrorClassifier`: transient keeps protected and `retryRegistrar` registers with `RetryCoordinator`, permanent clears protection; on `cancelled` clear protection. Persist atomically. Transient remains pending-protected for `RetentionService`/`RetryCoordinator`. `cancel()` marks the exact pending attempt `.cancelled` and `engine.cancel(jobID)`.

Injection seams `saveImportedAudio`/`loadWAVData`/`getHistory`/`setHistory`/`saveHistory`/`engineRunner`/`engineCanceller`/`retryRegistrar`/`onLog` allow tests to verify ordering, cancellation isolation, and missing-key/incompatible blocking without real Keychain/network.

### AppState integration
`AppState` publishes `transcribeFileProgress`/`transcribeFileResult`/`transcribeFileError` mirroring the coordinator via `Combine` sinks, owns `transcribeFileEngine: TranscriptionJobEngine` built by `makeTranscribeFileEngine()` (factory via `ProviderRegistry`+`withEffectivePrompt`, no-paste), and exposes:
```swift
@MainActor func transcribeFile(fileURL: URL, providerID: String, model: String, language: String, options: [String:String], applyTextProcessing: Bool) async
@MainActor func cancelTranscribeFile()
```
`TranscriptionJobEngine` reuse keeps text-processing optionality and provider validation (Google >60s disabled with explanation containing both actual duration and 60s, no chunking) in one place.

## History Grouping and Retry/Re-transcribe

**Files:** `TonoTap/ViewModels/HistoryItemViewModel.swift` (`@MainActor struct`, pure selectors), `TonoTap/Services/Audio/AudioAssetStoreProtocol.swift` (`@MainActor protocol exists/url`), `TonoTap/App/AppState.swift` (`isAudioAvailable`, `retryFailedAttempt`, `reTranscribe`, `setAuthoritativeResult`, `transcribeOfflineWithWhisperKit`, `historyActionError`, `inFlightHistoryItemIDs`, `runHistoryAttempt` helper), `TonoTap/Services/Transcription/RetryCoordinator.swift` (`clearPending(exactMatchFor:)` exact snapshot)

### HistoryItemViewModel

```swift
@MainActor struct HistoryItemViewModel {
    let item: HistoryItem
    let store: any AudioAssetStoreProtocol
    let whisperAvailable: Bool
    var isAudioAvailable: Bool
    var audioUnavailableTooltip: String? // L10n.t("Audio unavailable", …) when nil/missing
    var chronologicalAttempts: [TranscriptionAttempt] // sorted by createdAt ascending
    var authoritativePreview: String?
    var canRetry: Bool // failed exists && audio available
    var canReTranscribe: Bool // audio available
    var showsOfflineFallback: Bool // failed cloud + whisperAvailable && audio available
    func canRetry(attempt:) -> Bool // failed + audio available
    func canUseAsAuthoritative(attempt:) -> Bool // success && not already authoritative
}
```

`audioAsset == nil` or missing file keeps text readable but disables Retry/Re-transcribe with localized tooltip. `showsOfflineFallback` true only for failed cloud attempt/item and a downloaded WhisperKit model; never for unavailable or local failures. `AudioAssetStore` is the production conformance; `MockAudioStore` lives only in `Tests/` for deterministic tests.

### AppState History Actions

```swift
@MainActor func isAudioAvailable(for item: HistoryItem) -> Bool
@MainActor func retryFailedAttempt(historyID: UUID, attemptID: UUID) async
@MainActor func reTranscribe(historyID: UUID, attemptID: UUID, providerID: String, model: String, language: String, options: [String:String], applyTextProcessing: Bool) async
@MainActor func setAuthoritativeResult(historyID: UUID, attemptID: UUID)
@MainActor func transcribeOfflineWithWhisperKit(historyID: UUID) async
```

All four run through the shared `TranscriptionJobEngine` path (no direct `transcriber.transcribe` calls, no `PasteService.pasteViaCmdV`, no automatic provider fallback, clipboardWriter no-op). Each validates retained audio existence and provider capability/key/model before creating a pending attempt. Missing audio/provider/key/incompatible returns actionable `L10n.t` error and does not create a fake pending or call the engine. Pending `TranscriptionAttempt(status:.pending)` is appended and `saveHistoryAtomically` persisted before any I/O; failure rolls back in-memory insertion and prevents engine call. Terminal persistence failure after engine does not claim success. Transient failures keep `isPendingProtected=true` and register with `RetryCoordinator`; success/permanent/cancel clear protection. Duplicate in-flight is item-wide via `inFlightHistoryItemIDs: Set<UUID>` (keyed by `historyID`); every action for that item is blocked until unwind, different items remain concurrent. Engine `onPersist` is empty for this path to avoid duplicate attempts; AppState replaces the exact pending slot with `result.attempt` (chronological, single replacement, no duplicate). Successful exact Retry becomes authoritative only when no successful authoritative existed before (explicit); re-transcribe and offline never auto-switch authoritative: `setAuthoritativeResult` is required. Successful manual exact retry clears only the exact matching `pending_jobs.json` snapshot via `RetryCoordinator.clearPending(exactMatchFor:)` (assetID+provider/model/language/options/applyTextProcessing) preserving unrelated; a cleared in-flight retry cannot be resurrected after its `engineRunner` await, but a future legitimate transient failure with the same snapshot remains allowed.

Narrow debug seams `historyAudioLoaderOverride`, `historyEngineRunnerOverride`, `providerAvailabilityOverride`, `whisperAvailabilityOverride` allow deterministic mock jobs without real keys/network/models.

## GroqTranscriber

**File:** `TonoTap/Services/Transcription/GroqTranscriber.swift`  
**Thread safety:** `Sendable` struct, all state is immutable.

### Purpose
Implements the `TranscriptionProvider` protocol by posting WAV audio to Groq's Whisper endpoint and returning the transcribed text.

### API Endpoint
```
POST https://api.groq.com/openai/v1/audio/transcriptions
Authorization: Bearer <api_key>
Content-Type: multipart/form-data; boundary=<uuid>
```

### Multipart Fields
| Field | Value |
|-------|-------|
| `file` | WAV binary, `filename="audio.wav"` |
| `model` | `whisper-large-v3` or `whisper-large-v3-turbo` |
| `language` | ISO 639-1 code (e.g. `ar`) |
| `temperature` | `0.0` |
| `response_format` | `json` |

### Error Handling
| HTTP Status | Error thrown |
|-------------|-------------|
| 401 | `TranscriptionError.serverError(401, ...)`: user-friendly "Invalid API key" message |
| Other 4xx | `TranscriptionError.serverError(code, ...)` |
| Network failure | `TranscriptionError.networkError(...)` |
| Bad JSON | `TranscriptionError.invalidResponse(...)` |

### API Key Handling
The key is trimmed of whitespace/newlines at the point of constructing the `Authorization` header, as a defensive measure against paste errors.

---

## TranscriptionProvider (Protocol)

**File:** `TonoTap/Services/Transcription/TranscriptionProvider.swift`

```swift
protocol TranscriptionProvider: Sendable {
    var providerID: String { get }     // unique stable ID e.g. "groq", "google"
    var displayName: String { get }
    var requiresNetwork: Bool { get }
    var requiresAPIKey: Bool { get }
    var supportedLanguages: [String] { get }
    var availableModels: [String] { get }

    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult
}
```

Implemented by `GroqTranscriber`, `GoogleSpeechTranscriber`, `InworldSTTTranscriber`, and `WhisperKitTranscriber`. Adding a new provider = new struct conforming to this protocol + one `ProviderDescriptor` appended to `ProviderRegistry.all`.

`TranscriptionResult` can optionally carry `VoiceProfile` analytics for providers that return speaker attributes. Existing providers leave this value nil.

---

## ProviderDescriptor

**File:** `TonoTap/Services/Transcription/ProviderDescriptor.swift`
**Type:** `struct`, `Identifiable`, `Sendable`

### Purpose
Lightweight metadata for a transcription provider. Carries display info, Keychain account name, available models, and a factory closure that builds the actual `TranscriptionProvider`.

### Definition
```swift
struct ProviderDescriptor: Identifiable, Sendable {
    let id: String                  // stable key used in settings.json e.g. "groq", "google"
    let displayName: String         // shown in UI e.g. "Groq Whisper"
    let iconName: String            // SF Symbol name e.g. "bolt.fill"
    let tagline: String             // one-line description shown in the provider card
    let keychainAccount: String     // key used in KeychainService.getAPIKey(for:)
    let availableModels: [String]
    let defaultModel: String
    let defaultLanguage: String
    let makeTranscriber: @Sendable (String, String, String) -> any TranscriptionProvider
    //                              apiKey  model   language
}
```

### Design Rule
No business logic in this struct. The `makeTranscriber` closure is defined in `ProviderRegistry` where the concrete types are known.

---

## ProviderRegistry

**File:** `TonoTap/Services/Transcription/ProviderRegistry.swift`
**Type:** `@MainActor final class`, singleton

### Purpose
Central registry of all transcription providers. The only place in the codebase that knows about concrete provider types.

### Registered Providers
| ID | Display Name | Keychain Account | Models |
|----|-------------|-----------------|--------|
| `"groq"` | Groq Whisper | `"api_key"` | `whisper-large-v3`, `whisper-large-v3-turbo` |
| `"elevenlabs"` | ElevenLabs Scribe | `"elevenlabs_api_key"` | `scribe_v3` (default, Nov 2026), `scribe_v2` (`scribe_v1` deprecated, migrates) |
| `"openai"` | OpenAI | `"openai_api_key"` | `gpt-transcribe` (default), `gpt-4o-transcribe`, `gpt-4o-mini-transcribe`, `whisper-1` (last three shut down 2027-02-26) |
| `"cohere"` | Cohere Transcribe | `"cohere_api_key"` | `cohere-transcribe-2.0` |
| `"azure-openai"` | Azure OpenAI | `"azure_openai_api_key"` | `gpt-transcribe` (deployment name) |
| `"azure-speech"` | Azure Speech | `"azure_speech_api_key"` | `MAI-Transcribe-2` |
| `"openrouter"` | OpenRouter | `"openrouter_api_key"` | `mistralai/voxtral-small-transcribe-3-0` |
| `"google"` | Google Speech | `"google_api_key"` | `latest_long`, `latest_short`, `command_and_search` |
| `"inworld"` | Inworld STT | `"inworld_api_key"` | `inworld/inworld-stt-1` |
| `"local-whisper"` | Local Whisper | none | WhisperKit local model catalog |

### API
```swift
let all: [ProviderDescriptor]                          // all providers in display order
func descriptor(for id: String) -> ProviderDescriptor  // lookup by ID, falls back to first
func makeTranscriber(for: ProviderDescriptor) -> (any TranscriptionProvider)?  // nil if no key stored
```

### Extensibility
To add another cloud provider: append one `ProviderDescriptor` to `all`, add per-provider settings if needed, and teach `ProviderConfigCard` how to bind its model/language fields.

---

## AzureOpenAITranscriber and AzureSpeechTranscriber

**Files:** `Services/Transcription/AzureOpenAITranscriber.swift` (also holds the shared `MultipartForm` encoder), `AzureSpeechTranscriber.swift`.

Both run on the user's own Azure resources and are billed to the Azure subscription. Each needs an endpoint (Providers > Azure resource, saved as `azure_openai.endpoint` / `azure_speech.endpoint`) plus a Keychain key. The endpoint reaches the descriptor factory through `AppSettings.connectionOptions(forProvider:)`, and it is part of the transcriber cache key.

- **Azure OpenAI:** `POST {endpoint}/openai/deployments/{deployment}/audio/transcriptions?api-version=2025-04-01-preview`, header `api-key`. The model picker lists deployment names (ours match the model names): gpt-transcribe, gpt-4o-mini-transcribe, whisper, gpt-4o-transcribe-diarize (adds `chunking_strategy=auto`), gpt-4o-transcribe. Fields come from `OpenAITranscriber.formFields`. The `/openai/v1/audio/transcriptions` path returned DeploymentNotFound. gpt-live-transcribe and gpt-realtime-whisper are realtime-only (REST: OperationNotSupported).
- **Azure Speech (fast transcription):** `POST {endpoint}/speechtotext/transcriptions:transcribe?api-version=2025-10-15`, header `Ocp-Apim-Subscription-Key`, multipart `audio` + `definition` JSON with `profanityFilterMode: None`.
  - `MAI-Transcribe-2` (default) and `MAI-Transcribe-2.5` (added Dec 2026; 1.5 was removed and migrates to the default): `enhancedMode {enabled, model}`; one locale at most, none for auto-detect. Only in some regions (East US works, Sweden Central does not).
  - `azure-speech-standard`: needs a locale for Arabic; auto sends `["ar-EG","en-US"]`. No punctuation. Works on the free F0 tier.
  - Response: `combinedPhrases[].text`, `durationMilliseconds`.
- Live check (opt-in): `TONOTAP_AZURE_E2E=1` with `AZURE_OPENAI_ENDPOINT/KEY` and `AZURE_SPEECH_ENDPOINT/KEY`, `swift test --filter AzureTranscriberTests`.

## OpenRouterTranscriber

**File:** `TonoTap/Services/Transcription/OpenRouterTranscriber.swift`

One OpenRouter key reaches several hosted speech-to-text models through the OpenAI-compatible `POST https://openrouter.ai/api/v1/audio/transcriptions` (multipart, `Authorization: Bearer`).

- Fields: `model`, `language` (ISO-639-1; omitted when the setting is `auto`), `temperature=0`, `response_format=json`, then the WAV `file`. There is no `prompt` field.
- Response: `{"text", "usage": {"seconds", "cost", ...}}`; only `text` is used.
- Models: 23 slugs in `OpenRouterTranscriber.models`, default `mistralai/voxtral-small-transcribe-3-0`. The list is every model from `GET /api/v1/models?output_modalities=transcription` that returned usable Arabic in a live test (Oct 2026, rechecked Nov 2026: Grok STT 2.0 replaced the removed 1.0, Nemotron 3.5 Transcribe added). Left out: OpenAI's models (OpenRouter's upstream still returns 401), NVIDIA Parakeet and Moondream Parakeet Ultra (no Arabic), Fish Audio Transcribe 1 Pro (speaker and sound tags leak into the text). Microsoft MAI-Transcribe 1.5 and 2 work but Azure often answers 429. Deepgram Nova-3 fails on auto-detect with Arabic, so pick a language for it.
- Adding a model: append its slug to `OpenRouterTranscriber.models` and give it a `ModelCatalog` entry (a test checks every slug has one).
- Prices are per second or per hour of audio depending on the model; the response's `usage.cost` is the real charge.
- Doubled spaces in the returned text (seen from hosted Whisper) are collapsed.
- Limit: 25 MB per upload (about 13 minutes of 16 kHz mono WAV).
- Optional `HTTP-Referer` and `X-Title` headers attribute usage to TonoTap on OpenRouter dashboards.
- Live check (opt-in): `TONOTAP_OPENROUTER_E2E=1 OPENROUTER_API_KEY=... swift test --filter OpenRouterTranscriberTests`.

## CohereTranscriber

**File:** `TonoTap/Services/Transcription/CohereTranscriber.swift`
**Type:** `struct`, `Sendable`

Uses Cohere's native Audio Transcriptions API:
```
POST https://api.cohere.com/v2/audio/transcriptions
Authorization: Bearer <COHERE_API_KEY>
```

The multipart request sends the chosen model (`cohere-transcribe-2.0` by default since Dec 2026, or `cohere-transcribe-arabic-07-2026`; anything else falls back to the default), an explicit required language (`ar` or `en`), then the 16 kHz WAV file. It accepts up to Cohere's API limits and returns the response `text` after trimming surrounding whitespace. The API key is stored only in Keychain under `"cohere_api_key"`.

---

## InworldSTTTranscriber

**File:** `TonoTap/Services/Transcription/InworldSTTTranscriber.swift`
**Type:** `struct`, `Sendable`

### Purpose
Implements `TranscriptionProvider` using Inworld's STT file API for TonoTap's current record-then-transcribe pipeline. The app records audio with the existing native `AudioRecorder`; after stop, it sends the complete WAV payload to Inworld's synchronous STT endpoint. This avoids treating a finished recording as a fake live WebSocket stream, which can leave the UI waiting on incomplete streaming results.

The WebSocket message code remains isolated in this service for a future true live microphone path where `AudioRecorder` emits buffers while recording. That live path should be wired separately from the existing providers because Inworld streaming has different lifecycle needs: connect before recording, send PCM chunks during recording, receive partials concurrently, then close the stream at stop.

### API Details
```
POST https://api.inworld.ai/stt/v1/transcribe
Authorization: Basic <INWORLD_API_KEY>
```

### Request Flow
1. Send a JSON payload containing `transcribeConfig`:
   - `modelId`: `inworld/inworld-stt-1`
   - `audioEncoding`: `LINEAR16`
   - `sampleRateHertz`: `16000`
   - `numberOfChannels`: `1`
   - `voiceProfileConfig`: enabled by settings
   - `inworldConfig.voiceProfileThreshold`: from settings
2. Attach `audioData.content` as base64-encoded WAV bytes.
3. Decode `transcription.transcript` and optional Voice Profile analytics from the response.

### Language Handling
`InworldProviderSettings.language == "auto"` omits the language field, allowing Inworld language detection. The settings UI also supports forcing `"ar"` or `"en"`.

### Voice Profile
When enabled, final transcription responses may include `VoiceProfile` data:

| Field | Meaning |
|-------|---------|
| `age` | Speaker age category |
| `accent` | Detected accent / locale |
| `emotion` | Vocal emotion |
| `vocalStyle` | Delivery style such as normal, whispering, shouting |
| `pitch` | Low / medium / high pitch |

The decoder accepts both camelCase and snake_case keys for response compatibility.

---

## GoogleSpeechTranscriber

**File:** `TonoTap/Services/Transcription/GoogleSpeechTranscriber.swift`
**Type:** `struct`, `Sendable`

### Purpose
Implements `TranscriptionProvider` using the Google Cloud Speech-to-Text REST API v1 (synchronous recognition).

### API Details
```
POST https://speech.googleapis.com/v1/speech:recognize?key=<API_KEY>
Content-Type: application/json
```

### Audio Format
Google Speech expects **raw LINEAR16 PCM**, not a WAV file. The 44-byte WAV header is stripped before base64 encoding:
```swift
let pcmData = audioData.count > 44 ? audioData.dropFirst(44) : audioData
let base64Audio = Data(pcmData).base64EncodedString()
```

### Language Codes
Uses **BCP-47** codes (e.g. `ar-SA`, `ar-EG`), not ISO 639-1 (`ar`). The Providers pane language picker shows the correct BCP-47 codes for Google.

### Supported Arabic Dialects
| Code | Region |
|------|--------|
| `ar-SA` | Saudi Arabia |
| `ar-EG` | Egypt |
| `ar-AE` | UAE |
| `ar-KW` | Kuwait |
| `ar-JO` | Jordan |
| `ar-IQ` | Iraq |
| `ar-MA` | Morocco |
| `ar-DZ` | Algeria |

### Error Handling
| HTTP Status | Meaning |
|-------------|---------|
| 400 | Bad request (e.g. wrong language code format) |
| 401 | Invalid API key |
| 403 | API not enabled on project or key restricted: check Google Cloud Console |

---

## HotkeyManager

**File:** `TonoTap/Services/Hotkey/HotkeyManager.swift`  
**Thread safety:** `@unchecked Sendable`, uses `NSLock`; runs on its own `Thread`.

### Purpose
Listens for a global keyboard shortcut across all applications using a `CGEvent` tap.

### Initialization
```swift
init?(hotkey: String, mode: HotkeyMode, onStart: () -> Void, onStop: () -> Void)
```
Returns `nil` if `KeyCodeMapping.parse(hotkey)` fails (invalid hotkey string).

### Internal Architecture
1. Creates a `CGEventTap` at `.cgSessionEventTap` (sees all key events system-wide).
2. Starts a dedicated `Thread` running a `CFRunLoop`: the event tap fires on this thread.
3. The C callback `hotkeyCallback` checks key code + modifier flags, then:
   - **Push-to-talk:** calls `onStart()` on `keyDown`, `onStop()` on `keyUp`.
   - **Toggle:** calls `onStart()` on first `keyDown`, `onStop()` on second.
4. Returns `nil` from the callback to consume the event (prevents it reaching other apps).

### Auto-reEnabling
If the system disables the event tap (`.tapDisabledByTimeout`, `.tapDisabledByUserInput`), `reEnableTap()` re-enables it. This can happen during heavy system load.

### Cleanup
`stop()` disables the tap, stops the `CFRunLoop`, and nils all references. Always call `stop()` before releasing the manager.

---

## KeyCodeMapping

**File:** `TonoTap/Services/Hotkey/KeyCodeMapping.swift`

### Purpose
Parses human-readable hotkey strings like `"F6"` or `"Ctrl+Shift+R"` into `(CGKeyCode, CGEventFlags)` tuples.

### Parse Rules
- Components are split by `+`
- All parts except the last are treated as modifiers
- The last part is the key
- Lookup is case-insensitive

### Supported Modifiers
| String | CGEventFlags |
|--------|-------------|
| `ctrl`, `control` | `.maskControl` |
| `shift` | `.maskShift` |
| `alt`, `option` | `.maskAlternate` |
| `cmd`, `command`, `meta` | `.maskCommand` |

### Supported Keys
- All letters A-Z
- Digits 0-9
- Function keys F1-F20
- Special keys: `space`, `return`, `enter`, `tab`, `escape`, `delete`, `backspace`, arrow keys, `home`, `end`, `pageup`, `pagedown`

---

## KeychainService

**File:** `TonoTap/Services/System/KeychainService.swift`

### Purpose
Stores API keys securely in the macOS Keychain using `kSecClassGenericPassword`. Supports per-provider keys via a parameterised `account` argument.

### Keychain Item Attributes
| Attribute | Value |
|-----------|-------|
| `kSecAttrService` | `com.webdivs.TonoTap` |
| `kSecAttrAccount` | provider-specific (see table below) |
| `kSecClass` | `kSecClassGenericPassword` |

### Per-Provider Accounts
| Provider | `kSecAttrAccount` value |
|----------|------------------------|
| Groq | `"api_key"` (legacy, unchanged) |
| Google Speech | `"google_api_key"` |
| Inworld STT | `"inworld_api_key"` |
| Cohere Transcribe Arabic | `"cohere_api_key"` |
| Future providers | choose a unique string |

### API
```swift
// Per-provider (preferred)
static func getAPIKey(for account: String) -> String?
static func setAPIKey(_ key: String, for account: String) -> Bool
static func deleteAPIKey(for account: String) -> Bool

// Legacy wrappers (Groq only: kept for backward compatibility)
static func getAPIKey() -> String?
static func setAPIKey(_ key: String) -> Bool
static func deleteAPIKey() -> Bool
```

### Whitespace Trimming
Both `setAPIKey` and `getAPIKey` trim `.whitespacesAndNewlines`. This prevents issues where users paste a key with a trailing newline from a terminal or text editor.

---

## RecordingOverlayManager

**File:** `TonoTap/Services/System/RecordingOverlayManager.swift`
**Thread safety:** `@MainActor`

### Purpose

Manages a floating `NSPanel` HUD that appears at the bottom-center of the screen when the pipeline is recording or processing. Never steals keyboard focus from the user's active app.

### Why NSPanel (not SwiftUI Window)

`NSPanel` with `.nonactivatingPanel` style is the only AppKit mechanism that:
- Never steals keyboard focus
- Stays visible when the app is inactive (LSUIElement apps lose SwiftUI windows on deactivation)
- Can join all Spaces and appear over fullscreen apps via `collectionBehavior`

### Panel Configuration

```swift
NSPanel(styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView], ...)
panel.level = .floating
panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
panel.isOpaque = false
panel.backgroundColor = .clear
panel.hidesOnDeactivate = false
panel.ignoresMouseEvents = true
```

### API

```swift
func show(state: PipelineState)     // creates panel if needed, positions, fades in
func hide()                          // fades out (0.2 s), then orders out
func updateAudioLevel(_ level: Float) // passes level to the SwiftUI view model
```

### Positioning

The panel is placed 60 pt above the bottom of `NSScreen.main?.visibleFrame` (respects the Dock). Repositioned on every `show()` call to handle screen changes.

```swift
let origin = NSPoint(
    x: screenFrame.midX - 220 / 2,
    y: screenFrame.minY + 60
)
```

### Lifecycle

`RecordingOverlayManager` is owned by `AppState` as a private `let` constant. `AppState` observes `pipeline.$state` via Combine and calls `show()/hide()` accordingly:

```
pipeline.state == .recording  → overlayManager.show(state: .recording)
pipeline.state == .processing → overlayManager.show(state: .processing)
pipeline.state == .idle/.error → overlayManager.hide()
```

---

## PermissionService

**File:** `TonoTap/Services/System/PermissionService.swift`

### Purpose
Checks and requests macOS system permissions.

### API
```swift
static var isAccessibilityGranted: Bool    // AXIsProcessTrusted()
static func requestAccessibility()         // AXIsProcessTrustedWithOptions(prompt: true)
static var isMicrophoneGranted: Bool       // AVCaptureDevice.authorizationStatus == .authorized
static func requestMicrophone() async -> Bool  // AVCaptureDevice.requestAccess
static var allPermissionsGranted: Bool     // both above
static func openSystemSettings()           // opens Privacy → Accessibility in System Settings
static func openMicrophoneSettings()       // opens Privacy → Microphone in System Settings
```

### System Settings URLs (macOS 13+/14+)
```
x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility
x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone
```

---

## ClipboardService

**File:** `TonoTap/Services/System/ClipboardService.swift`

Sets a string on the general `NSPasteboard`. Must be called from the main thread.

```swift
static func setText(_ text: String)
```

---

## PasteService

**File:** `TonoTap/Services/System/PasteService.swift`

Simulates a `Cmd+V` key event to paste the clipboard content into the focused application.

```swift
static func pasteViaCmdV()
```

Uses `CGEvent` to inject key-down and key-up events for the `V` key with the Command modifier. Requires Accessibility permission.

---

## WhisperModelManager

**File:** `TonoTap/Services/Transcription/WhisperModelManager.swift`
**Type:** `@MainActor final class`, `ObservableObject`

### Purpose
Manages the lifecycle of on-device WhisperKit models: listing available models, downloading from HuggingFace, tracking download progress, deleting, and querying disk usage.

### Model Storage
Models are stored in `~/Library/Application Support/TonoTap/WhisperModels/`. The directory is created on init if it does not exist. WhisperKit names model folders `openai_whisper-{modelID}/`.

### ModelInfo
```swift
struct ModelInfo: Identifiable, Sendable {
    let id: String          // short key used in settings, e.g. "large-v3-turbo"
    let variantID: String   // exact HuggingFace folder name, e.g. "openai_whisper-large-v3-turbo_turbo"
    let displayName: String // e.g. "Large V3 Turbo"
    let sizeLabel: String   // e.g. "~1.6 GB"
    let arabicQuality: String // e.g. "Excellent: recommended for Arabic"
}
```

`variantID` is separate from `id` because the HuggingFace folder names do not always match the short model identifiers. `refreshDownloadedModels`, `modelPath`, and `deleteModel` all use `variantID` when constructing paths.

### Cache Path

Models are stored at:
```
{downloadBase}/models/argmaxinc/whisperkit-coreml/{variantID}/
```

The `whisperKitCacheDirectory` computed property returns this URL. It is used internally by `refreshDownloadedModels`, `modelPath`, and `deleteModel` to ensure path resolution is consistent.

### Model Catalog (static)
Ordered by benchmark performance (best first):

| ID | variantID | Display Name | Size | Arabic Quality |
|----|-----------|-------------|------|---------------|
| `large-v3-turbo` | `openai_whisper-large-v3-turbo_turbo` | Large V3 Turbo | ~1.6 GB | Excellent: recommended for Arabic |
| `large-v3` | `openai_whisper-large-v3` | Large V3 | ~6 GB | Best accuracy, slowest |
| `small` | `openai_whisper-small` | Small | ~1 GB | Good: fast downloads |
| `base` | `openai_whisper-base` | Base | ~300 MB | Fair: quick testing |
| `tiny` | `openai_whisper-tiny` | Tiny | ~150 MB | Low: pipeline testing only |

ANE pre-compiled variants (632 MB / 626 MB) are also registered for machines where the ANE path is preferred.

### Published State
```swift
@Published var downloadedModelIDs: Set<String>
@Published var downloadProgress: Double        // 0.0-1.0 via fractionCompleted callback
@Published var isDownloading: Bool
@Published var downloadingModelID: String?
@Published var downloadError: String?
```

### API
```swift
func refreshDownloadedModels()                   // scans whisperKitCacheDirectory, updates downloadedModelIDs
func downloadModel(_ modelID: String) async      // uses WhisperKit.download(variant:downloadBase:progressCallback:)
func deleteModel(_ modelID: String)              // removes variantID folder from cache path
func modelPath(for modelID: String) -> String?   // nil if not downloaded; uses variantID
func modelDiskSize(for modelID: String) -> Int64? // nil if not downloaded
```

Download progress is reported in real time via `WhisperKit.download`'s `progressCallback`, which receives a `Progress` object; `fractionCompleted` is published to `downloadProgress`.

---

## WhisperKitTranscriber

**File:** `TonoTap/Services/Transcription/WhisperKitTranscriber.swift`
**Type:** `final class`, `TranscriptionProvider`, `@unchecked Sendable`

### Purpose
Implements `TranscriptionProvider` using WhisperKit for fully on-device transcription. No network access required after model download.

### Thread Safety
The `WhisperKit` pipeline instance is lazily loaded and protected by an `NSLock`. The class is `@unchecked Sendable` because `WhisperKit` itself is thread-safe and the mutable `whisperKit` property is guarded by the lock.

### Compute Units: cpuAndGPU

All three compute unit slots are forced to `cpuAndGPU` (the prefill slot was removed in argmax-oss-swift 1.0) via an explicit `ModelComputeOptions`:

```swift
ModelComputeOptions(
    melCompute: .cpuAndGPU,
    audioEncoderCompute: .cpuAndGPU,
    textDecoderCompute: .cpuAndGPU
)
```

**Why:** The default `cpuAndNeuralEngine` triggers a one-time 60-150 s ANE JIT-compilation of the 1.2 GB AudioEncoder CoreML model on cold start. `cpuAndGPU` bypasses this, reducing cold load to ~21 s. `prewarm` is also disabled to avoid a redundant warm-up pass.

### `preload()` Method

```swift
public func preload() async throws
```

Eagerly loads the WhisperKit pipeline without transcribing. Called by `AppState` in a background `Task` immediately after the pipeline starts, so the model is ready before the user first presses the hotkey. `AppState.isLocalModelLoading` reflects whether preloading is still in progress.

### Lazy Pipeline Loading
The `WhisperKit` pipeline is not loaded at init time: it is loaded on the first call to `transcribe()` (or via `preload()`). This means:
- App startup is fast (no model loading delay)
- The **first transcription** after app launch will be slower (~3.6 s including model load)
- Subsequent transcriptions reuse the loaded pipeline (~1.2 s warm)

### WAV → Float Conversion
Strips the 44-byte RIFF WAV header, then maps each `Int16` PCM sample to `Float` in `[-1.0, 1.0]`:
```
floats[i] = Float(int16Buffer[i]) / Float(Int16.max)
```
This is the format WhisperKit's `transcribe(audioArray:)` expects.

### Decoding Options
```swift
DecodingOptions(
    language: language,    // ISO 639-1, e.g. "ar"
    temperature: 0.0,      // deterministic output
    detectLanguage: false  // explicit language set by user
)
```

### Provider Properties
| Property | Value |
|----------|-------|
| `providerID` | `"local-whisper"` |
| `displayName` | `"Local Whisper"` |
| `requiresNetwork` | `false` |
| `requiresAPIKey` | `false` |
| `availableModels` | `["large-v3-turbo", "large-v3", "small", "base", "tiny"]` |
