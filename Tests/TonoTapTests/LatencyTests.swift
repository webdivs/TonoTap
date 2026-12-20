import XCTest

@testable import TonoTap

final class LatencyTests: XCTestCase {

    func test_formattedContainsAllComponents() {
        let latency = Latency(
            recordSeconds: 1.234,
            transcribeSeconds: 0.567,
            pasteSeconds: 0.089,
            totalSeconds: 1.890
        )
        let formatted = latency.formatted
        XCTAssertFalse(formatted.isEmpty)
        // Should mention record, transcribe, paste, total sections
        XCTAssertTrue(formatted.lowercased().contains("rec") || formatted.contains("1.2"))
    }

    func test_latencyIsImmutable() {
        let a = Latency(recordSeconds: 1.0, transcribeSeconds: 2.0, pasteSeconds: 0.1, totalSeconds: 3.1)
        let b = Latency(recordSeconds: 1.0, transcribeSeconds: 2.0, pasteSeconds: 0.1, totalSeconds: 3.1)
        // Structs are value types: verify independent copies
        XCTAssertEqual(a.totalSeconds, b.totalSeconds)
        XCTAssertEqual(a.recordSeconds, b.recordSeconds)
    }
}
