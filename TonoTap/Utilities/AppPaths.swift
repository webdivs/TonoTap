import Foundation

/// Where the app keeps its files (settings, history, recordings, models).
///
/// Under XCTest, user data goes to a per-process temp folder, so running the
/// test suite never reads or changes a real user's settings, history or audio.
enum AppPaths {
    static let appFolderName = "TonoTap"

    static var isRunningTests: Bool { NSClassFromString("XCTestCase") != nil }

    /// `~/Library/Application Support/TonoTap`, always the real location.
    static var realSupportDirectory: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        return base.appendingPathComponent(appFolderName, isDirectory: true)
    }

    /// Folder for user data: the real one in the app, a temp one in tests.
    static let supportDirectory: URL = {
        guard isRunningTests else { return realSupportDirectory }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("\(appFolderName)Tests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    }()
}
