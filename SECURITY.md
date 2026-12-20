# Security policy

## Supported versions

Only the latest release gets security fixes.

## Reporting a vulnerability

Please do not open a public issue for a security problem.

Report it privately: open the repository's **Security** tab and choose **Report a vulnerability**, or go to https://github.com/webdivs/TonoTap/security/advisories/new. Include the app version (`CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist`), your macOS version, and steps to reproduce.

You should get a first answer within 7 days. Once a fix is released, the advisory is published and you are credited unless you ask not to be.

## What TonoTap can access

TonoTap is a dictation app, so it needs strong permissions. Know what you are granting:

- **Accessibility.** Needed for the global hotkey and for pasting. The hotkey listener is an event tap that sees key events for the whole session. TonoTap only compares them with your configured shortcuts. It does not store or send keystrokes.
- **Microphone.** Audio is recorded only between a start and a stop that you trigger.
- **Network.** Audio goes to the speech provider you chose, using your own API key. With on-device Whisper the audio stays on the Mac; the model is downloaded once from Hugging Face. Two optional features still use the network when you turn them on, whichever provider is active: the LLM clean-up pass sends the transcript text to Groq, and A/B compare sends the audio to the second provider. TonoTap has no server and no telemetry.
- **Keychain.** API keys are stored in the macOS Keychain, never in settings files. TonoTap does not log them.
- **Activity Log and History.** They hold your transcripts and the error text a provider returns. They stay on the Mac. Read an exported log before you share it.

The App Sandbox is off because an event tap does not work inside it. Hardened Runtime is on.

## Only run builds you trust

Because of these permissions, a modified copy of this app could record keystrokes or audio. Install TonoTap only from this repository: build it yourself, or use a file from this repository's Releases page. Do not grant Accessibility to a copy from anywhere else.

To check who signed an app:

```bash
codesign -dv --verbose=4 /Applications/TonoTap.app 2>&1 | grep -E 'Authority|TeamIdentifier'
```

## In scope

- Leaking an API key, audio, or transcript to a place the user did not choose
- Reading or deleting files outside the app's data folder
- Running code through a crafted audio file, settings file, or provider response
- Problems in the build script or CI workflows

## Out of scope

- Attacks that need an already compromised Mac or user account
- Vulnerabilities in a provider's API or in macOS itself (report those to the vendor)
