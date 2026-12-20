import CoreGraphics
import Foundation
import os.log

/// Listens for one or more hotkey combos on a single CGEventTap and reports
/// which binding triggered, so different combos can carry different meanings
/// (e.g. primary = dictate in Arabic, secondary = dictate in English).
///
/// Overlap disambiguation: when a modifier-only combo (Ctrl+Alt) is a prefix of
/// a modifier+key combo (Ctrl+Alt+E), the modifier-only TOGGLE fires on
/// release of the modifiers, and only if no key combo consumed that hold.
/// Push-to-talk modifier-only combos still start on press (hold-to-record).
final class HotkeyManager: @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.webdivs.TonoTap", category: "HotkeyManager")

    struct Binding {
        let id: String
        let hotkey: String
        let parsed: ParsedHotkey
    }

    let bindings: [Binding]
    private let mode: HotkeyMode
    /// Called with the id of the binding that started the session.
    private let onStart: @Sendable (String) -> Void
    private let onStop: @Sendable () -> Void
    var onLog: (@Sendable (String) -> Void)?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var thread: Thread?
    private var runLoop: CFRunLoop?

    private let lock = NSLock()
    /// id of the binding whose session is active, nil when idle.
    private var activeBindingID: String?
    /// Whether the active binding's main (non-modifier) key is held (PTT).
    private var mainKeyDown = false
    /// Modifier set held at the previous flagsChanged event.
    private var currentHeldFlags: CGEventFlags = []
    /// True once any key combo fired during the current modifier hold:
    /// suppresses the modifier-only falling-edge trigger for that hold.
    private var keyComboFiredDuringHold = false

    /// Mask of modifier flags we care about for matching
    private static let relevantMask: CGEventFlags = [.maskControl, .maskShift, .maskAlternate, .maskCommand]

    /// Builds a manager for the given (id, hotkey) pairs. Combos that fail to
    /// parse are skipped (reported via `invalidHotkeys`). Returns nil when no
    /// combo is valid.
    init?(
        bindings specs: [(id: String, hotkey: String)],
        mode: HotkeyMode,
        onStart: @escaping @Sendable (String) -> Void,
        onStop: @escaping @Sendable () -> Void
    ) {
        var parsed: [Binding] = []
        var invalid: [String] = []
        for spec in specs {
            if let p = KeyCodeMapping.parse(spec.hotkey) {
                parsed.append(Binding(id: spec.id, hotkey: spec.hotkey, parsed: p))
            } else if !spec.hotkey.isEmpty {
                invalid.append(spec.hotkey)
            }
        }
        guard !parsed.isEmpty else { return nil }
        self.bindings = parsed
        self.invalidHotkeys = invalid
        self.mode = mode
        self.onStart = onStart
        self.onStop = onStop
    }

    /// Hotkey strings from init that failed to parse (skipped).
    let invalidHotkeys: [String]

    func start() {
        // Listen for keyDown, keyUp, and flagsChanged (modifier key press/release)
        let eventMask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue)

        let selfPointer = Unmanaged.passUnretained(self).toOpaque()

        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: eventMask,
                callback: hotkeyCallback,
                userInfo: selfPointer
            )
        else {
            Self.logger.error("Failed to create CGEventTap. Check Accessibility permissions.")
            onLog?("Hotkey: failed to create CGEventTap, Accessibility permission missing")
            return
        }

        self.tap = tap

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.runLoopSource = source

        let thread = Thread {
            let rl = CFRunLoopGetCurrent()
            self.lock.withLock { self.runLoop = rl }
            CFRunLoopAddSource(rl, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            CFRunLoopRun()
        }
        thread.name = "hotkey-cgeventtap"
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()

        let combos = bindings.map(\.hotkey).joined(separator: ", ")
        Self.logger.info("CGEventTap started. bindings=[\(combos)], mode=\(self.mode.displayName)")
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }

        lock.withLock {
            if let rl = runLoop {
                CFRunLoopStop(rl)
                runLoop = nil
            }
        }

        // Invalidate the tap's mach port so the kernel resource is released:
        // the pipeline restarts the manager on settings changes, and without
        // this each restart leaked a port.
        if let tap {
            CFMachPortInvalidate(tap)
        }

        tap = nil
        runLoopSource = nil
        thread = nil

        lock.withLock {
            activeBindingID = nil
            mainKeyDown = false
            currentHeldFlags = []
            keyComboFiredDuringHold = false
        }
    }

    fileprivate func reEnableTap() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: true)
            onLog?("Hotkey: re-enabled CGEventTap after system timeout")
        }
    }

    // MARK: - Event Handling

    fileprivate func handleEvent(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let eventKeyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let eventFlags = event.flags.intersection(Self.relevantMask)

        switch type {
        case .keyDown:
            return handleKeyDown(eventKeyCode: eventKeyCode, eventFlags: eventFlags, event: event)
        case .keyUp:
            return handleKeyUp(eventKeyCode: eventKeyCode, event: event)
        case .flagsChanged:
            handleFlagsChanged(eventFlags: eventFlags)
            return Unmanaged.passRetained(event)  // never consume modifier events
        default:
            return Unmanaged.passRetained(event)
        }
    }

    private func handleKeyDown(eventKeyCode: CGKeyCode, eventFlags: CGEventFlags, event: CGEvent) -> Unmanaged<CGEvent>? {
        guard
            let binding = bindings.first(where: {
                $0.parsed.keyCode == eventKeyCode && $0.parsed.flags == eventFlags
            })
        else {
            return Unmanaged.passRetained(event)
        }

        // A key combo fired: its modifiers must not also trigger a
        // modifier-only combo when released.
        lock.withLock { keyComboFiredDuringHold = true }

        switch mode {
        case .toggle:
            let action: SessionAction = lock.withLock {
                if activeBindingID == nil {
                    activeBindingID = binding.id
                    return .start(binding.id)
                } else {
                    activeBindingID = nil
                    return .stop
                }
            }
            fire(action)

        case .pushToTalk:
            let action: SessionAction? = lock.withLock {
                guard activeBindingID == nil else { return nil }
                activeBindingID = binding.id
                mainKeyDown = true
                return .start(binding.id)
            }
            if let action { fire(action) }
        }
        return nil  // consume
    }

    private func handleKeyUp(eventKeyCode: CGKeyCode, event: CGEvent) -> Unmanaged<CGEvent>? {
        guard mode == .pushToTalk else { return Unmanaged.passRetained(event) }

        let action: SessionAction? = lock.withLock {
            guard let activeID = activeBindingID,
                let active = bindings.first(where: { $0.id == activeID }),
                active.parsed.keyCode == eventKeyCode
            else { return nil }
            activeBindingID = nil
            mainKeyDown = false
            return .stop
        }
        if let action {
            fire(action)
            return nil  // consume
        }
        return Unmanaged.passRetained(event)
    }

    private func handleFlagsChanged(eventFlags: CGEventFlags) {
        var actions: [SessionAction] = []

        lock.withLock {
            let previous = currentHeldFlags
            currentHeldFlags = eventFlags

            for binding in bindings where binding.parsed.keyCode == nil {
                let target = binding.parsed.flags
                let wasMatching = previous == target
                let matchesNow = eventFlags == target

                switch mode {
                case .pushToTalk:
                    // Hold-to-record: rising edge starts, leaving the set stops.
                    if matchesNow && !wasMatching && activeBindingID == nil {
                        activeBindingID = binding.id
                        actions.append(.start(binding.id))
                    } else if !matchesNow && wasMatching && activeBindingID == binding.id {
                        activeBindingID = nil
                        actions.append(.stop)
                    }

                case .toggle:
                    // Fire on the falling edge, and only when no key combo
                    // consumed this hold, so Ctrl+Alt (toggle) and Ctrl+Alt+E
                    // (dictate English) can coexist.
                    if wasMatching && !matchesNow && !keyComboFiredDuringHold {
                        if activeBindingID == nil {
                            activeBindingID = binding.id
                            actions.append(.start(binding.id))
                        } else {
                            activeBindingID = nil
                            actions.append(.stop)
                        }
                    }
                }
            }

            // PTT with a keyed binding: releasing a required modifier stops.
            if mode == .pushToTalk, mainKeyDown,
                let activeID = activeBindingID,
                let active = bindings.first(where: { $0.id == activeID }),
                active.parsed.keyCode != nil,
                !active.parsed.flags.isSubset(of: eventFlags)
            {
                activeBindingID = nil
                mainKeyDown = false
                actions.append(.stop)
            }

            // Hold session ends when all modifiers are released.
            if eventFlags.isEmpty {
                keyComboFiredDuringHold = false
            }
        }

        for action in actions { fire(action) }
    }

    // MARK: - Session actions

    private enum SessionAction {
        case start(String)
        case stop
    }

    private func fire(_ action: SessionAction) {
        switch action {
        case .start(let id):
            onLog?("Hotkey [\(id)]: starting recording")
            onStart(id)
        case .stop:
            onLog?("Hotkey: stopping recording")
            onStop()
        }
    }
}

// MARK: - C Callback

private func hotkeyCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    // Handle tap being disabled by the system: re-enable it
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let userInfo {
            let manager = Unmanaged<HotkeyManager>.fromOpaque(userInfo).takeUnretainedValue()
            manager.reEnableTap()
        }
        return Unmanaged.passRetained(event)
    }

    guard let userInfo else {
        return Unmanaged.passRetained(event)
    }

    let manager = Unmanaged<HotkeyManager>.fromOpaque(userInfo).takeUnretainedValue()
    return manager.handleEvent(type, event)
}
