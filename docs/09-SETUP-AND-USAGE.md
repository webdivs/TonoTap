# 09: Setup & Usage Guide

> This guide is for **end users**. The short version is in the top-level `README.md`.
> For developers, see `10-DEVELOPER-GUIDE.md`.

---

## Requirements

- macOS 14 (Sonoma) or later, Apple Silicon
- A recent Xcode with Swift 6 (the app is built from source with Swift Package Manager; there is no Xcode project)
- A microphone
- One provider: an API key for a cloud provider, or no key at all with on-device Whisper

---

## Step 1: Build and Run

```bash
git clone https://github.com/webdivs/TonoTap.git
cd TonoTap
./setup.sh        # checks your tools and builds
swift run         # starts a debug build
```

For an app you can keep in `/Applications`, run `./scripts/build.sh` and open `.build/release`.

TonoTap shows in the **menu bar** (a microphone icon with a language badge) and in the **Dock**. Closing the window does not quit the app.

---

## Step 2: Grant Permissions

On first launch the **Permissions** window opens. Two permissions are needed:

- **Accessibility**: the global shortcut and pasting. macOS opens **System Settings > Privacy & Security > Accessibility**; enable TonoTap there.
- **Microphone**: recording your voice. Allow it in the system dialog. If you denied it before, enable it under **Privacy & Security > Microphone**.

Click **Re-check**, then **Continue**. You can open this window again from the menu-bar menu (**Grant Permissions…**) or from **General > Permissions**.

An ad-hoc build (`./scripts/build.sh` without a signing identity) is a new app to macOS after every rebuild, so it asks for both permissions again.

---

## Step 3: Set Up a Provider

Open the main window (**Open TonoTap** in the menu-bar menu) and choose **Providers** in the sidebar. Select a provider in the list; its settings show beside it.

### A cloud provider

1. Create an API key with the provider. [Groq](https://console.groq.com) has a free tier.
2. Paste the key and click **Save Key**. The key is stored in the macOS Keychain, never in a file.
3. Click **Test** to check it.
4. Pick the **Model** and the **Language**. The default language is English.
5. Click **Make Default**, unless the provider already shows **Default**.

Language codes differ by provider. Most take short codes such as `en`, `ar`, `fr`. Google Cloud Speech, Google Gemini and Azure Speech take locale codes such as `en-US` or `ar-EG`. Cohere Transcribe takes `ar` or `en` only.

### Local Whisper (on-device, no key)

1. Select **Local Whisper**.
2. Choose a model. The picker marks the recommended one with a star; **Small**, **Base** and **Tiny** download faster and are less accurate.
3. Click **Download Model** and wait for **Downloaded**.
4. Click **Make Default**.

The model is downloaded once from Hugging Face. After that the audio stays on your Mac and no network is needed for transcription. The model is loaded when the app starts or when you switch to it; recording is blocked until the menu shows **Ready**. Models are stored in `~/Library/Application Support/TonoTap/WhisperModels/`; **Delete** frees the space.

---

## Step 4: Dictate

### With the shortcut

1. Open the menu-bar menu and turn on **Listen for Shortcut**. On later launches it turns on by itself when both permissions are granted and the default provider is ready.
2. Click where the text should go.
3. Press `Ctrl+Cmd+G`, speak, and press it again. The text is pasted at the cursor.

### With the button

**Dictate** in the window header and **Start Dictating** in the menu-bar menu do the same, whether or not **Listen for Shortcut** is on.

Recordings shorter than 0.2 seconds are discarded.

---

## Step 5: Configure (Optional)

Everything is under **General**, **Providers** and **Processing** in the sidebar. Changes are saved as you make them.

- **Dictation shortcut**: default `Ctrl+Cmd+G`. Any combination works, including modifier-only ones such as `Ctrl+Cmd`.
- **Shortcut mode**: **Toggle** (press to start, press to stop, the default) or **Push to Talk** (hold while speaking).
- **English shortcut**: an optional second shortcut that dictates in English for that recording only. Your provider language stays the same.
- **Recording**: overlay, stop after silence, lower other audio while recording, input device.
- **When text is ready**: paste into the active app, or copy to the clipboard only.
- **Audio storage**: how long recordings are kept (7 days by default) and the storage limit (2 GB by default).
- **Processing**: your replacement dictionary, and an optional LLM pass that sends the transcript text to Groq.

---

## The Menu-Bar Icon

| Icon | Meaning |
|------|---------|
| Microphone | Idle: ready to record |
| Microphone with a plus | Recording |
| Waveform and microphone | Transcribing |
| Microphone with an x | Error: see the Activity Log |
| Arrows | Loading the local model |

The badge beside it is the dictation language (`EN`, `AR`, `AUTO`, …).

---

## Transcribe File (Import One File at a Time)

Sidebar **Transcribe File** → drop one file or **Choose File** (`wav`/`mp3`/`m4a`/`aac`/`aiff`/`aif`) → preview shows filename, format, duration (`AudioNormalizer.probeDurationSeconds`), size. Pick Provider/Model/Language (incompatible providers disabled with inline reason, e.g. Google 60s with actual vs max; no silent chunking). For Gemini pick Auto or a documented locale (e.g. `ar-EG`), Smart vs Verbatim (`Smart` disables diarization/timestamps with "Requires Verbatim: timestamps may reduce accuracy"), custom vocabulary ≤1000, diarization/Word timestamps only in Verbatim. Toggle **Apply text processing** (defaults OFF for imported files, per-job override of global post-processing). **Transcribe** creates a `HistoryItem` before the network call (survives restart) and shows progress (Normalizing → Transcribing → Done/Failed/Cancelled); **Cancel** marks that attempt `.cancelled`. On success the authoritative text shows with **Copy** and **Save as TXT/Markdown** (always) and SRT/VTT only when that attempt has validated `wordTimestamps` (Gemini Verbatim). Transcription appears under **History** grouped by audio.

## History, Authoritative Result, Retry & Auto-Retry

**History** groups by `AudioAsset.id`; items with `audioAsset == nil` or missing file stay readable but **Retry**/**Re-transcribe** are disabled with "Audio unavailable". Expanding shows attempts chronologically with status and raw/processed toggle. **Retry** reuses the failed attempt's exact snapshot (`providerID`/`model`/`language`/`providerOptions`/`applyTextProcessing`) even if global settings changed; **Re-transcribe** opens a sheet to pick any provider/model/language/options (available providers only; incompatible disabled); a downloaded WhisperKit model offers **Transcribe Offline with WhisperKit** (attempt) as explicit offline fallback when cloud failed. New attempts do not auto-become authoritative: press **Use This Result** to move `authoritativeAttemptID`. **Copy/Export** (via `TranscriptExporter`, shared `NSSavePanel`, `UTType` correct) always uses `authoritativeAttempt()?.authoritativeText ?? rawText`. Pending `isPendingProtected = true` audio is excluded from 7-day/2 GB cleanup. **Pending restoration:** `pending_jobs.json` survives restart; **Auto Retry** is opt-in (Settings → General → Auto-retry on reconnect, default off, `auto_retry_enabled`); when on it fires once per transient failure (offline/timeout/408/429/5xx) on `NWPathMonitor` satisfied, never for permanent (401/validation/unsupported/corrupt). Otherwise shows "Pending: tap Retry to send" and requires explicit confirmation before transmitting. Late/delayed success copies to clipboard + local notification only, never auto-pastes.

---

## Activity Log

**Activity Log** in the sidebar shows what the app did: recordings, how long transcription took, the transcribed text, and errors. It contains your transcripts. It stays in memory and is written to a file only when you export it, so read it before you share it.
