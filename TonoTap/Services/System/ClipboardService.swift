import AppKit

enum ClipboardService {
    static func setText(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    static func getText() -> String? {
        NSPasteboard.general.string(forType: .string)
    }
}
