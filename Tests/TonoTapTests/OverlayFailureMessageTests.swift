import XCTest

@testable import TonoTap

/// The recording overlay shows one short, actionable line when a
/// transcription fails (it used to disappear silently).
final class OverlayFailureMessageTests: XCTestCase {
    private func message(_ error: Error) -> String {
        DictationPipeline.overlayFailureMessage(for: error)
    }

    func testOfflineErrorsSayOffline() {
        XCTAssertTrue(message(URLError(.notConnectedToInternet)).contains("offline"))
        XCTAssertTrue(message(URLError(.networkConnectionLost)).contains("offline"))
    }

    func testTimeoutNamesTheProvider() {
        XCTAssertTrue(message(URLError(.timedOut)).contains("timed out"))
    }

    func testKeyProblemsPointToProviders() {
        XCTAssertTrue(message(TranscriptionError.missingAPIKey).contains("Providers"))
        XCTAssertTrue(message(TranscriptionError.serverError(statusCode: 401, message: "")).contains("API key"))
        XCTAssertTrue(message(TranscriptionError.serverError(statusCode: 403, message: "")).contains("API key"))
    }

    func testRateLimit() {
        XCTAssertTrue(message(TranscriptionError.serverError(statusCode: 429, message: "")).contains("Rate limited"))
    }

    func testJobFailurePointsToHistory() {
        XCTAssertTrue(message(JobAttemptFailed(reason: "boom")).contains("History"))
        XCTAssertEqual(JobAttemptFailed(reason: "boom").localizedDescription, "boom")
    }

    func testAnythingElseFallsBackToTheLog() {
        XCTAssertTrue(message(TranscriptionError.serverError(statusCode: 500, message: "")).contains("Activity Log"))
        XCTAssertTrue(message(CocoaError(.fileNoSuchFile)).contains("Activity Log"))
    }
}
