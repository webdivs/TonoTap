# 01: Project Overview

## What Is This App?

**TonoTap** is a lightweight macOS dictation app that converts spoken words into typed text. It lives in both the Dock and the menu bar. The transcribed text is automatically pasted into whichever application is currently focused: no copy/paste required.

The app was built primarily for Arabic dictation but supports 11 languages: Arabic, English, Spanish, French, German, Italian, Japanese, Korean, Portuguese, Russian, and Chinese.

---

## Who Is It For?

- Professionals who need to write Arabic text quickly without switching input methods  
- Anyone who dictates frequently and wants a lightweight always-on tool  
- Developers exploring macOS audio, system permissions, and AI APIs

---

## Core User Flow

```
User presses hotkey (or taps button) OR imports one file (WAV/MP3/M4A/AAC/AIFF)
        ↓
Audio is normalized to 16 kHz mono 16-bit PCM WAV (microphone via AudioRecorder, imported via AudioNormalizer → AudioAssetStore.saveImportedAudio)
        ↓
HistoryItem + pending TranscriptionAttempt created and persisted atomically before network (survives navigation/restart)
        ↓
TranscriptionJob immutable snapshot → TranscriptionJobEngine.validate (ProviderCapabilities.maxDurationSeconds, no silent chunking) → provider
        ↓
Gemini path: Files resumable upload → Interactions → DELETE remote file on success and failure (non-blocking, logged without credentials)
        ↓
Result persisted as TranscriptionAttempt (rawText always, processedText only when applyTextProcessing true, authoritativeText = processed ?? raw, wordTimestamps only from official Gemini word_info annotations)
        ↓
Transcribed text copied to clipboard; Cmd+V only when not delayed (delayed → clipboard + local notification, never auto-paste)
        ↓
History grouped by AudioAsset.id; authoritativeAttemptID selects copy/export (TXT/Markdown always, SRT/VTT only with validated timestamps); Retry reuses exact snapshot, Re-transcribe creates new attempt, Use This Result switches authoritative; audio retention (7 days default, 1d/7d/30d/forever) and storage limit (2 GB default, 500MB/1GB/2GB/5GB/unlimited) cleanup keeps text while removing audio, pending protected
```

---

## Tech Stack

| Concern | Technology |
|---------|------------|
| Language | Swift 5.9 |
| UI framework | SwiftUI |
| Build system | Swift Package Manager |
| Platform target | macOS 14 (Sonoma) |
| Audio capture | AVAudioEngine |
| Audio format | 16 kHz mono PCM → WAV |
| Transcription | Eight providers via ProviderRegistry + ProviderCapabilities (Groq, ElevenLabs, OpenAI, Cohere, Google Speech 60s, Inworld, Local Whisper offline, Google Gemini `gemini-3.5-transcribe` via Files+Interactions with DELETE cleanup) |
| Hotkey detection | CGEvent tap (CoreGraphics) |
| Credential storage | macOS Keychain (Security framework) |
| Permissions | AXIsProcessTrusted (Accessibility), AVCaptureDevice (Microphone) |
| Concurrency | Swift Structured Concurrency (async/await), Combine |
| State management | ObservableObject + @MainActor |

---

## Key Design Decisions

### Dock + menu bar hybrid
The app appears in both the Dock and the menu bar. This enables proper foreground activation (required for Accessibility/Microphone permission dialogs and for `NSEvent.addLocalMonitorForEvents` to receive keystrokes). The app does not quit when the Settings window is closed: the menu bar icon keeps it alive. The Dock icon re-opens the Settings window when clicked.

### Groq Whisper over local models
Groq's Whisper inference is fast (~500 ms for short clips) and high-accuracy for Arabic. A local model would require shipping a large binary and complex Metal/CoreML integration. The trade-off is a network dependency and a Groq API key requirement.

### Manual button + hotkey coexist
Originally only a hotkey was supported, but users reported difficulty configuring combination keys on Arabic keyboards. A "Start Dictating / Stop Recording" button was added to the menu bar and Settings window so the app is fully usable without any hotkey.

### Keychain for API key storage
The Groq API key is stored in the macOS Keychain (not UserDefaults or a config file) to prevent accidental leakage in logs, backups, or screen shares. The key is trimmed of whitespace at every read/write point to handle common paste mistakes.

### All UI state on @MainActor
`AppState` and `DictationPipeline` are both `@MainActor` classes. Background work (network, audio conversion) runs in Swift concurrency tasks; results are marshalled back to the main actor via `await MainActor.run`.

---

## Key Constraints

- Requires macOS 14+: uses `MenuBarExtra`, `Window` scene, `.contentTransition(.symbolEffect)`, and other Sonoma-exclusive APIs.
- Requires Accessibility permission: CGEvent tap will silently fail without it.
- Requires Microphone permission: AVAudioEngine will fail to start without it. The release binary must be signed with the `com.apple.security.device.audio-input` entitlement (hardened runtime blocks mic otherwise).
- Requires an API key per cloud provider (Keychain accounts: `api_key` Groq, `google_api_key` Google Speech, `gemini_api_key` Gemini Transcribe, `cohere_api_key`, `openai_api_key`, `elevenlabs_api_key`, `inworld_api_key`; Local Whisper requires no key but a downloaded model). Gemini Live is microphone-only over WebSocket; file duration is validated against `ProviderCapabilities.maxDurationSeconds` before network (Google 60s disabled with explanation, no chunking, one imported file at a time).
- Minimum recording duration is 200 ms to avoid sending silence to the API.

---

## Source of Truth References

| Topic | File |
|-------|------|
| Build configuration | `Package.swift` |
| App entry point | `TonoTap/App/TonoTapApp.swift` |
| Global state | `TonoTap/App/AppState.swift` |
| Core pipeline | `TonoTap/Pipeline/DictationPipeline.swift` |
| Release history | `CHANGELOG.md` |
