import Foundation
import XCTest

/// Audio for the opt-in tests that call a real provider. The file is named
/// explicitly through `TONOTAP_E2E_AUDIO`: these tests upload it, so they must
/// never pick a recording on their own.
enum E2EAudio {
    /// Language of the clip, from `TONOTAP_E2E_LANGUAGE` (default "en").
    static var language: String {
        ProcessInfo.processInfo.environment["TONOTAP_E2E_LANGUAGE"] ?? "en"
    }

    static func load() throws -> Data {
        let path = try XCTUnwrap(
            ProcessInfo.processInfo.environment["TONOTAP_E2E_AUDIO"],
            "Set TONOTAP_E2E_AUDIO to a 16 kHz mono WAV you are willing to upload")
        return try Data(contentsOf: URL(fileURLWithPath: path))
    }
}
