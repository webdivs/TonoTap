import Foundation

final class Stopwatch: @unchecked Sendable {
    private let clock = ContinuousClock()
    private var marks: [String: ContinuousClock.Instant] = [:]
    private let lock = NSLock()

    func mark(_ name: String) {
        let now = clock.now
        lock.withLock {
            marks[name] = now
        }
    }

    func delta(_ start: String, _ end: String) -> TimeInterval? {
        lock.withLock {
            guard let s = marks[start], let e = marks[end] else { return nil }
            let duration = e - s
            return Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        }
    }

    func reset() {
        lock.withLock {
            marks.removeAll()
        }
    }
}
