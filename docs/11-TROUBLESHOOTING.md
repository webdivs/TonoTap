# 11: Troubleshooting

## API Key Issues

### "Invalid API key" error
**Symptoms:** The app shows "Invalid API key" in the menu or test result.

**Causes and fixes:**
1. **Whitespace/newline in the key**: the key was pasted with a trailing newline.
   Fix: Click **Clear** in Settings → Providers → paste the key fresh → Save Key.
2. **Wrong key**: the key is from a different account or has been revoked.
   Fix: Go to the provider's console and create a new key.
3. **Key stored from a previous version**: an old corrupted entry is in Keychain.
   Fix: Click **Clear** → paste the correct key → Save Key.
4. **Trailing characters**: copied from an HTML page with hidden characters.
   Fix: Paste into a plain text editor first, copy again, then paste into the app.

### "No API key configured for [Provider]" error
**Cause:** No key has been saved for the active provider.
**Fix:** Open Settings → Providers tab → find the active provider card → paste your key → Save Key.

### Test Key shows "Testing…" but never completes
**Cause:** Network unreachable.
**Fix:** Check your internet connection. The app requires HTTPS access to the provider's endpoint.

---

## Cohere Transcribe Issues

### 401 or 498: invalid Cohere key
**Cause:** The key is missing, expired, or copied with an invalid character.
**Fix:** Open **Settings → Providers → Cohere Transcribe**, click **Clear**, paste the key again, then click **Save Key**. The app trims surrounding whitespace before storing it in Keychain.

### 400 or 422: unsupported language
**Cause:** Cohere requires an explicit language and the Arabic-specialized model supports only `ar` and `en` in TonoTap.
**Fix:** Choose Arabic or English from the Cohere provider card; do not use `auto` or a Google-style BCP-47 code such as `ar-EG`.

### 429: rate limit
**Cause:** Cohere's evaluation API has a limited Audio Transcriptions request rate.
**Fix:** Wait briefly and retry. For sustained production use, consult Cohere's current API-key and Model Vault guidance.

---

## Google Speech Issues

### 403 Forbidden: "Requests to this API are blocked"
**Cause:** The API key has restrictions that block Speech-to-Text requests.
**Fix:** Go to Google Cloud Console → APIs & Services → Credentials → click the key → under API restrictions, select "Don't restrict key" or add "Cloud Speech-to-Text API" to the allowed list.

### 403 Forbidden: "Cloud Speech-to-Text API has not been used in project"
**Cause:** The API is not enabled on your Google Cloud project.
**Fix:**
1. Go to Google Cloud Console → APIs & Services → Library
2. Search "Cloud Speech-to-Text API" → click Enable
3. Wait 1-2 minutes for propagation, then test again

### 403 Forbidden: "SERVICE_DISABLED"
Same as above: the API is disabled. The error message includes a direct activation URL: click it.

### 400 Bad Request: "RecognitionAudio not set"
**Cause:** Empty audio was sent (e.g. Test Key with no real audio).
**Note:** This is expected during key testing with silent WAV, it confirms the key is valid and the API is reachable.

### 400 Bad Request: bad language code
**Cause:** Google Speech requires BCP-47 codes (`ar-SA`) not ISO 639-1 (`ar`).
**Fix:** In the Google Speech card, select a language from the picker, it uses the correct BCP-47 codes automatically.

### Google Speech returns empty transcript
**Cause:** Audio was too quiet, too short, or contained only silence.
**Fix:** Speak more clearly, hold the hotkey longer, and check microphone input levels.

---

## Permission Issues

### Hotkey doesn't work / nothing happens when pressing the hotkey
**Cause:** Accessibility permission is missing. Without it, `CGEvent.tapCreate` silently fails.

**Fix:**
1. Open **System Settings → Privacy & Security → Accessibility**
2. Find TonoTap and enable its toggle
3. If the app isn't listed, click `+` and add it manually
4. You may need to quit and relaunch the app after granting permission

### Microphone access denied / no audio captured
**Cause:** Microphone permission was denied.

**Fix:**
1. Open **System Settings → Privacy & Security → Microphone**
2. Enable the toggle for TonoTap
3. You can also click **Grant Access** in the app's Permissions window

### Permissions window doesn't appear on first launch
**Cause:** A timing issue where the SwiftUI window scene wasn't ready.

**Fix:** Open the Permissions window manually:
- Click the menu bar icon → **Permissions…**
- Or open Settings → scroll to the Permissions card → **Open Permissions…**

---

## Recording Issues

### "Recording too short" error
**Cause:** The hotkey was released too quickly (< 200 ms).

**Fix:** Hold the hotkey for at least 0.5 seconds before releasing.

### Recording starts but no text appears
**Causes:**
1. **Audio format issue**: the audio engine couldn't convert to 16 kHz.  
   Check the Activity Log for an `AudioRecorderError`.
2. **Network timeout**: Groq API didn't respond in time.  
   Check the Activity Log for a `networkError`.
3. **Empty transcription**: you spoke too quietly or there was too much background noise.  
   Check the Activity Log for the transcription text (even empty text is shown).

### Can't start recording: "Accessibility permission required"
**Cause:** The pipeline checked for Accessibility permission when the manual button was tapped.

**Fix:** Grant Accessibility permission as described above.

---

## Window Issues

### Settings window appears behind other apps
**Cause:** Menu bar apps don't automatically come to the front.

**Fix:** The window should come to front automatically. If it doesn't:
- Click the menu bar icon → Settings again
- Or use Mission Control (`Ctrl+Up`) to find the window

### Permissions window doesn't close after clicking Continue
**Cause:** The `appState.showPermissions` flag isn't being set properly.

**Fix:** Click Continue again, or close the window using the red close button.

### All windows disappear / are hard to find
**Cause:** Windows for menu bar apps can hide behind other applications.

**Fix:** Open the menu → click Settings or Permissions to reopen any window.

---

## Hotkey Issues

### Hotkey not recognized / "Invalid hotkey" error
**Cause:** The hotkey string uses an unsupported key name or format.

**Valid formats:**
- `F6`: single function key
- `Ctrl+Shift+R`: modifiers before key, separated by `+`
- `Alt+F4`

**Invalid formats:**
- `Ctrl-Shift-R`: use `+` not `-`
- `⌘+D`: use `Cmd` not `⌘`
- `Super+R`: `Super` is not supported (use `Cmd`)

### Hotkey works but types the character instead of triggering dictation
**Cause:** The CGEvent tap consumed the event (returned `nil`) but the recording didn't start because of a state issue.

**Fix:** Check the Activity Log. If you see "Hotkey listener started", the tap is working. If recording never starts, there may be an audio permission issue.

### Hotkey conflicts with system shortcuts
Some system shortcuts cannot be overridden:
- `Cmd+Space` (Spotlight): avoid
- `Cmd+Tab` (App Switcher): avoid
- `Cmd+Q` (Quit): avoid

Choose a hotkey that doesn't conflict. Function keys (`F5`-`F12`) are good choices.

---

## Local Whisper Issues

### "No model downloaded" error when activating Local Whisper
**Cause:** Local Whisper is set as the active provider but no model has been downloaded to disk.

**Fix:**
1. Open Settings → **Providers** tab
2. Find the **Local Whisper** card
3. Select a model (Large V3 Turbo recommended)
4. Click **Download Model** and wait for the download to complete (green checkmark)
5. Retry dictation

### First transcription is very slow (5-10 seconds)
**Cause:** Expected behaviour. On the first transcription after app launch, WhisperKit loads the CoreML model and warms up the Neural Engine. This is a one-time cost per session.

**Fix:** No fix needed, subsequent transcriptions in the same session will be fast. If speed is critical, switch to Groq (cloud) for the first dictation while the model warms up in the background.

### "Failed to initialize local transcription engine" error
**Cause:** The model folder exists on disk but is incomplete or corrupted (e.g., download interrupted).

**Fix:**
1. Open Settings → **Providers** tab → Local Whisper card
2. Click **Delete** next to the model
3. Click **Download Model** again to re-download a clean copy

### Model download fails with a network error
**Cause:** WhisperKit downloads CoreML models from HuggingFace. A network disruption or proxy configuration can interrupt the download.

**Fix:**
1. Check your internet connection
2. Click **Download Model** again: the download will restart
3. If behind a corporate proxy, ensure HuggingFace (`huggingface.co`) is accessible

### Transcription quality is poor for Arabic
**Cause:** The selected model is too small (`tiny` or `base`) for accurate Arabic transcription.

**Fix:** Download and select `large-v3-turbo`, it provides near-identical accuracy to `large-v3` at 3× faster speed and is the recommended model for Arabic.

### Local Whisper doesn't appear in the Providers tab
**Cause:** Build issue, `WhisperKit` SPM dependency may not have been resolved.

**Fix:**
```bash
swift package resolve
swift build
```
If `swift package resolve` fails, check your internet connection (HuggingFace and GitHub must be reachable).

---

## Provider Capability & Duration

### Provider disabled: "This provider supports up to 60s; file is 75s"
**Cause:** The selected provider's `ProviderCapabilities.maxDurationSeconds` is finite (Google Speech `60`); Task 11 docs match code, Groq/ElevenLabs/OpenAI/Cohere/Inworld/Gemini/local-whisper have `nil` (no UX-enforced cap beyond provider limits), Google has `60`. Transcribe File validates via `ProviderDescriptor.validate` before any network call and never silently splits.
**Fix:** Choose a shorter recording or a provider with `nil` max (e.g. Groq, Gemini, Local Whisper). The UI shows the actual file duration and the `60s` limit inline.

### "Unsupported format" or "Corrupt file" when importing
**Cause:** `AudioNormalizer.validateExtension` / `AVAudioFile` failed. Supported: `wav`, `mp3`, `m4a`, `aac`, `aiff`, `aif` (case-insensitive). One file per Transcribe action.
**Fix:** Convert to a supported format (try `afconvert -f WAVE -d LEI16@16000 in.m4a out.wav`) and import one file at a time.

### Gemini "Requires Verbatim: timestamps may reduce accuracy" or Smart disables diarization/timestamps
**Cause:** `GeminiProviderSettings.validate()` is `incompatible` when `mode == .smart` and `enableDiarization`/`enableTimestamps` true, verbatim is required for those.
**Fix:** Switch `Mode` to **Verbatim** in Settings → Providers → Google Gemini Transcribe, or leave diarization/timestamps off in Smart.

### "Audio unavailable": Retry / Re-transcribe disabled
**Cause:** `HistoryItemViewModel.isAudioAvailable == false` (item has `audioAsset == nil` or file missing from `TonoTap/Recordings`). Text stays readable but audio actions disabled with `L10n.t("Audio unavailable", …)`. Common after 7-day/2 GB cleanup or if the imported original was moved (app always copies normalized WAV, so original move is not the cause).
**Fix:** The text is still copyable/exportable. To retry, re-import the file or re-record.

### Remote cleanup failed (Gemini): non-blocking diagnostic
**Cause:** `DELETE https://generativelanguage.googleapis.com/v1beta/{file.name}` after Interactions success or failure returned non-2xx or network error. The transcribe result is still delivered; remote file may linger briefly server-side.
**Fix:** No action needed; the app logs the failure without credentials. The next transcription creates a fresh remote file.

### No Secrets in logs / Keychain names
Cloud keys live only in Keychain (`kSecAttrService` `com.webdivs.TonoTap`) with per-provider `kSecAttrAccount`: `api_key` (Groq legacy), `google_api_key`, `gemini_api_key` (distinct from `google_api_key`), `cohere_api_key`, `openai_api_key`, `elevenlabs_api_key`, `inworld_api_key`; local-whisper has no key. Keys are trimmed at every read/write, never printed in logs/history exports/`os_log`, and never appear in notification text.

### Auto-retry not firing
**Cause:** `autoRetryEnabled` defaults **off** (`auto_retry_enabled` false, opt-in via Settings → General → Auto-retry on reconnect). When off, `RetryCoordinator.handleConnectivityRestored` on `NWPathMonitor` satisfied does zero uploads and shows "Pending: tap Retry to send" requiring explicit confirmation.
**Fix:** Turn **Auto-retry on reconnect** on to allow one auto-retry per transient failure (offline/timeout/408/429/5xx); permanent failures (401/validation/unsupported/corrupt) never auto-retry and need manual correction.

## Activity Log

The Activity Log (Settings → Activity Log tab) is the best debugging tool. It shows:
- Exact timestamps for every event
- Whether the hotkey listener started successfully
- Recording start/stop times and durations
- The text that was transcribed (in `"..."` quotes)
- Any errors in red with the `ERROR` badge

**Reading a successful cycle in the log:**
```
OK   Provider: Groq Whisper. Hotkey: F6, Mode: Push to Talk
OK   Hotkey listener started. Waiting for F6 (Push to Talk mode).
INFO Recording started…
INFO Recording stopped. Duration: 1.23s
INFO Sending audio to Groq Cloud for transcription…
OK   Transcription done in 520ms: "مرحبا كيف حالك"
OK   Text pasted. Total time: 1780ms.
```

The provider name in the `Sending audio to …` line confirms which backend processed the audio.

**Reading a failed cycle:**
```
INFO Recording started…
INFO Recording stopped. Duration: 0.08s
WARN Recording too short (80 ms). Hold the hotkey longer.
```
