import CoreGraphics

/// A parsed hotkey combo. `keyCode` is nil for modifier-only combos (e.g. Ctrl+Cmd).
struct ParsedHotkey: Equatable {
    /// The non-modifier key, or nil when the combo is modifiers only.
    let keyCode: CGKeyCode?
    /// The required modifier flags (Ctrl/Shift/Alt/Cmd).
    let flags: CGEventFlags

    /// Total number of physical keys in the combo: each held modifier plus the
    /// main key (if any). "Ctrl+Cmd" → 2, "Cmd+G" → 2, "Ctrl+Cmd+G" → 3.
    var keyCount: Int {
        var count = 0
        for modifier in [CGEventFlags.maskControl, .maskShift, .maskAlternate, .maskCommand]
        where flags.contains(modifier) {
            count += 1
        }
        if keyCode != nil { count += 1 }
        return count
    }
}

enum KeyCodeMapping {
    /// Map key name (case-insensitive) to CGKeyCode
    static func keyCode(for name: String) -> CGKeyCode? {
        mapping[name.lowercased()]
    }

    /// Map modifier name to CGEventFlags
    static func modifierFlag(for name: String) -> CGEventFlags? {
        modifiers[name.lowercased()]
    }

    /// Reverse lookup: CGKeyCode → display name (e.g. 0x0F → "R", 0x61 → "F6")
    static func name(forKeyCode code: CGKeyCode) -> String? {
        reverseMapping[code]
    }

    /// Parse a hotkey string like "F6", "Ctrl+Shift+R", or the modifier-only
    /// "Ctrl+Cmd" into a `ParsedHotkey`. Each token is classified as a modifier
    /// or a key; at most one key is allowed, and a modifier-only combo needs at
    /// least one modifier. Returns nil on any unknown token or a second key.
    static func parse(_ hotkey: String) -> ParsedHotkey? {
        let parts =
            hotkey
            .replacingOccurrences(of: "<", with: "")
            .replacingOccurrences(of: ">", with: "")
            .split(separator: "+")
            .map { String($0).trimmingCharacters(in: .whitespaces) }

        guard !parts.isEmpty else { return nil }

        var flags: CGEventFlags = []
        var keys: [CGKeyCode] = []

        for part in parts where !part.isEmpty {
            if let flag = modifierFlag(for: part) {
                flags.insert(flag)
            } else if let key = keyCode(for: part) {
                keys.append(key)
            } else {
                return nil  // unknown token
            }
        }

        // At most one main key; modifier-only combos must have ≥1 modifier.
        guard keys.count <= 1 else { return nil }
        let keyCode = keys.first
        guard keyCode != nil || !flags.isEmpty else { return nil }

        return ParsedHotkey(keyCode: keyCode, flags: flags)
    }

    // MARK: - Key codes (macOS virtual keycodes)

    private static let mapping: [String: CGKeyCode] = [
        // Letters
        "a": 0x00, "b": 0x0B, "c": 0x08, "d": 0x02, "e": 0x0E,
        "f": 0x03, "g": 0x05, "h": 0x04, "i": 0x22, "j": 0x26,
        "k": 0x28, "l": 0x25, "m": 0x2E, "n": 0x2D, "o": 0x1F,
        "p": 0x23, "q": 0x0C, "r": 0x0F, "s": 0x01, "t": 0x11,
        "u": 0x20, "v": 0x09, "w": 0x0D, "x": 0x07, "y": 0x10,
        "z": 0x06,

        // Numbers
        "0": 0x1D, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15,
        "5": 0x17, "6": 0x16, "7": 0x1A, "8": 0x1C, "9": 0x19,

        // Function keys
        "f1": 0x7A, "f2": 0x78, "f3": 0x63, "f4": 0x76,
        "f5": 0x60, "f6": 0x61, "f7": 0x62, "f8": 0x64,
        "f9": 0x65, "f10": 0x6D, "f11": 0x67, "f12": 0x6F,
        "f13": 0x69, "f14": 0x6B, "f15": 0x71, "f16": 0x6A,
        "f17": 0x40, "f18": 0x4F, "f19": 0x50, "f20": 0x5A,

        // Special keys
        "space": 0x31, "return": 0x24, "enter": 0x24,
        "tab": 0x30, "escape": 0x35, "esc": 0x35,
        "delete": 0x33, "backspace": 0x33,
        "forwarddelete": 0x75,
        "home": 0x73, "end": 0x77,
        "pageup": 0x74, "pagedown": 0x79,
        "up": 0x7E, "down": 0x7D, "left": 0x7B, "right": 0x7C,
    ]

    private static let modifiers: [String: CGEventFlags] = [
        "ctrl": .maskControl,
        "control": .maskControl,
        "shift": .maskShift,
        "alt": .maskAlternate,
        "option": .maskAlternate,
        "cmd": .maskCommand,
        "command": .maskCommand,
        "meta": .maskCommand,
    ]

    /// Reverse mapping: CGKeyCode → preferred display name.
    /// Uses uppercase for letters, canonical names for special keys.
    private static let reverseMapping: [CGKeyCode: String] = {
        // Preferred display names (override the lowercase keys from `mapping`)
        var reverse: [CGKeyCode: String] = [:]
        let preferred: [CGKeyCode: String] = [
            // Letters
            0x00: "A", 0x0B: "B", 0x08: "C", 0x02: "D", 0x0E: "E",
            0x03: "F", 0x05: "G", 0x04: "H", 0x22: "I", 0x26: "J",
            0x28: "K", 0x25: "L", 0x2E: "M", 0x2D: "N", 0x1F: "O",
            0x23: "P", 0x0C: "Q", 0x0F: "R", 0x01: "S", 0x11: "T",
            0x20: "U", 0x09: "V", 0x0D: "W", 0x07: "X", 0x10: "Y",
            0x06: "Z",
            // Numbers
            0x1D: "0", 0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4",
            0x17: "5", 0x16: "6", 0x1A: "7", 0x1C: "8", 0x19: "9",
            // Function keys
            0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4",
            0x60: "F5", 0x61: "F6", 0x62: "F7", 0x64: "F8",
            0x65: "F9", 0x6D: "F10", 0x67: "F11", 0x6F: "F12",
            0x69: "F13", 0x6B: "F14", 0x71: "F15", 0x6A: "F16",
            0x40: "F17", 0x4F: "F18", 0x50: "F19", 0x5A: "F20",
            // Special keys
            0x31: "Space", 0x24: "Return", 0x30: "Tab",
            0x35: "Escape", 0x33: "Delete", 0x75: "ForwardDelete",
            0x73: "Home", 0x77: "End",
            0x74: "PageUp", 0x79: "PageDown",
            0x7E: "Up", 0x7D: "Down", 0x7B: "Left", 0x7C: "Right",
        ]
        for (code, name) in preferred { reverse[code] = name }
        return reverse
    }()
}
