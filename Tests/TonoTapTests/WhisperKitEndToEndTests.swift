import WhisperKit
import XCTest

@testable import TonoTap

/// Loads a real downloaded WhisperKit model and transcribes the last
/// recording. Slow (model load), so it only runs when asked:
///   TONOTAP_WHISPERKIT_E2E=1 swift test --filter WhisperKitEndToEndTests
final class WhisperKitEndToEndTests: XCTestCase {
    func testTranscribesClipWithDownloadedModel() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["TONOTAP_WHISPERKIT_E2E"] == "1",
            "Set TONOTAP_WHISPERKIT_E2E=1 to run")
        let modelPath = await MainActor.run {
            WhisperModelManager.availableModels.lazy
                .compactMap { WhisperModelManager.downloadedModelPath(for: $0.id) }
                .first
        }
        let path = try XCTUnwrap(modelPath, "No WhisperKit model downloaded")
        let audio = try E2EAudio.load()

        let transcriber = WhisperKitTranscriber(modelPath: path)
        let started = Date()
        let result = try await transcriber.transcribe(audioData: audio, model: "", language: E2EAudio.language)
        print("WhisperKit E2E (\(Int(Date().timeIntervalSince(started)))s): \(result.text)")
        XCTAssertFalse(result.text.isEmpty)
    }

    /// The download layout must match `WhisperModelManager.cacheDirectory`,
    /// or downloaded models are never found. Downloads Tiny (~40 MB).
    func testDownloadLandsWhereTheManagerLooks() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["TONOTAP_WHISPERKIT_E2E"] == "1",
            "Set TONOTAP_WHISPERKIT_E2E=1 to run")
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let folder = try await WhisperKit.download(variant: "openai_whisper-tiny", downloadBase: base)
        let expected = await MainActor.run { WhisperModelManager.cacheDirectory(under: base) }
            .appendingPathComponent("openai_whisper-tiny")
        XCTAssertEqual(folder.standardizedFileURL.path, expected.standardizedFileURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: expected.appendingPathComponent("AudioEncoder.mlmodelc").path))
    }
}
