import Carbon.HIToolbox
import SwiftUI

/// A button that records a key combination. The combo is finalized **when you
/// release all keys**, so you press the keys together, let go, and whatever you
/// were holding is saved.
///
/// Accepts 2- or 3-key combos, including:
/// - modifier-only combos, e.g. `Ctrl+Cmd` (hold both, release to record)
/// - modifier+key combos, e.g. `Cmd+G` or `Ctrl+Cmd+G`
///
/// Single keys are rejected (minimum two). Press Escape to cancel.
/// Output is a string like "Ctrl+Cmd+G" or "Ctrl+Cmd" compatible with
/// `KeyCodeMapping.parse()`.
///
/// The capture state lives in a reference-type `HotkeyRecorderModel`, not in
/// `@State`: the event monitor mutates and reads it across many callbacks, which
/// is only reliable on a stable reference (a struct View's `@State` captured in
/// the escaping monitor closure does not accumulate correctly).
struct HotkeyRecorderView: View {
    @Binding var hotkeyString: String
    var onLog: ((String, LogEntry.Level) -> Void)? = nil

    @StateObject private var model = HotkeyRecorderModel()

    var body: some View {
        Button {
            model.toggle()
        } label: {
            HStack(spacing: 6) {
                if model.isRecording {
                    Image(systemName: "record.circle")
                        .foregroundStyle(Color.red)
                    Text(model.liveLabel)
                        .foregroundStyle(Color.red)
                } else {
                    Image(systemName: "keyboard")
                    Text(
                        hotkeyString.isEmpty
                            ? L10n.t("Click to record", "انقر للتسجيل")
                            : hotkeyString)
                }
            }
            .font(.callout)
            .frame(maxWidth: 220, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(model.isRecording ? Color.red.opacity(0.1) : Color(NSColor.controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(model.isRecording ? Color.red : Color(NSColor.separatorColor), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onAppear {
            model.onLog = onLog
            model.onCapture = { combo in hotkeyString = combo }
        }
        .onDisappear { model.stop() }
    }
}

/// Owns the live event monitor and the in-progress capture state. Mutated and
/// read by the NSEvent monitor callback across many events, so it must be a
/// reference type for the accumulation to be reliable.
final class HotkeyRecorderModel: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var liveLabel = L10n.t("Press 2-3 keys…", "اضغط 2-3 أزرار…")

    var onCapture: ((String) -> Void)?
    var onLog: ((String, LogEntry.Level) -> Void)?

    private var monitor: Any?

    // In-progress capture state.
    private var heldModifiers: NSEvent.ModifierFlags = []
    private var mainKeyDown = false
    private var peakModifiers: NSEvent.ModifierFlags = []
    private var peakKeyName: String?

    private static let minKeys = 2
    private static let maxKeys = 3

    // MARK: - Public control

    func toggle() {
        if isRecording { cancel() } else { start() }
    }

    func start() {
        isRecording = true
        resetCapture()
        onLog?("Hotkey recorder started: press a 2-3 key combo, then release.", .info)

        // Local monitor: captures keystrokes within the Settings window only.
        // The global hotkey is handled separately by HotkeyManager.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .flagsChanged: self.handleFlagsChanged(event)
            case .keyDown: self.handleKeyDown(event)
            case .keyUp: self.handleKeyUp(event)
            default: break
            }
            return nil  // consume so keys don't leak into the UI / other shortcuts
        }

        if monitor == nil {
            onLog?("Hotkey recorder: failed to install event monitor.", .error)
            isRecording = false
        }
    }

    func cancel() {
        onLog?("Hotkey recorder: cancelled.", .info)
        stop()
    }

    func stop() {
        isRecording = false
        resetCapture()
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }

    // MARK: - Capture state

    private func resetCapture() {
        heldModifiers = []
        mainKeyDown = false
        peakModifiers = []
        peakKeyName = nil
        liveLabel = L10n.t("Press 2-3 keys…", "اضغط 2-3 أزرار…")
    }

    private func updateLiveLabel() {
        let parts = Self.comboParts(modifiers: peakModifiers, keyName: peakKeyName)
        if parts.isEmpty {
            liveLabel = L10n.t("Press 2-3 keys…", "اضغط 2-3 أزرار…")
            return
        }
        let stillHolding = !heldModifiers.isEmpty || mainKeyDown
        liveLabel = parts.joined(separator: "+") + (stillHolding ? "…" : "")
    }

    // MARK: - Event handling

    private func handleFlagsChanged(_ event: NSEvent) {
        heldModifiers = Self.relevantModifiers(event.modifierFlags)
        peakModifiers.formUnion(heldModifiers)
        updateLiveLabel()
        finalizeIfReleased()
    }

    private func handleKeyDown(_ event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) {
            cancel()
            return
        }
        // Modifier keys arrive as flagsChanged, not keyDown: ignore any stragglers.
        if Self.modifierOnlyKeyCodes.contains(event.keyCode) { return }

        let name: String
        if let mapped = KeyCodeMapping.name(forKeyCode: CGKeyCode(event.keyCode)) {
            name = mapped
        } else if let chars = event.charactersIgnoringModifiers?.uppercased(), !chars.isEmpty {
            name = chars
        } else {
            onLog?("Hotkey recorder: key 0x\(String(event.keyCode, radix: 16)) has no name, ignored.", .warn)
            return
        }

        peakKeyName = name
        mainKeyDown = true
        peakModifiers.formUnion(Self.relevantModifiers(event.modifierFlags))
        updateLiveLabel()
    }

    private func handleKeyUp(_ event: NSEvent) {
        if Self.modifierOnlyKeyCodes.contains(event.keyCode) { return }
        mainKeyDown = false
        finalizeIfReleased()
    }

    /// When every key has been released, finalize the peak combo that was held.
    private func finalizeIfReleased() {
        guard heldModifiers.isEmpty, !mainKeyDown else { return }
        guard !peakModifiers.isEmpty || peakKeyName != nil else { return }
        finalize()
    }

    private func finalize() {
        let parts = Self.comboParts(modifiers: peakModifiers, keyName: peakKeyName)
        let combo = parts.joined(separator: "+")
        let count = parts.count

        if count < Self.minKeys {
            onLog?("Hotkey recorder: \"\(combo)\" is too short, use at least \(Self.minKeys) keys.", .warn)
            resetCapture()
            return
        }
        if count > Self.maxKeys {
            onLog?("Hotkey recorder: \"\(combo)\" has too many keys, use \(Self.minKeys)-\(Self.maxKeys).", .warn)
            resetCapture()
            return
        }
        // Cmd+V is what PasteService synthesizes after every transcription:
        // using it as the hotkey would make each paste re-trigger dictation.
        if peakKeyName == "V" && peakModifiers.contains(.command) {
            onLog?("Hotkey recorder: \"\(combo)\" conflicts with paste (Cmd+V), choose another combo.", .warn)
            resetCapture()
            return
        }
        guard KeyCodeMapping.parse(combo) != nil else {
            onLog?("Hotkey recorder: \"\(combo)\" failed validation, not saved.", .warn)
            resetCapture()
            return
        }

        onLog?("Hotkey recorder: captured \"\(combo)\" ✓", .ok)
        onCapture?(combo)
        stop()
    }

    // MARK: - Helpers

    /// Builds the canonical ordered parts of a combo: Ctrl, Shift, Alt, Cmd, then key.
    private static func comboParts(modifiers: NSEvent.ModifierFlags, keyName: String?) -> [String] {
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("Ctrl") }
        if modifiers.contains(.shift) { parts.append("Shift") }
        if modifiers.contains(.option) { parts.append("Alt") }
        if modifiers.contains(.command) { parts.append("Cmd") }
        if let keyName { parts.append(keyName) }
        return parts
    }

    /// Restricts raw modifier flags to the four we support.
    private static func relevantModifiers(_ raw: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        var clean: NSEvent.ModifierFlags = []
        if raw.contains(.control) { clean.insert(.control) }
        if raw.contains(.shift) { clean.insert(.shift) }
        if raw.contains(.option) { clean.insert(.option) }
        if raw.contains(.command) { clean.insert(.command) }
        return clean
    }

    /// Virtual keycodes of modifier keys (they emit flagsChanged, not keyDown/Up).
    private static let modifierOnlyKeyCodes: Set<UInt16> = [
        56, 60,  // Shift L/R
        55, 54,  // Cmd L/R
        58, 61,  // Option L/R
        59, 62,  // Control L/R
        57,  // Caps Lock
        63,  // Fn
    ]
}
