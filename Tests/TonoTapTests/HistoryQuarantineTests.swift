import XCTest

@testable import TonoTap

/// An unreadable history.json must be moved aside, never overwritten by the
/// empty history the app starts with.
@MainActor
final class HistoryQuarantineTests: XCTestCase {
    private var tmpDir: URL!
    private var historyFile: URL!

    override func setUp() async throws {
        try await super.setUp()
        tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        historyFile = tmpDir.appendingPathComponent("history.json")
        AppState._resetHistoryOverridesForTesting()
        AppState.historyFileOverride = historyFile
        AppState.pendingJobsFileOverride = tmpDir.appendingPathComponent("pending_jobs.json")
        AppState.disablePathMonitorForTesting = true
    }

    override func tearDown() async throws {
        AppState.historyFileOverride = nil
        AppState.pendingJobsFileOverride = nil
        AppState.disablePathMonitorForTesting = false
        AppState._resetHistoryOverridesForTesting()
        if let tmpDir { try? FileManager.default.removeItem(at: tmpDir) }
        try await super.tearDown()
    }

    private func backups() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("history.corrupt-") }
    }

    func testUnreadableHistoryIsMovedAsideAndReported() throws {
        let corrupt = Data("{ not json".utf8)
        try corrupt.write(to: historyFile)

        let appState = AppState()

        XCTAssertTrue(appState.transcriptionHistory.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: historyFile.path))
        let backup = try XCTUnwrap(try backups().first)
        XCTAssertEqual(try Data(contentsOf: backup), corrupt)
        XCTAssertNotNil(appState.lastError)
        XCTAssertTrue(appState.activityLog.contains { $0.level == .error && $0.message.contains("unreadable") })
    }

    func testSavingAfterQuarantineKeepsTheBackup() throws {
        let corrupt = Data("{ not json".utf8)
        try corrupt.write(to: historyFile)

        let appState = AppState()
        try appState.saveHistoryAtomically()

        XCTAssertEqual(try Data(contentsOf: try XCTUnwrap(try backups().first)), corrupt)
    }

    func testMissingHistoryFileIsNotAnError() {
        let appState = AppState()

        XCTAssertTrue(try backups().isEmpty)
        // Only history errors count here: without an API key in the Keychain the
        // pipeline reports a missing key, which is not what this test is about.
        XCTAssertFalse(
            appState.lastError?.localizedCaseInsensitiveContains("history") ?? false,
            appState.lastError ?? "")
    }
}
