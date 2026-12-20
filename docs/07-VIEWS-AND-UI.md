# 07: Views & UI

The UI follows macOS 26 (Tahoe) conventions and Apple's HIG. It was redesigned in build 11 (September 2026). The reference mockups are the "TonoTap macOS Redesign" design canvas.

## Design system

**Code:** `Utilities/DesignTokens.swift`, `Views/Shared/AppComponents.swift`.

- **One accent colour.** `AppColors.brand` is deep teal: `#0F766E` in light mode and `#5FB3AB` in dark mode, so it keeps 4.5:1 contrast as text in both. The app icon uses a brighter teal, `#2DD4BF`, on its dark tile. `AppColors.brandTint` is the same colour at 13% for selected rows, chips and icon tiles.
- **Semantic colours only.** Red, orange and green (system colours) mean error, warning and success, nothing else. There are no gradients and no decorative shadows.
- **Flat, no Liquid Glass anywhere**. `.appGlass(in:)` now draws a flat panel with a hairline border, `.appProminentButton()` is a solid brand-colour button and `.appGlassButton()` is bordered. The names are kept so call sites did not change.
- **Selection is a solid brand fill with a check** (Processing mode cards). Sidebar rows use `brandTint`. Text on the brand colour uses `AppColors.onBrand`.
- **Settings screens use `DeskForm { Section }`** (`Views/Shared/DeskShell.swift`). The native grouped `Form` caps its cards at about 703 pt and centres them, which broke the rule that page content lines up with the header on both sides. On macOS 15+ `DeskForm` draws the same Sections as flat full-width cards (`ForEach(sections:)`); macOS 14 falls back to the grouped Form.
  - Rows keep the Form layout through `DeskSwitchToggleStyle`, `DeskLabeledContentStyle` and `DeskPicker` (use `DeskPicker` instead of `Picker` inside a `DeskForm`).
  - For a row's secondary line, put a second `Text` in the control's label.
  - Section footers use `FormFooter`; inline problems use `FormNotice`.
- **Page padding** comes from `deskPagePadding(rtl:)`: 20 pt on both sides, plus 64 pt on the side the window buttons cover when the UI language and the system language read in opposite directions (Arabic UI on an English Mac).
- **Shared pieces:**

  | Piece | What it is |
  |---|---|
  | `IconTile` | SF Symbol in a rounded tile |
  | `StatusChip` | Capsule label |
  | `KeyCaps` | Renders "Ctrl+Cmd+G" as ⌃⌘G; `KeyCaps.compact` gives the string form |
  | `PipelineStatusLabel` | Pipeline status dot and text |
  | `DictateToolbarButton` | The header's start/stop dictation button |
  | `DeskSidebar`, `DeskHeader`, `DeskSearchField` | The desktop shell: sidebar on the canvas, page header (title, sub line, actions), header search |
  | `ProviderLogo` / `ProviderBrand` | Real provider logos, embedded as SVG text (no resource bundle) |
  | `SpeakerTurnsView`, `RenameSpeakersSheet` | Gemini speaker turns with a fixed colour per speaker |
  | `GeminiOptionsSection` | One copy of the Gemini style, labels, timestamps and vocabulary controls, used by Providers, Transcribe File and Re-transcribe |
  | `AudioPlayerBar` + `AudioPlaybackModel` | History audio player |
  | `TextDirection.isRightToLeft` | Aligns Arabic transcripts right-to-left inside English UI |

- **Bilingual.** Every string uses `L10n.t(en, ar)`. The window mirrors for Arabic. Key caps, media controls and numbers stay left-to-right.

## Main window (`Views/Settings/SettingsView.swift`)

Desktop shell: hidden title bar (`.windowStyle(.hiddenTitleBar)`), a flat sidebar on the window canvas (240 pt, an icon rail of 68 pt below 1000 pt of window width, no toggle), and one content panel. The panel header holds the page title, its sub line and the Dictate button; History and Activity Log draw their own header with search and actions. It opens on History.

| Section | Items |
|---|---|
| Library | History, Transcribe File |
| Settings | General, Providers, Processing |
| Diagnostics | Activity Log |

- The toolbar always carries the **Dictate** button (`DictateToolbarButton`). It replaces the old Quick Dictate card.
- The sidebar ends in a small non-critical status line: pipeline state and active provider.
- Default window size is 1040×720; the minimum is 900×600.

| Pane | File | Layout |
|---|---|---|
| History | `Views/HistoryPane.swift`, `HistoryDetailView.swift`, `HistoryAttemptRow.swift` | See **History** below |
| Transcribe File | `Views/Settings/TranscribeFilePane.swift` + `TranscribeFileDropZone.swift` | See **Transcribe File** below |
| General | `GeneralSettingsPane.swift` | Grouped form, in order: Keyboard shortcuts (with `HotkeyRecorderView`), Recording (overlay, stop after silence, lower other audio), After transcription, Audio storage, App, Permissions (live granted/needed status) |
| Providers | `ProvidersPane.swift` + `CloudProviderDetail.swift` / `LocalWhisperDetail.swift` | See **Providers** below |
| Processing | `ProcessingPane.swift` | Four mode cards (Off, Clean up, Translate to English, Polish as prompt), mode settings (LLM model, extra instructions), then the replacement dictionary |
| Activity Log | `LogPane.swift` | See **Activity Log** below |

### History

- **List-detail layout.**
- **The list:**
  - Scope picker: All / Microphone / Files.
  - Day sections: Today, Yesterday, then dates.
  - Each row shows an icon, the title, the time, a two-line preview and a status/meta line.
  - Search is the toolbar's `.searchable`.
  - Clear History… is a toolbar button with a confirmation dialog.
- **The detail:**
  - Header with a glass group of actions: Copy, Export (TXT, Markdown, SRT, VTT, WAV), Re-transcribe, Delete.
  - `AudioPlayerBar`.
  - The transcript, with a Processed/Raw toggle when both exist.
  - Attempts list: `HistoryAttemptRow` with In use / Use This / Retry / Transcribe Offline / Copy.

### Transcribe File

- A grouped form. With no file loaded it shows the drop zone.
- Once a file is loaded, a file row replaces the drop zone, followed by these sections:
  - Transcribe with: provider, model, language.
  - Gemini options (Gemini only).
  - Output.
  - Transcribe action row with progress.
  - Result, with Copy and an Export menu.

### Providers

- List-detail layout.
- The list shows every provider's readiness dot. Readiness is cached in `@State`, because Keychain reads must not run in a body that re-renders with the audio level.
- A/B comparison sits under the list.
- The detail is a grouped form:
  - Header, with Default or Make Default.
  - API key: field, Save, Test, Remove.
  - Transcription.
  - Compare models (`Views/Shared/ModelComparisonSection.swift`): every model of the provider with price per hour and minute, a 5-dot quality meter, seconds for a 13 s clip, and Most accurate / Cheapest badges. Tapping a row selects the model. Data: `Utilities/ModelRatings.swift`. Local Whisper shows the same list.
  - Initial prompt (Groq, OpenAI).
  - Voice Profile (Inworld).
  - Microphone and Gemini options (Gemini).

### Activity Log

- Filter, sort, text size, Copy, Export and Clear live in the window toolbar. Search is `.searchable`.
- The log list is monospaced with a level pill per row.
- A status bar shows the entry count and an Auto-scroll checkbox.

### Re-transcribe sheet (`Views/ReTranscribeSheet.swift`)

- A 540×600 grouped form with three sections: Transcribe with, Gemini options, and Output.
- Output has "Apply text processing", off by default for a fair comparison.
- Cancel is bound to Esc and Transcribe to Return.

## Menu bar (`Views/MenuBarView.swift`)

`MenuBarExtra` uses **`.menuBarExtraStyle(.menu)`**. HIG says a menu bar extra shows a menu, not a popover.

- **Menu items, in order:**
  1. Status line and detail line: provider, language, last latency.
  2. Start Dictating / Stop and Transcribe.
  3. Language, Provider and Post-Processing pickers (submenus).
  4. Listen for Shortcut toggle.
  5. Recent transcripts (click to copy).
  6. Voice Profile submenu (after an Inworld transcription).
  7. Open TonoTap, Grant Permissions… (only if missing), Quit.
- The Language picker calls `AppSettings.setDictationLanguage(_:forProvider:)` on the **active** provider, in that provider's own format:

  | Provider | Arabic | English |
  |---|---|---|
  | Google | `ar-SA` | `en-US` |
  | Gemini | `ar-EG` | `en-US` |
  | All others | `ar` | `en` |

  A regional variant the user already chose is kept.
- **Menu bar icon** (`MenuBarIconView` in `App/TonoTapApp.swift`) is a template symbol that follows the state: `mic.fill`, `record.circle`, `waveform`, `exclamationmark.triangle`, or `arrow.down.circle` while the local model loads. The language badge sits next to it.
- `MenuBarIconView` also hosts the launch `onReceive` handlers that open the main and Permissions windows. Keep them when changing the label.

## Recording overlay (`Views/RecordingOverlayView.swift`, `Services/System/RecordingOverlayManager.swift`)

- A glass capsule that hugs its content. It widens to 420 pt with a second row when a Gemini Live preview exists.
- **Phases (`OverlayPhase`):**

  | Phase | Shows |
  |---|---|
  | `recording` | Red pulsing dot, 9-bar waveform, timer, language chip. When no input is detected it shows the no-input warning and shakes. |
  | `transcribing(label)` | Spinner and the model name |
  | `postProcessing(badge)` | Mode badge |
  | `success(seconds)` | Hides after 1.1 s |
  | `failed(reason)` | **New.** Stays for 4 s. The reason comes from `DictationPipeline.overlayFailureMessage(for:)`: offline, timeout, key rejected, rate limited, "retry it from History" for job failures, otherwise "see the Activity Log". Too-short and no-audio recordings use it too. |

- **Hard constraint (do not break):** the panel embeds SwiftUI through `NSHostingController` with `sizingOptions = []`, and the root is pinned to 440×112. The capsule sizes itself *inside* that fixed frame. See `.claude/CLAUDE.md`.
- The panel ignores mouse events, so the overlay has no buttons. Retry lives in History.

## A/B chooser (`Services/System/ComparisonWindowManager.swift`)

- A glass panel, fixed at 640×340 by the same NSHostingController rule.
- Two candidate cards. Each shows the provider, time and confidence, the transcript, and a prominent **Use This** button.
- Words the other provider heard differently are tinted, using `Utilities/WordDiff.swift` (a word-level LCS that ignores punctuation and case).
- The panel is non-activating so the paste target keeps focus, which is why it has no keyboard shortcuts. It closes without pasting after 45 s.

## HotkeyRecorderView (`Views/HotkeyRecorderView.swift`)

- Click-to-record: captures the next key combination and produces a string such as `"Ctrl+Cmd+G"` for `KeyCodeMapping.parse()`.
- It uses `NSEvent.addLocalMonitorForEvents(matching: .keyDown)` while recording and ignores bare modifier presses.
- It removes the monitor on disappear.
- `GeneralSettingsPane` validates the combo and persists it right away. The English shortcut must differ from the dictation shortcut.

## Permissions window (`Views/PermissionsView.swift`)

- Accessibility and Microphone cards, each with a granted state and Open Settings / Grant Access buttons.
- Numbered steps, then Re-check and Continue / Skip.
- Permissions are re-checked automatically every 3 s.
- The window uses solid accent fills, no gradients.
