# Changelog

All notable changes to this project are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.1.0] - 2026-12-20

First public release.

### Added

- Dictation with a global hotkey (toggle or push-to-talk) and paste into the focused app
- Eleven speech-to-text providers: Groq Whisper, ElevenLabs Scribe, OpenAI, Cohere Transcribe, OpenRouter, Azure OpenAI, Azure Speech, Google Cloud Speech, Google Gemini (recorded and Live), Inworld STT, and on-device Whisper through WhisperKit
- Second hotkey that dictates in English for one recording
- File transcription with TXT, Markdown, SRT and VTT export
- Replacement dictionary and optional LLM pass (clean up, translate to English, polish as a prompt)
- A/B comparison of two providers on the same recording
- History with saved audio, retry, re-transcribe, retention period and storage limit
- Model comparison with price and measured quality
- Recording overlay, microphone picker, speaker labels, activity log
- English and Arabic interface with right-to-left layout
- Warning when an Azure endpoint is not a Microsoft-run host

### Privacy defaults

- Inworld voice profile is off unless you turn it on
- Only debug builds keep a copy of the latest recording for testing

[Unreleased]: https://github.com/webdivs/TonoTap/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/webdivs/TonoTap/releases/tag/v0.1.0
