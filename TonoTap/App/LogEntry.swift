import Foundation

// MARK: - Activity Log

struct LogEntry: Identifiable, Sendable {
    let id = UUID()
    let date: Date
    let level: Level
    let message: String

    enum Level: String, Sendable {
        case info = "INFO"
        case ok = "OK"
        case warn = "WARN"
        case error = "ERROR"
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    var timeString: String {
        Self.timeFormatter.string(from: date)
    }
}
