import Foundation

struct Latency: Sendable {
    let recordSeconds: TimeInterval
    let transcribeSeconds: TimeInterval
    let pasteSeconds: TimeInterval
    let totalSeconds: TimeInterval

    var formatted: String {
        """
        Record: \(String(format: "%.3f", recordSeconds))s
        Transcribe: \(String(format: "%.3f", transcribeSeconds))s
        Paste: \(String(format: "%.3f", pasteSeconds))s
        Total: \(String(format: "%.3f", totalSeconds))s
        """
    }

    /// One-line summary that fits narrow UI like the menu bar popover.
    var compact: String {
        String(format: "%.1fs", totalSeconds)
    }
}
