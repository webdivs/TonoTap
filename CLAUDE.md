# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

> Product, Swift package, target, source folder, binary and `.app` bundle are all named **TonoTap** (`com.webdivs.TonoTap`). The version lives in `Info.plist`: bump `CFBundleVersion` on every user-visible fix so crash logs identify the running build.

## Project Summary

Native macOS dictation app in Swift/SwiftUI. Records audio via AVAudioEngine, transcribes with one of **eleven** pluggable providers (Groq Whisper, ElevenLabs Scribe, OpenAI, Cohere Transcribe, OpenRouter (23 hosted models), Azure OpenAI, Azure Speech (MAI-Transcribe), Google Cloud Speech, Google Gemini Transcribe (recorded + Live), Inworld STT, or on-device WhisperKit), and pastes the result into the focused app via CGEvent Cmd+V simulation. Lives in the menu bar **and** the Dock (regular activation app), with a main window (sidebar: Library, History, Transcribe File; Settings, General, Providers, Processing; Diagnostics, Activity Log), recording overlay, A/B comparison chooser, transcription history, output post-processing, and bilingual (English/Arabic RTL) UI.

## Build / Run / Test

```bash
swift run                                   # Debug run (binary: TonoTap)
swift build && .build/debug/TonoTap
swift test                                  # full suite; tests use a temp data folder and never touch the Keychain
swift test --filter AppSettingsTests        # single test class
swift test --filter KeyCodeMappingTests/testParseFunctionKeys   # single test
./scripts/build.sh                          # Apple Silicon release → TonoTap.app → DMG
swift format format -i -r --configuration .swift-format TonoTap Tests Package.swift     # format (CI lints with --strict)
```

- **No Xcode project**: pure Swift Package Manager. Build with `swift build`, never `xcodebuild`.
- **`swift build` is the source of truth.** SourceKit/LSP shows false "Cannot find type" errors for cross-module references in test files; ignore them.
- `scripts/build.sh` builds Apple Silicon only (`--arch arm64`), resolves SwiftPM's active release binary path, then copies it into the bundle and signs with `TonoTap.entitlements`. With `TONOTAP_TEAM_ID=<Apple team id>` it signs with that team's `Developer ID Application` identity and stops if the identity is missing (use this for builds you distribute). Without it, the build is ad-hoc signed for local use. Do not add `x86_64` or restore a universal build unless the maintainer asks.

## Architecture

The dictation flow is a one-way pipeline; understanding it requires reading across `App/`, `Pipeline/`, and `Services/`.

**Pipeline (`Pipeline/DictationPipeline.swift` + `DictationPipeline+Transcription.swift` for the job-engine/A-B paths + `DictationPipeline+GeminiLive.swift`)**: the orchestrator, a `@MainActor ObservableObject` exposing `PipelineState` (`.idle/.recording/.processing/.error`). On hotkey/button start: `AudioRecorder` begins capture; on stop it returns WAV `Data`, which is handed to the active `TranscriptionProvider.transcribe(...)` on a background `Task`. The result text is put on the pasteboard (`ClipboardService`) and pasted (`PasteService.pasteViaCmdV`) unless the user chose copy-only. It reports back through closures: `onLog`, `onError`, `onAudioLevel`, `onTranscription`, `onTranscriptionWithAudio`, `onVoiceProfile`. A `Stopwatch` records record/transcribe/paste marks → `Latency`. Also handles silence-auto-stop, low-mic warnings, optional system-audio muting while recording, and sound feedback.

**State (`App/AppState.swift`, split by concern into `AppState+History`, `+HistoryAttempts`, `+Jobs`, `+Pipeline`, `+TranscribeFile` extensions)**: `@MainActor` central store. Stored properties must stay in `AppState.swift`; members shared across the extension files are `internal`, not `private`. Owns `AppSettings`, the activity `LogEntry` stream, transcription `History`, and the **cached transcriber**. The transcriber is cached by `settings.activeTranscriberCacheKey` so WhisperKit (and Inworld voice-profile config) survive settings saves and are only rebuilt on a real provider/model change. Uses `ServiceManagement` (`SMAppService`) for launch-at-login.

**App entry (`App/TonoTapApp.swift`)**: `@main` SwiftUI `App` with `MenuBarExtra` in **`.menu` style** (HIG: menu, not popover) + a singleton `Window("TonoTap", id: "settings")` + `Window("Permissions", id: "permissions")`. An `AppDelegate` keeps the app alive after the last window closes (`applicationShouldTerminateAfterLastWindowClosed → false`), re-opens the main window on Dock re-click, and posts notifications to open windows ~0.4s after launch (waits for SwiftUI scenes to register). The menu-bar label shows a mic icon + active language badge (`AR`/`EN`/`AUTO`).

**UI design system (`Utilities/DesignTokens.swift`, `Views/Shared/DeskShell.swift`)**: desktop shell. Hidden title bar, flat sidebar on the canvas (icon rail below 1000 pt), one content panel whose header holds the title, a sub line and the Dictate button. One accent colour (`AppColors.brand`, teal); no Liquid Glass anywhere (the `appGlass` helpers now draw flat). Settings pages use `DeskForm` + `DeskPicker` so cards line up with the header (the grouped `Form` caps width at ~703 pt). Debug builds take `TONOTAP_DEBUG_*` switches (`Utilities/DebugFlags.swift`) for read-only visual checks and window snapshots. Details: `docs/07-VIEWS-AND-UI.md`.

**Provider system** (the extensibility seam):
- `Services/Transcription/TranscriptionProvider.swift`: protocol: `transcribe(audioData:model:language:) async throws -> TranscriptionResult`. Also defines `VoiceProfile` (Inworld speaker analysis: age/accent/emotion/vocalStyle/pitch).
- `ProviderDescriptor.swift`: `Identifiable, Sendable` metadata (id, displayName, icon, tagline, keychain account, models, defaults) + a `makeTranscriber` factory closure.
- `ProviderRegistry.shared.all`: `@MainActor` ordered list of all eleven descriptors. `makeTranscriber(for:settings:)` returns `nil` when a cloud provider has no Keychain key or the local model isn't downloaded.
- **To add a provider:** write a struct conforming to `TranscriptionProvider`, then append **one** `ProviderDescriptor` to `ProviderRegistry.all`. Nothing else changes.

**Localization (`Utilities/L10n.swift`)**: hand-rolled bilingual layer (no `.xcstrings`; `Bundle.module` is fragile in the custom `.app` assembly). Every UI string is declared inline in both languages: `L10n.t("History", "السجلّ")`. `L10n.lang` syncs with `AppSettings.uiLanguage` (switcher in General → App); root views apply `\.layoutDirection` + `\.locale` for RTL. Log messages stay English. `Utilities/ModelCatalog.swift` maps raw model IDs to friendly bilingual names/hints for pickers.

**Output processing (`Services/Processing/PostProcessor.swift`, `Models/ReplacementRule.swift`)**: after transcription the pipeline applies `TextReplacer` (user dictionary rules) then an optional LLM pass (`PostProcessor` on Groq chat completions, reusing the Groq key; modes: cleanup / translate→EN / prompt-polish, defined in `Models/PostProcessing.swift`). LLM failure falls back to the raw transcript: pasting is never blocked. The pre-processing transcript is kept as `TranscriptionEntry.rawText`. These settings apply live (pipeline snapshots settings per recording: no restart).

**Multi-hotkey (`Services/Hotkey/HotkeyManager.swift`)**: one CGEventTap matches multiple bindings (id + combo); the pipeline maps binding ids to language overrides (secondary hotkey dictates English for that session only). Overlap rule: a modifier-only TOGGLE combo fires on modifier release and is suppressed if a keyed combo consumed that hold, so Ctrl+Alt and Ctrl+Alt+E coexist.

**A/B comparison**: when `abCompareEnabled`, the pipeline transcribes with the active and `abSecondProviderID` providers concurrently and fires `onComparisonReady`. The secondary transcriber carries its OWN model + language (`settings.model(forProvider:)` / `language(forProvider:)`, adapted via `DictationPipeline.adaptLanguage` for Google's BCP-47), sending an empty or foreign model name to the second API returns 404; `ComparisonWindowManager` (non-activating floating panel) lets the user pick, AppState pastes the pick, counts wins in `settings.abWins`, and runs the LLM pass on the chosen text only.

**Settings (`Models/AppSettings.swift`)**: `Codable` struct persisted as pretty-printed, sorted-key JSON at `~/Library/Application Support/TonoTap/settings.json` (snake_case keys via `CodingKeys`). Holds per-provider sub-structs (`groq`/`google`/`inworld`/`localWhisper`) plus global hotkey, overlay, behaviour (paste-vs-copy, silence timeout, launch-at-login, sound, mute-while-recording) settings. Every field decodes defensively with `decodeIfPresent ?? default` so old/partial JSON never fails. Computed helpers (`activeModel`, `activeLanguage`, `activeLanguageDisplay`, `activeTranscriberCacheKey`) resolve the active provider.

## Key Constraints (do not break these)

- **App Sandbox must stay OFF**: CGEventTap silently fails when sandboxed. `TonoTap.entitlements` grants only `device.audio-input` + `network.client`; Hardened Runtime is ON (for notarization).
- **WhisperKit comes from `argmax-oss-swift` (product `WhisperKit`, v1.1.x).** The package was renamed from WhisperKit in v1.0.0, and the prefill model and `prefillCompute` were removed. Real-model checks: `TONOTAP_WHISPERKIT_E2E=1 swift test --filter WhisperKitEndToEndTests`.
- **WhisperKit compute = `cpuAndGPU` for all units**, NEVER the default `cpuAndNeuralEngine`; the ANE path triggers a 60-150s JIT compile. GPU path loads in ~21s cold / ~1.2s warm on Apple Silicon.
- **Keychain service** is `com.webdivs.TonoTap`. Per-provider accounts: Groq `"api_key"` (legacy), Google `"google_api_key"`, Gemini `"gemini_api_key"`, Inworld `"inworld_api_key"`, ElevenLabs `"elevenlabs_api_key"`, OpenAI `"openai_api_key"`, Cohere `"cohere_api_key"`, OpenRouter `"openrouter_api_key"`, Azure OpenAI `"azure_openai_api_key"`, Azure Speech `"azure_speech_api_key"`, Local Whisper `""` (no key).
- **WAV format**: 16kHz mono 16-bit signed PCM, standard 44-byte RIFF header. Google Speech strips the header before base64 and needs BCP-47 codes (`ar-SA`, not `ar`). Inworld uses `"auto"` to omit the language field for auto-detection.
- **WhisperKit model IDs**: `ModelInfo.id` is the short settings key; `ModelInfo.variantID` is the exact HuggingFace folder passed to `WhisperKit.download()`. Models live at `~/Library/Application Support/TonoTap/WhisperModels/models/argmaxinc/whisperkit-coreml/{variantID}/`. `WhisperModelManager.downloadedModelPath(for:)` is the static, side-effect-free existence check, use it from SwiftUI bodies instead of instantiating the manager (init runs a directory scan).
- **Data folder**: every path under `~/Library/Application Support/TonoTap/` comes from `Utilities/AppPaths.swift`. Under XCTest it resolves to a temp folder, so tests never touch real user data (Whisper models stay in the real folder: they are a read-only cache). A debug build started with `TONOTAP_DEBUG_KEEP_LAST_RECORDING=1` also keeps the latest recording there as `last_recording.wav` (off by default; release builds never write it). The gated end-to-end tests read the WAV named by `TONOTAP_E2E_AUDIO`. History audio is saved under `Recordings/` and follows the retention setting.
- **Endpoints**: Groq `https://api.groq.com/openai/v1/audio/transcriptions` and OpenAI `https://api.openai.com/v1/audio/transcriptions` (both OpenAI-compatible multipart). OpenAI default is `gpt-transcribe` (July 2026): it takes `languages[]` instead of `language`, no `temperature`, `response_format=json` only (no confidence); the gpt-4o family and `whisper-1` keep `language` + `temperature` and shut down 2027-02-26. Fields are built in `OpenAITranscriber.formFields`; Cohere `https://api.cohere.com/v2/audio/transcriptions` (multipart Bearer auth, models `cohere-transcribe-2.0` (default since Dec 2026) and `cohere-transcribe-arabic-07-2026` (kept for rollback; it hallucinated text on silence in a live test), language required: `ar` or `en`); ElevenLabs `https://api.elevenlabs.io/v1/speech-to-text` (multipart, `xi-api-key` header, models `scribe_v3` (default since Nov 2026) and `scribe_v2` (`scribe_v1` is deprecated and migrates on load), send `tag_audio_events=false` or annotations leak into pasted text; optional `keyterms` are repeated multipart fields, validated by `ElevenLabsTranscriber.validKeyterms`, and cost +$0.05/hour (ElevenLabs pricing page; the API reference says 20%); `no_verbatim` removes fillers, and on v3 can also rewrite dialect as MSA); OpenRouter `https://openrouter.ai/api/v1/audio/transcriptions` (OpenAI-compatible multipart, Bearer auth, 23 models in `OpenRouterTranscriber.models` (only ones verified with Arabic), default `mistralai/voxtral-small-transcribe-3-0`; `language` omitted for auto, no `prompt` field; 25 MB max; live check: `TONOTAP_OPENROUTER_E2E=1 OPENROUTER_API_KEY=... swift test --filter OpenRouterTranscriberTests`); Azure OpenAI `{endpoint}/openai/deployments/{deployment}/audio/transcriptions?api-version=2025-04-01-preview` (`api-key` header; the v1 path 404s for transcription; model = deployment name; realtime-only models are not usable over REST); Azure Speech fast transcription `{endpoint}/speechtotext/transcriptions:transcribe?api-version=2025-10-15` (`Ocp-Apim-Subscription-Key`, multipart `audio` + `definition` JSON; MAI models via `enhancedMode` (`MAI-Transcribe-2` default, `MAI-Transcribe-2.5` selectable: it tied 2 in a Dec 2026 live check and has no published price; 1.5 left Microsoft's list and migrates on load), at most one locale, East US-type regions only; standard model needs a locale for Arabic). Azure endpoints live in settings (`azure_openai` / `azure_speech`) and reach the factory through `AppSettings.connectionOptions(forProvider:)`. Inworld sync `https://api.inworld.ai/stt/v1/transcribe` (REST only). All cloud requests use a 30s `timeoutInterval`. Google sync rejects >60s audio (guarded client-side) and its key goes in the `X-Goog-Api-Key` header. Speech V2 (`chirp_3`) rejects API keys (OAuth only, checked Dec 2026), so the app stays on V1. Gemini: recorded `gemini-transcribe-1` via `v1beta/interactions`, Live `gemini-transcribe-live-1` over the BidiGenerateContent WebSocket (both Dec 2026; saved 3.5 IDs decode by string in `GeminiMicrophoneModel`). AI post-processing: Groq chat `openai/gpt-oss-120b` (default) or `openai/gpt-oss-20b`, `reasoning_effort` low by default; `llama-3.3-70b-versatile` was shut down by Groq (404) and saved values fall back via `PostProcessingSettings.validModel`. Retired saved model IDs are replaced on load and logged through `SettingsMigration`.
- **Pipeline restarts**: `saveSettings()` restarts the pipeline only when `pipelineConfigKey` (hotkey/mode/transcriber/language/model/prompts) changes, never mid-recording, a deferred restart applies when the state returns to idle. Behavior flags (sounds, paste mode, silence timeout) apply live via `updateSettings`. The Dictate button can keep a pipeline alive while shortcut listening is off: `saveSettings()` and `manualStartDictation()` both rebuild it when the key changed, so a recording never goes to the previously selected provider. After an API key is saved or removed, the view calls `apiKeyChanged(forProvider:)`: a transcriber keeps the key it was built with.
- **Floating panels (overlay + A/B chooser) must embed SwiftUI via `NSHostingController` with `sizingOptions = []` and a root view pinned to the panel's fixed size** (`.frame(width:height:)`). Setting an `NSHostingView` directly as a borderless `NSPanel`'s `contentView` ties the window's content-size constraints to the SwiftUI graph; with continuously-mutating content (live waveform/timer) AppKit throws inside `_postWindowNeedsUpdateConstraints` and the app dies with `EXC_BREAKPOINT` on macOS 26 (production crashes, builds 1-2).

## Gotchas Already Solved (don't reintroduce)

| Symptom | Fix in place |
|---|---|
| Settings window hidden behind other apps | `makeKeyAndOrderFront` via `DispatchQueue.main.async` after `openWindow` |
| API key not saving on paste+click | `@FocusState` resign-on-save commits SecureField before reading binding |
| CGEventTap disabled by system timeout | `reEnableTap()` from the C callback on `.tapDisabledByTimeout` |
| `@Published didSet` recursion | `$isDictationEnabled.dropFirst().sink` + `suppressToggle` flag |
| Local Whisper 90-150s latency | Force `cpuAndGPU` (see constraint above) |
| Download button persists after download | `WhisperModelManager` scans `whisperKitCacheDirectory` |
| WhisperKit reloads on every settings save | Transcriber cached in `AppState` by `activeTranscriberCacheKey` |
| Random `EXC_BREAKPOINT` crash while overlay visible | Panels use `NSHostingController` + `sizingOptions = []` + fixed-size root frame (see constraint above) |
| Inworld 400 "unsupported audio format" | Send the whole WAV (header included); Inworld stopped accepting headerless PCM in Oct 2026 |
| A/B secondary provider returns 404 | Secondary transcriber carries its own model+language, never send `model: ""` |

## Model prices and quality

`Utilities/ModelRatings.swift` holds price per hour and a 1-5 quality score for every (provider, model) and feeds the Providers "Compare models" list. `ModelRatingsTests` fails if a model has no entry. Quality comes from `ModelBenchmarkTests` (gated, `TONOTAP_BENCHMARK=1`, keys as `TONOTAP_KEY_<keychain account>`), which runs every model through the app's own transcribers on the same recordings; score = word accuracy, minus one point without punctuation. Re-run it and refresh the table when models or prices change.

## Pending / Future Work

1. **Notarization**: needs Apple Developer account + `xcrun notarytool`
2. **Auto-update**: Sparkle or manual check
3. **MLX Whisper**: faster than WhisperKit/CoreML on Apple Silicon; no Swift package yet; watch `ml-explore/mlx-swift`
4. **Clarify Gemini model UI**: rename the first picker to Recorded/File Model, keep Microphone Model explicit, and surface the Live→recorded fallback/feature-forcing rules without changing behavior
