import CoreGraphics
import Foundation

enum PasteService {
    /// Simulate Cmd+V keystroke using CGEvent (faster than osascript, no subprocess)
    static func pasteViaCmdV() {
        let source = CGEventSource(stateID: .hidSystemState)

        // Key code 0x09 = "v"
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true),
            let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false)
        else {
            return
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
