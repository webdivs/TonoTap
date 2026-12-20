# 03: App Lifecycle

## Entry Point

**File:** `TonoTap/App/TonoTapApp.swift`

```swift
@main
struct TonoTapApp: App { ... }
```

The `@main` attribute designates this as the application entry point. SwiftUI's `App` protocol replaces the traditional `main.swift` / `NSApplicationMain`.

---

## AppDelegate

```swift
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            NotificationCenter.default.post(name: .appReadyToShowPermissions, object: nil)
            NotificationCenter.default.post(name: .appShouldOpenMainWindow, object: nil)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { NotificationCenter.default.post(name: .appShouldOpenMainWindow, object: nil) }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
```

**Why the delay?**  
SwiftUI `Window` scenes are registered asynchronously. If `openWindow(id:)` is called before the scene is ready, it silently fails. The 0.4 s delay ensures all scenes are registered before any window is opened.

**`applicationShouldHandleReopen`**: clicking the Dock icon when all windows are closed re-opens the Settings window via the `.appShouldOpenMainWindow` notification.

**`applicationShouldTerminateAfterLastWindowClosed` → false**: the app stays alive when the Settings window is closed; the menu bar icon keeps it running.

---

## Scenes

### MenuBarExtra
```swift
MenuBarExtra {
    MenuBarView(appState: appState)   // dropdown content
} label: {
    MenuBarIconView(appState: appState)  // menu bar icon
}
```

- The `label` is `MenuBarIconView`, which also hosts the `.onReceive` listener for `.appReadyToShowPermissions`.
- The label renders a compact microphone symbol next to the active dictation language code, keeping it visually distinct from the macOS input-source switcher without using the full app icon.
- The content is `MenuBarView`: rendered as a native macOS popover.

### Window("settings")
```swift
Window("TonoTap", id: "settings") {
    SettingsView(appState: appState)
}
.defaultSize(width: 720, height: 520)
.defaultPosition(.center)
.windowResizability(.contentSize)
```

- A standard resizable window. Opened via `openWindow(id: "settings")`.
- Previously used the `Settings { }` scene, which was replaced with `Window` to allow full resizability and normal window behavior.

### Window("permissions")
```swift
Window("Permissions", id: "permissions") {
    PermissionsView(appState: appState)
        .frame(minWidth: 520, minHeight: 420)
}
.windowResizability(.contentSize)
.defaultPosition(.center)
```

- Opened automatically on first launch if permissions are missing.
- Also accessible from the Settings window and the menu bar.

---

## Permissions Auto-Launch Flow

```
App launches
    │
    ▼
AppState.init()
    │  checks PermissionService.allPermissionsGranted
    │  if false → showPermissions = true
    │
    ▼
AppDelegate.applicationDidFinishLaunching (after 0.4 s)
    │  posts .appReadyToShowPermissions
    │  posts .appShouldOpenMainWindow
    │
    ▼
MenuBarIconView.onReceive(.appReadyToShowPermissions)
    │  if appState.showPermissions → openWindow(id: "permissions")
    │
MenuBarIconView.onReceive(.appShouldOpenMainWindow)
    │  → openWindow(id: "settings")
    │
    ▼
Both windows appear (SwiftUI handles focus/ordering: no manual window level manipulation)
```

---

## Window Management

TonoTap is a **Dock + menu bar** app (no `LSUIElement` key in Info.plist). This means:

- SwiftUI's `openWindow(id:)` is sufficient to bring windows to the front, no manual `makeKeyAndOrderFront` or `window.level = .floating` needed.
- `NSApp.activate()` is used only before presenting system panels (e.g., `NSSavePanel` in `HistoryPane`) as a safety measure.
- `WindowBringer.swift` (`FloatingWindowModifier`) was **deleted**: it was an LSUIElement workaround that caused constraint crashes when used with `Window` scenes.

### Closing the Permissions window programmatically
`@Environment(\.dismiss)` is unreliable for `Window` scenes (it works for sheets, not top-level windows). Instead, the window is closed by title lookup:
```swift
NSApplication.shared.windows
    .first { $0.title == "Permissions" }?
    .close()
```

---

## AppState Initialization

```swift
@StateObject private var appState = AppState()
```

`AppState.init()`:
1. Loads `AppSettings` from `~/Library/Application Support/TonoTap/settings.json`
2. Loads `HistoryItem` array via `HistoryStore.decodeHistory` (backward-compatible with legacy `[TranscriptionEntry]`)
3. Loads pending `TranscriptionJob` records from `pending_jobs.json` via `RetryCoordinator` (survives restart), restores `AudioAsset.isPendingProtected = true`
4. Starts `NWPathMonitor`; when connectivity restores, `RetryCoordinator.handleConnectivityRestored` runs only if `autoRetryEnabled == true` (default off, opt-in, at most once per pending job, never for permanent errors)
5. Runs `RetentionService.cleanupExpiredAssets` / `enforceStorageLimit` (7-day / 2 GB defaults; choices 1d/7d/30d/forever and 500MB/1GB/2GB/5GB/unlimited; pending-protected audio skipped)
6. Checks permissions and sets `showPermissions`
7. Appends first log entry
8. Subscribes to `$isDictationEnabled` via Combine to start/stop the pipeline
9. `DictationPipeline` hands WAV to `TranscriptionJobEngine` (immutable snapshot); `saveHistoryAtomically` (prettyPrinted + sortedKeys → `history.json.tmp` → replaceItem) surfaces failure via `lastError` + log without discarding in-memory history or deleting audio; delayed success copies to clipboard + `DelayedResultNotifier` (UNUserNotification) only, never `PasteService.pasteViaCmdV`

---

## Notification Names

| Name | Purpose |
|------|---------|
| `.appReadyToShowPermissions` | Posted by AppDelegate 0.4 s after launch; `MenuBarIconView` opens Permissions window if `showPermissions == true` |
| `.appShouldOpenMainWindow` | Posted at launch and when Dock icon is clicked (no windows visible); `MenuBarIconView` opens the Settings window |
