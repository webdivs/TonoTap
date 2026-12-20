# 10: Developer Guide

## Prerequisites

| Tool | Version | Notes |
|------|---------|-------|
| Xcode | 15.0+ | Required for macOS 14 SDK |
| Swift | 5.9+ | Bundled with Xcode |
| macOS | 14.0+ | Build host must also be Sonoma+ |

### SPM Dependencies

| Package | Version | Purpose |
|---------|---------|---------|
| [argmax-oss-swift](https://github.com/argmaxinc/argmax-oss-swift) (product `WhisperKit`) | ≥ 1.1.1 | On-device transcription via Apple Neural Engine |

WhisperKit transitively pulls in `swift-transformers` and other dependencies. First `swift package resolve` after cloning may take 1-2 minutes.

---

## Clone and Build

```bash
git clone <repo-url>
cd TonoTap

# Build (debug)
swift build

# Run
swift run

# Run tests
swift test

# Open in Xcode
open Package.swift
```

---

## Project Structure

```
TonoTap/
├── Package.swift                        ← SPM manifest (macOS 14 target)
├── docs/                                ← All documentation
├── TonoTap/                 ← Main target sources
│   ├── App/
│   │   ├── TonoTapApp.swift ← @main, scenes, AppDelegate
│   │   └── AppState.swift               ← Global observable state
│   ├── Models/
│   │   ├── AppSettings.swift            ← Codable settings, persistence
│   │   ├── HotkeyMode.swift             ← pushToTalk / toggle enum
│   │   └── Latency.swift                ← Timing measurement struct
│   ├── Pipeline/
│   │   ├── DictationPipeline.swift      ← Core orchestrator
│   │   └── Stopwatch.swift              ← Named timestamp utility
│   ├── Services/
│   │   ├── Audio/
│   │   │   └── AudioRecorder.swift      ← AVAudioEngine capture + WAV encoding
│   │   ├── Hotkey/
│   │   │   ├── HotkeyManager.swift      ← CGEvent tap
│   │   │   └── KeyCodeMapping.swift     ← Hotkey string parser
│   │   ├── System/
│   │   │   ├── ClipboardService.swift   ← NSPasteboard.setString
│   │   │   ├── KeychainService.swift    ← Keychain CRUD for API key
│   │   │   ├── PasteService.swift       ← CGEvent Cmd+V simulation
│   │   │   └── PermissionService.swift  ← Accessibility + Microphone checks
│   │   └── Transcription/
│   │       ├── GroqTranscriber.swift    ← Groq API client
│   │       ├── GoogleSpeechTranscriber.swift ← Google Speech API client
│   │       ├── InworldSTTTranscriber.swift ← Inworld WebSocket STT + Voice Profile
│   │       ├── CohereTranscriber.swift      ← Cohere Arabic audio transcription API
│   │       ├── WhisperKitTranscriber.swift ← On-device WhisperKit provider
│   │       └── TranscriptionProvider.swift ← Protocol + error/result types
│   ├── Utilities/
│   │   ├── DesignTokens.swift           ← AppColors (brand, brandLight, brandAccent)
│   │   └── WAVBuilder.swift             ← PCM → WAV Data builder
│   └── Views/
│       ├── Settings/                    ← Settings panes (split from SettingsView.swift)
│       │   ├── SettingsView.swift       ← Root NavigationSplitView + tab enum
│       │   ├── GeneralSettingsPane.swift← Hotkey, overlay, auto-stop, output, permissions
│       │   ├── ProvidersPane.swift      ← Provider picker + per-provider config cards
│       │   ├── ProviderConfigCard.swift ← Generic API-key provider card
│       │   ├── LocalWhisperProviderCard.swift ← WhisperKit model download/select UI
│       │   ├── LogPane.swift            ← Activity log viewer
│       │   └── Shared/
│       │       ├── SettingsCard.swift   ← Card container component
│       │       ├── SettingsRow.swift    ← Label+control row component
│       │       └── ProviderPickerButton.swift ← Provider selector button
│       ├── HistoryPane.swift            ← Transcription history list + audio export
│       ├── LanguageSwitcherView.swift   ← AR/EN toggle in menu bar popover
│       ├── MenuBarView.swift            ← Menu popup, DictateButton, WaveformView
│       ├── PermissionsView.swift        ← Onboarding permissions UI
│       └── RecordingOverlayView.swift   ← Floating HUD overlay during recording
└── Tests/
    └── TonoTapTests/
        ├── AppSettingsTests.swift
        ├── KeyCodeMappingTests.swift
        ├── LatencyTests.swift
        └── StopwatchTests.swift
```

---

## Naming Conventions

| Category | Convention | Example |
|----------|-----------|---------|
| Types | `UpperCamelCase` | `DictationPipeline`, `AppColors` |
| Properties & methods | `lowerCamelCase` | `startRecording()`, `apiKeyIsStored` |
| Enum cases | `lowerCamelCase` | `.pushToTalk`, `.idle` |
| Constants | `lowerCamelCase` or `UPPER_SNAKE` for C | `minimumRecordingSeconds` |
| Files | Match the primary type | `DictationPipeline.swift` |
| MARK comments | `// MARK: - Section Name` | `// MARK: - Recording Flow` |

---

## Code Conventions

### Always use `@MainActor` for UI state
```swift
@MainActor
final class AppState: ObservableObject { ... }
```
Do not call `DispatchQueue.main.async` inside `@MainActor` types: use `await MainActor.run` from within tasks.

### Use `AppColors.*` for all colors
```swift
// ✅ Correct
.foregroundStyle(AppColors.brand)
.tint(AppColors.brand)

// ❌ Wrong: raw color literal
.foregroundStyle(Color(red: 0.051, green: 0.58, blue: 0.533))
```

### Trim API keys everywhere
```swift
let key = rawKey?.trimmingCharacters(in: .whitespacesAndNewlines)
```
This must be done at every read/write point of the API key.

### Callbacks before `start()`
When setting up the pipeline, always assign `onLog` and `onError` callbacks **before** calling `start()` to ensure no events are missed:
```swift
newPipeline.onLog = { ... }
newPipeline.onError = { ... }
// wire Combine subscriptions...
newPipeline.start(...)
```

### SwiftUI color qualifications
When using `AppColors.*` as `ShapeStyle` arguments (e.g., `foregroundStyle`), always write the full type:
```swift
.foregroundStyle(AppColors.brand)   // ✅: explicit Color reference
.foregroundStyle(.brand)            // ❌: fails type inference through ShapeStyle
```

---

## Adding a New Transcription Provider

1. Create a new file in `Services/Transcription/`
2. Implement `TranscriptionProvider`:
```swift
struct MyTranscriber: TranscriptionProvider {
    var displayName: String { "My Provider" }
    var requiresNetwork: Bool { true }
    var requiresAPIKey: Bool { true }
    var supportedLanguages: [String] { ["ar", "en"] }
    var availableModels: [String] { ["my-model"] }

    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
        // implementation
    }
}
```
3. Append a `ProviderDescriptor` to `ProviderRegistry.all` with your provider's metadata and a `makeTranscriber` factory closure.
4. If the provider is local (no API key), add a custom card in `ProvidersPane` following the `LocalWhisperProviderCard` pattern.
5. Add corresponding settings to `AppSettings` and update `activeModel`/`activeLanguage` computed helpers.

### Adding a Local (On-Device) Provider

`WhisperKitTranscriber` is the reference implementation for local providers. Key patterns:
- `requiresAPIKey = false`, `requiresNetwork = false`
- Lazy pipeline load protected by `NSLock`: first transcription is slower
- Audio arrives as WAV `Data`; strip the 44-byte header and normalize `Int16` → `Float` before passing to the inference engine
- Use `@unchecked Sendable` when the underlying engine is thread-safe but not formally `Sendable`

---

## Adding a New Setting

1. Add the property to `AppSettings` with a default value.
2. Add the coding key to `AppSettings.CodingKeys` (snake_case for JSON).
3. Add a UI control in `GeneralSettingsPane` inside an existing or new `SettingsCard`.
4. Pass the setting to the pipeline via `AppState.startPipeline()` if it affects runtime behaviour.
5. Update `docs/06-MODELS.md` and `docs/07-VIEWS-AND-UI.md`.

---

## Running Tests

```bash
swift test
```

Test files:
| File | What it tests |
|------|--------------|
| `AppSettingsTests.swift` | Load/save round-trip, default values (`audio_retention` 7d, `storage_limit` 2GB, `auto_retry_enabled` false, `gemini` defaults) |
| `AudioAssetStoreTests.swift` | Atomic history write, expired-audio keeps text, storage-limit skips pending, asset validation |
| `ProviderCapabilitiesTests.swift` | `google` 61s incompatible / `google-gemini` long ok / offline `requiresNetwork` false / no chunking |
| `GeminiTranscriberTests.swift` / `GeminiLiveTranscriberTests.swift` | Separate `gemini_api_key`, unary Files lifecycle, Live event parsing/model isolation/fallback gating |
| `AudioNormalizerTests.swift` | WAV passthrough, MP3/M4A/AAC/AIFF→16k mono, unsupported/corrupt errors |
| `TranscriptionJobEngineTests.swift` | Immutable snapshot, delayed copies but never pastes, processing off preserves raw, validation before network |
| `RetryCoordinatorTests.swift` | Auto-retry off ignores restore, once-only transient, permanent never retries, survives restart |
| `TranscribeFileViewModelTests.swift` | One-file-at-a-time, capability filtering, Gemini snapshot, preview |
| `HistoryGroupingTests.swift` | Retry exact snapshot, Re-transcribe new attempt, audio unavailable disables, authoritative selection |
| `TranscriptExportTests.swift` | SRT/VTT gated on validated `wordTimestamps`, TXT/Markdown always, authoritative governs copy |
| `VoiceProfileTests.swift` | Inworld Voice Profile response decoding |
| `CohereTranscriberTests.swift` | Cohere request shape, exact model, decoding, registry metadata |
| `KeyCodeMappingTests.swift` | Hotkey string parsing, modifier combinations |
| `LatencyTests.swift` | `Latency.formatted` output |
| `StopwatchTests.swift` | Mark/delta timing accuracy |

---

## Release Build

The release script builds an Apple Silicon binary (`arm64` only), packages it into an `.app` bundle, copies the icon, signs with hardened runtime + entitlements, and wraps it in a DMG. Do not add `x86_64` unless explicitly requested:

```bash
TONOTAP_TEAM_ID=YOUR_TEAM_ID ./scripts/build.sh   # distributable
./scripts/build.sh                               # ad-hoc, local use
# Output: .build/release/TonoTap-<version>.dmg
```

Signing depends on `TONOTAP_TEAM_ID`. Set it to your Apple team id to sign with that team's `Developer ID Application` identity; the script stops before building if the identity is missing. Use this for any build you give to other people: a stable identity lets macOS keep Keychain and permission grants across updates. Without the variable the app is ad-hoc signed, which is fine for your own machine, but macOS asks for Microphone and Accessibility again after each rebuild.

**Entitlements** (`TonoTap.entitlements`): required for hardened runtime:

| Entitlement | Why |
|-------------|-----|
| `com.apple.security.device.audio-input` | Microphone: without this, macOS silently blocks mic and the app never appears in System Settings → Microphone |
| `com.apple.security.network.client` | Outbound HTTPS/WSS to cloud transcription APIs, including Cohere |

> **Critical:** Never sign a release build with `--options runtime` without passing `--entitlements TonoTap.entitlements`. The mic permission dialog will never appear.

To notarize (requires Apple Developer account):
```bash
xcrun notarytool submit ".build/release/TonoTap-<version>.dmg" \
  --apple-id YOUR_APPLE_ID --team-id YOUR_TEAM_ID \
  --password YOUR_APP_SPECIFIC_PASSWORD --wait
xcrun stapler staple ".build/release/TonoTap-<version>.dmg"
```

---

## App Support Paths

All user data lives under `~/Library/Application Support/TonoTap/`:

| Path | Content |
|------|---------|
| `TonoTap/settings.json` | App settings (hotkey, provider, language, `audio_retention`, `storage_limit`, `auto_retry_enabled`, `gemini` …) |
| `TonoTap/history.json` | `[HistoryItem]` (grouped by `AudioAsset`, `TranscriptionAttempt` with `rawText`/`processedText`/`authoritativeText`/`processingOutcome`/`wordTimestamps`): atomically written via `history.json.tmp` → `replaceItem`, legacy `[TranscriptionEntry]` auto-migrated |
| `TonoTap/pending_jobs.json` | `RetryCoordinator` pending `TranscriptionJob` records (survives restart, retrieved before auto-retry; `auto_retry_enabled` default false) |
| `TonoTap/Recordings/` | `rec_*.wav` 16 kHz mono 16-bit PCM WAV (canonical for all providers; imported via `AudioNormalizer`), pending-protected `isPendingProtected` excluded from retention/storage cleanup |
| `TonoTap/WhisperModels/` | Downloaded WhisperKit models (~800 MB each) |

Every path comes from `Utilities/AppPaths.swift`. Under XCTest the folder is a temp directory, so tests never touch real data. A debug build started with `TONOTAP_DEBUG_KEEP_LAST_RECORDING=1` also keeps the latest recording here as `last_recording.wav`. It is off by default, release builds never write it, and neither the retention setting nor Delete All removes it. The gated end-to-end tests upload the WAV you name in `TONOTAP_E2E_AUDIO`, never a file they pick themselves.

---

## Debugging Tips

- **Activity Log** (Settings → Activity Log) is the fastest way to understand what the pipeline is doing.
- **Menu bar icon** changes state: circle = idle, record circle = recording, hourglass = transcribing.
- If the hotkey isn't working: check Accessibility permission (the CGEvent tap silently fails without it).
- If audio isn't captured: check Microphone permission. In a release build, verify `TonoTap.entitlements` was passed to `codesign`.
- If the API key is rejected: use **Test Key** to isolate, the test sends a 100 ms silent WAV and checks for a 401 response.
- Use `Console.app` and filter on subsystem `com.webdivs.TonoTap` for system-level logs from `HotkeyManager` and `AppSettings`.

---

## Documentation Workflow

When making any change:
1. Run the code and verify it works
2. Add a line to `CHANGELOG.md` under "Unreleased" for anything a user would notice
3. Update any doc that describes the area you changed (e.g., if you change a view, update `07-VIEWS-AND-UI.md`)
4. Update `docs/README.md` if a new guide was added
