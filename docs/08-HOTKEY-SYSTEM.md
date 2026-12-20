# 08: Hotkey System

## Overview

The hotkey system has two components:

1. **`KeyCodeMapping`**: parses a hotkey string like `"Ctrl+Shift+R"` into a `CGKeyCode` and `CGEventFlags`
2. **`HotkeyManager`**: listens for that key combination system-wide using a `CGEvent` tap

---

## KeyCodeMapping

**File:** `TonoTap/Services/Hotkey/KeyCodeMapping.swift`

### Parsing

```swift
KeyCodeMapping.parse("F6")
// → (keyCode: 0x61, flags: [])

KeyCodeMapping.parse("Ctrl+Shift+R")
// → (keyCode: 0x0F, flags: [.maskControl, .maskShift])

KeyCodeMapping.parse("invalid")
// → nil
```

The parser:
1. Strips `<` and `>` (for `<F6>` style strings)
2. Splits on `+`
3. Treats all but the last token as modifiers
4. Looks up the last token as a key name
5. Returns `nil` if any lookup fails

### Supported Modifiers

| Input string | CGEventFlags |
|-------------|-------------|
| `ctrl` / `control` | `.maskControl` |
| `shift` | `.maskShift` |
| `alt` / `option` | `.maskAlternate` |
| `cmd` / `command` / `meta` | `.maskCommand` |

### Supported Keys

**Letters:** A-Z (macOS virtual keycodes, hardware-independent)

**Digits:** 0-9

**Function keys:** F1-F20

**Special keys:**
| Name | Description |
|------|------------|
| `space` | Space bar |
| `return` / `enter` | Return key |
| `tab` | Tab key |
| `escape` / `esc` | Escape |
| `delete` / `backspace` | Delete |
| `forwarddelete` | Forward delete |
| `home` / `end` | Home / End |
| `pageup` / `pagedown` | Page Up / Down |
| `up` / `down` / `left` / `right` | Arrow keys |

### Validation in SettingsView
Before saving a hotkey:
```swift
guard KeyCodeMapping.parse(hotkey) != nil else {
    // show "Invalid hotkey" alert
}
```

---

## HotkeyManager

**File:** `TonoTap/Services/Hotkey/HotkeyManager.swift`

### What Is a CGEvent Tap?

A `CGEvent` tap is a low-level CoreGraphics API that intercepts system-wide input events before they reach any application. It requires Accessibility permission to create.

```swift
CGEvent.tapCreate(
    tap: .cgSessionEventTap,         // session level (all apps)
    place: .headInsertEventTap,      // first in the processing chain
    options: .defaultTap,
    eventsOfInterest: eventMask,     // keyDown + keyUp (+ flagsChanged for PTT)
    callback: hotkeyCallback,
    userInfo: selfPointer            // reference to HotkeyManager
)
```

Returning `nil` from the callback **consumes** the event: it never reaches the target application. This means pressing the hotkey while typing in another app won't insert a character.

### Dedicated Thread

The event tap must run on a `CFRunLoop`. Rather than blocking the main run loop, a dedicated `Thread` is created:

```swift
let thread = Thread {
    let rl = CFRunLoopGetCurrent()
    self.runLoop = rl
    CFRunLoopAddSource(rl, source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    CFRunLoopRun()    // blocks the thread until CFRunLoopStop is called
}
thread.name = "hotkey-cgeventtap"
thread.qualityOfService = .userInteractive
thread.start()
```

### Event Handling

#### Push-to-Talk mode
```
keyDown → if not already active → call onStart()
keyUp   → if was active → call onStop()
```
The `isActive` flag (protected by `NSLock`) prevents `onStart()` from firing on key repeat.

#### Toggle mode
```
keyDown → toggle isActive
         → if now true: call onStart()
         → if now false: call onStop()
```

### Auto-Reactivation

The system can disable an event tap if it becomes unresponsive (e.g., during high CPU load). The C callback handles this:

```swift
if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
    manager.reEnableTap()  // CGEvent.tapEnable(tap, enable: true)
}
```

### Thread Safety

`HotkeyManager` is `@unchecked Sendable`. All shared mutable state (`isActive`, `runLoop`) is protected by `NSLock`. The callbacks `onStart` and `onStop` are `@Sendable` closures that dispatch back to `@MainActor`:

```swift
onStart: { [weak self] in
    Task { @MainActor in self?.startRecording() }
}
```

### Lifecycle

```
HotkeyManager.init?()  →  parses hotkey  →  nil if invalid
        ↓
HotkeyManager.start()  →  creates tap, starts thread + run loop
        ↓
(events fire → onStart / onStop callbacks)
        ↓
HotkeyManager.stop()   →  disables tap, stops run loop, nils refs
```

`DictationPipeline.stop()` always calls `hotkeyManager?.stop()` before releasing the reference.

---

## Why Not Carbon RegisterEventHotKey?

The classic `Carbon.RegisterEventHotKey` API only fires when the registering app is frontmost: it doesn't work for background menu-bar apps. `CGEvent.tapCreate` fires for all applications regardless of focus.

---

## Common Hotkey Examples

| String | Effect |
|--------|--------|
| `F6` | Function key F6, no modifiers |
| `F7` | Function key F7 |
| `Ctrl+Shift+Space` | Control + Shift + Space |
| `Ctrl+Shift+R` | Control + Shift + R |
| `Cmd+Shift+D` | Command + Shift + D |
| `Alt+F4` | Option + F4 |

> **Note:** Avoid hotkeys used by the system (e.g., `Cmd+Space` for Spotlight, `Cmd+Tab` for app switcher) or they will be consumed and not reach those apps.
