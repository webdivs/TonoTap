# Contributing to TonoTap

Thanks for helping. This page tells you how to build, test and send a change.

## Build and test

You need macOS 14 or later on Apple Silicon and a recent Xcode with Swift 6 (the project is developed and tested with Swift 6.4).

```bash
swift build
swift test
swift run
```

Code style is checked by `swift format` (settings in `.swift-format`: 4 spaces, no line-length limit). CI fails on any finding, so format before you push:

```bash
swift format format -i -r --configuration .swift-format TonoTap Tests Package.swift   # fix
swift format lint --strict -r --configuration .swift-format TonoTap Tests Package.swift  # check
```

CI formats with Xcode 27.3. A different Xcode can format a few lines differently.

- There is no Xcode project. Use `swift build`, not `xcodebuild`.
- `swift build` is the source of truth. Editors sometimes show false "Cannot find type" errors in test files.
- Tests use a temporary data folder and skip the Keychain, so they are safe to run on a machine where you also use the app.

### Tests that call real services

A few tests are skipped unless you set environment variables: provider end-to-end checks and the model benchmark. They use your own API keys and cost money. The end-to-end checks upload the WAV file you name in `TONOTAP_E2E_AUDIO`, so choose a recording you are willing to send. Copy `.env.example` to `.env`, fill in what you need, and load it:

```bash
set -a; source .env; set +a
swift test --filter OpenRouterTranscriberTests
```

`.env` is ignored by git. Never commit a key.

## Before you open a pull request

- `swift format lint` (command above), `swift build` and `swift test` pass.
- New logic that can break has a test.
- User-visible text is added in both languages: `L10n.t("English", "عربي")`. If you do not write Arabic, say so in the pull request and someone will help.
- Docs in `docs/` and `CLAUDE.md` still match what you changed.
- You added a line under "Unreleased" in `CHANGELOG.md` for anything a user would notice.
- The change does one thing. Open separate pull requests for unrelated work.

## Rules the code depends on

These are easy to break by accident. `CLAUDE.md` explains each one.

- The App Sandbox stays off and Hardened Runtime stays on. The hotkey listener does not work in the sandbox.
- WhisperKit uses `cpuAndGPU` for every unit. The Neural Engine path adds a compile wait of a minute or more.
- Floating panels host SwiftUI through `NSHostingController` with `sizingOptions = []` and a fixed-size root view. Other setups crash on macOS 26.
- API keys live only in the Keychain. Never write a key to a file, a log, or `UserDefaults`.
- File paths for user data come from `AppPaths`. Do not build a path to Application Support yourself.
- New network destinations need a reason. The app has no telemetry and must stay that way.

## Adding a provider

1. Write a type that conforms to `TranscriptionProvider` in `TonoTap/Services/Transcription/`.
2. Add one `ProviderDescriptor` to `ProviderRegistry`.
3. Add its models to `ModelRatings` (the test suite fails if one is missing) and to `ModelCatalog`.
4. Add request-shape and response-decoding tests that do not need the network.

## Reporting bugs and ideas

Use the issue templates. For a bug, include your macOS version, the provider and model, and the lines from the Activity Log. The log contains your transcripts, so remove anything private first.

Security problems go to the private channel in [SECURITY.md](SECURITY.md), not to public issues.

## License of contributions

By sending a contribution you agree that it is licensed under the Apache License 2.0, the same as the project.
