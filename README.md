<img src="TonoTap/Resources/AppIcon.svg" width="96" alt="TonoTap icon">

# TonoTap

Dictation for macOS. Press a hotkey, speak, and the text is typed into whatever app you are using.

TonoTap is a native Swift/SwiftUI app that lives in the menu bar and the Dock. It works with eleven speech-to-text providers using your own API keys, or fully offline with on-device Whisper. The interface is in English and Arabic (with right-to-left layout).

> **Status:** first public release (0.1.x). It is used daily by its author, but expect rough edges. There is no prebuilt download yet: you build it from source.

## What it does

- **Global hotkey.** Any combination, including modifier-only ones such as `Ctrl+Cmd`. Toggle or push-to-talk. An optional second hotkey dictates in English for that one recording, whatever language your provider is set to.
- **Eleven providers.** Groq Whisper, ElevenLabs Scribe, OpenAI, Cohere Transcribe, OpenRouter, Azure OpenAI, Azure Speech, Google Cloud Speech, Google Gemini, Inworld STT, and on-device Whisper (WhisperKit, no key, works offline once its model is downloaded).
- **Paste anywhere.** The result is pasted into the focused app, or only copied if you prefer.
- **Transcribe files.** WAV, MP3, M4A, AAC and AIFF. Export as TXT or Markdown, and as SRT or VTT when the provider returns word timestamps.
- **Clean-up.** Your own replacement dictionary, plus an optional LLM pass (clean up, translate to English, or polish as a prompt). If the LLM pass fails, the raw transcript is pasted.
- **A/B compare.** Send one recording to two providers and pick the better transcript.
- **History.** Past dictations with their audio, retry, and re-transcribe with another provider.
- **Model comparison.** Price per hour and a measured quality score for each model. See [Model ratings](#model-ratings) for how they were measured.

## Requirements

- macOS 14 (Sonoma) or later, Apple Silicon
- A recent Xcode with Swift 6 (developed and tested with Swift 6.4). The build uses Swift Package Manager; there is no Xcode project
- An API key for one cloud provider, or no key at all with on-device Whisper

## Install and run

```bash
git clone https://github.com/webdivs/TonoTap.git
cd TonoTap
./setup.sh        # checks your tools and builds
swift run         # starts the app
```

`swift run` starts a debug build from the terminal. For an app you can keep in `/Applications`:

```bash
./scripts/build.sh
open .build/release
```

That creates `TonoTap.app` and a DMG in `.build/release/`, signed ad-hoc for your own Mac. macOS treats every ad-hoc build as a new app, so it asks for the two permissions again after each rebuild. To sign with your own Developer ID instead, run `TONOTAP_TEAM_ID=<your Apple team id> ./scripts/build.sh`.

## First dictation

1. Start the app. It shows in the menu bar and the Dock.
2. Grant **Microphone** and **Accessibility** when asked. Accessibility is what lets the hotkey work in every app and lets TonoTap paste.
3. Open **Providers**, select a provider and set it up:
   - **Local Whisper**: download a model (no account needed), or
   - a cloud provider: paste its API key and click **Save Key**. [Groq](https://console.groq.com) has a free tier.
4. Click **Make Default** on that provider, unless it already shows **Default**.
5. Pick your dictation language in the provider's settings. The default is English.
6. Open the menu-bar menu and turn on **Listen for Shortcut**. On later launches it turns on by itself when both permissions are granted and the default provider is ready.
7. Click into any text field, press `Ctrl+Cmd+G`, speak, and press it again. The text appears at the cursor. The **Dictate** button in the window does the same without the hotkey.

You can change the hotkey under **General**.

## Privacy

- **No telemetry, no TonoTap server.** The app talks only to the provider you chose.
- **Audio leaves your Mac only for cloud providers.** It is sent to that provider under your own account and its terms. With Local Whisper the audio stays on your Mac. The model is downloaded once from Hugging Face, and the optional features below still use the network if you turn them on.
- **API keys** are stored in the macOS Keychain.
- **What a provider keeps is up to that provider.** Read its terms. TonoTap does not change a provider's own logging or retention. The one exception is Gemini: requests are sent with `store: false`, and TonoTap asks Google to delete the uploaded audio file after transcription (best effort: a failed delete is logged, not retried).
- **Recordings and history** are kept in `~/Library/Application Support/TonoTap/`. Audio is deleted after 7 days by default (1 day, 7 days, 30 days or forever) and limited to 2 GB: the oldest audio is removed after a recording and once an hour, so the folder can pass the limit for a short time.
- **The Activity Log contains your transcripts.** It stays in memory and is written to a file only when you press Export. Read it before you share it.
- **Optional features send more data** and are off by default: the LLM clean-up pass sends the transcript text to Groq, A/B compare sends the audio to a second provider, and Inworld voice profile asks Inworld to estimate speaker traits such as age and accent.

## Acceptable use

Record and transcribe people only with their knowledge and consent, and follow the law where you are. You are responsible for the terms of each provider you connect and for the cost of your API usage.

## Only run builds you trust

TonoTap needs Accessibility and Microphone access. A modified copy could misuse them. Build from this repository or use a file from its Releases page. See [SECURITY.md](SECURITY.md).

## Model ratings

The quality score in **Providers > Compare models** is word accuracy on the same two Arabic dictations (Egyptian dialect), run through the app in October 2026, minus one point when a model returns no punctuation. Models marked "Not tested" were added later. Prices are the providers' list prices at that time, except OpenRouter, where a price per hour was estimated from what a test recording was charged. Treat both as a rough guide: your language, accent and microphone will change the result, and prices change. The benchmark is in `Tests/TonoTapTests/ModelBenchmarkTests.swift`, so you can run it on your own recordings.

## Known limitations

- File transcription and retry with Local Whisper use the local model that is selected now, not the one named on the job.
- The text step (dictionary and LLM pass) follows your **Processing** settings at the moment a transcript arrives. A recording that is still pending, or retried later, is processed with the settings you have then, not the ones at recording time.
- Removing an API key while a recording is in progress does not cancel that recording's request. The key is dropped right after it.
- Provider error text can appear in the Activity Log and in History. Both stay on your Mac.

## Development

```bash
swift build        # debug build
swift format lint --strict -r --configuration .swift-format TonoTap Tests Package.swift   # style check, same as CI
swift test         # full test suite; uses a temp data folder and never touches the Keychain
```

Some tests call real APIs and are skipped unless you opt in. See [`.env.example`](.env.example) and [CONTRIBUTING.md](CONTRIBUTING.md).

How it fits together:

```
Hotkey (CGEventTap)
  -> DictationPipeline
  -> AudioRecorder (16 kHz mono WAV)
  -> TranscriptionProvider (one of eleven)
  -> TextReplacer -> optional LLM pass
  -> clipboard + paste (Cmd+V)
```

Adding a provider means one type that conforms to `TranscriptionProvider` and one entry in `ProviderRegistry`. More in [`docs/`](docs/README.md) and [`CLAUDE.md`](CLAUDE.md).

## Contributing

Bug reports and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) and the [Code of Conduct](CODE_OF_CONDUCT.md) first. Report security problems privately as described in [SECURITY.md](SECURITY.md).

## License

[Apache License 2.0](LICENSE). Third-party notices are in [NOTICE](NOTICE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Provider names and logos are trademarks of their owners. TonoTap is not affiliated with or endorsed by any of them.
