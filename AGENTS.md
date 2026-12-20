# Agent Onboarding: TonoTap

> This file is read automatically by **Codex** and **Claude Code**.
> **All other agents** (Gemini, etc.): read this file first.
> **Canonical deep reference:** `CLAUDE.md`, architecture, key constraints, and solved gotchas live there and are kept current. This file is the short onboarding layer on top of it.

---

## What Is This Project?

**TonoTap**: a native macOS dictation app (Dock + menu bar). Captures microphone audio, sends it to one of **eleven** transcription providers (Groq Whisper, ElevenLabs Scribe, OpenAI, Cohere Transcribe, OpenRouter, Azure OpenAI, Azure Speech, Google Speech, Google Gemini, Inworld STT, or on-device WhisperKit), optionally post-processes the text (replacement dictionary + LLM cleanup/translation), and pastes the result into the active application. Supports dual-language hotkeys, A/B provider comparison, and a bilingual English/Arabic (RTL) UI.

- **Language:** Swift 5.9
- **UI:** SwiftUI
- **Platform:** macOS 14 Sonoma+
- **Build:** Swift Package Manager (`swift build`, `swift run`, `swift test`), **no Xcode project, never `xcodebuild`**
- **Bundle ID:** `com.webdivs.TonoTap` (read the current version/build from the bundle configuration; increment appropriately for user-visible releases)
- **App Support:** `~/Library/Application Support/TonoTap/`

---

## Read for the task

Read the affected source and the relevant sections of `CLAUDE.md` for current constraints and solved gotchas. Use `docs/README.md` to locate unfamiliar scope.

For meaningful durable changes, update the affected guide in `docs/` and add a line to `CHANGELOG.md`. Small formatting or local experiments do not require documentation churn.

## Non-Negotiable Rules

| Rule | Detail |
|------|--------|
| Colors | Use `AppColors.brand/brandLight/brandAccent` from `DesignTokens.swift`, never raw hex |
| Color syntax | Write `AppColors.brand`, never `.brand` (fails type inference through `ShapeStyle`) |
| Threading | `AppState` + `DictationPipeline` are `@MainActor`. Use `await MainActor.run {}` for AppKit calls from tasks |
| API key | Trim whitespace at every read/write. Keychain only, never `UserDefaults` or files |
| Secrets | Never commit API keys or credentials |
| Architecture | Views in `Views/`, services in `Services/`, data in `Models/`, orchestration in `Pipeline/` |
| Localization | Every UI string via `L10n.t("English", "عربي")`: no `.xcstrings`. Log messages stay English |
| App Sandbox | Must stay **OFF** (CGEventTap fails silently when sandboxed). Hardened Runtime stays ON |
| WhisperKit compute | `cpuAndGPU` for all units, never `cpuAndNeuralEngine` (60-150s ANE JIT compile) |
| Floating panels | Embed SwiftUI via `NSHostingController` + `sizingOptions = []` + fixed-size root frame: an `NSHostingView` as a borderless panel's `contentView` crashes (`EXC_BREAKPOINT`) on macOS 26 |
| No WindowBringer | `WindowBringer.swift` was deleted: do not re-add. Dock app handles window focus natively |
| Signing | Builds you distribute: `TONOTAP_TEAM_ID=<team id> ./scripts/build.sh` (Developer ID, stops if the identity is missing). Without the variable the build is ad-hoc signed, for local use only |
| Entitlements | Release builds must use `--entitlements TonoTap.entitlements`: required for mic access |
| No force-push | Never `git push --force` to main |

---

## Build & Test

```bash
swift build        # compile (debug)
swift run          # run the app
swift test         # full suite (temp data folder, no Keychain access)
./scripts/build.sh # Apple Silicon release build; inspect current artifact names
```

Test files are in `Tests/TonoTapTests/`.
SourceKit/LSP shows false "Cannot find type" errors for cross-file references: `swift build` is the source of truth.
