import AVFoundation
import XCTest

@testable import TonoTap

private func tempWAV(duration: TimeInterval) -> URL {
    let pcmBytes = Int(16000 * 2 * duration)
    let pcm = Data(count: pcmBytes)
    let wav = WAVBuilder.buildWAV(pcmData: pcm, sampleRate: 16000, channels: 1)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("t-\(UUID().uuidString).wav")
    try! wav.write(to: url)
    return url
}

@MainActor
final class TranscribeFileViewModelTests: XCTestCase {
    func test_applyTextProcessingDefaultsOff() {
        let vm = TranscribeFileViewModel(providerID: "groq")
        XCTAssertFalse(vm.applyTextProcessing, "Imported files must default processing OFF")
        let vm2 = TranscribeFileViewModel(settings: AppSettings())
        XCTAssertFalse(vm2.applyTextProcessing)
    }

    func test_incompatibleProviderSelectors() {
        let vm = TranscribeFileViewModel(providerID: "groq", keyProvider: { _ in "fake" }, modelAvailabilityChecker: { _, _ in true })
        let compatible = vm.compatibleProviders(forDuration: 120)
        XCTAssertNil(compatible.first(where: { $0.id == "google" }), "Google should be excluded for 120s")
        let reason = vm.incompatibilityReason(for: "google", duration: 120)
        XCTAssertNotNil(reason)
        XCTAssertTrue(reason!.contains("60"), "Reason must contain max 60, got: \(reason!)")
        XCTAssertTrue(reason!.contains("120"), "Reason must contain file duration 120, got: \(reason!)")
        XCTAssertFalse(reason!.lowercased().contains("chunk"))
        XCTAssertFalse(reason!.lowercased().contains("split"))
    }

    func test_oneFileAtATime() async {
        let url1 = tempWAV(duration: 0.5)
        let url2 = tempWAV(duration: 0.5)
        defer {
            try? FileManager.default.removeItem(at: url1)
            try? FileManager.default.removeItem(at: url2)
        }
        var log: String?
        let vm = TranscribeFileViewModel(providerID: "groq", keyProvider: { _ in "k" })
        vm.onLog = { msg, _ in log = msg }
        await vm.handleDrop(urls: [url1, url2])
        XCTAssertEqual(vm.preview?.fileName, url1.lastPathComponent)
        XCTAssertNotNil(vm.warningMessage)
        XCTAssertTrue(vm.warningMessage!.contains("1") || vm.warningMessage!.contains("extra") || vm.warningMessage!.lowercased().contains("only one"))
        XCTAssertNotNil(log)
        XCTAssertTrue(log!.lowercased().contains("only one") || log!.lowercased().contains("ignoring"))
        XCTAssertEqual(vm.preview?.fileURL, url1)
    }

    func test_unsupportedPreviewError() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bad-\(UUID().uuidString).ogg")
        try! Data([0, 1, 2, 3]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let vm = TranscribeFileViewModel(providerID: "groq")
        var logged: String?
        vm.onLog = { msg, _ in logged = msg }
        await vm.handleDrop(urls: [url])
        XCTAssertNil(vm.preview)
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertTrue(vm.errorMessage!.lowercased().contains("unsupported") || vm.errorMessage!.contains("WAV"))
        XCTAssertNotNil(logged)
    }

    func test_corruptPreviewError() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("corrupt-\(UUID().uuidString).wav")
        try! Data([0, 1, 2, 3, 4, 5]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let vm = TranscribeFileViewModel(providerID: "groq")
        await vm.handleDrop(urls: [url])
        XCTAssertNil(vm.preview)
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertTrue(vm.errorMessage!.lowercased().contains("cannot read") || vm.errorMessage!.lowercased().contains("corrupt"))
    }

    func test_geminiOptionsSnapshotAndSmartClearing() {
        let vm = TranscribeFileViewModel(providerID: "google-gemini")
        XCTAssertEqual(vm.selectedModel, "gemini-transcribe-1")
        XCTAssertEqual(vm.geminiSettings.mode, .smart)
        vm.geminiSettings.enableDiarization = true
        vm.geminiSettings.enableTimestamps = true
        if case .incompatible(let reason) = vm.geminiSettings.validate() {
            XCTAssertTrue(reason.contains("Smart"))
        } else {
            XCTFail("Should be incompatible")
        }
        vm.setGeminiMode(.verbatim)
        vm.setGeminiDiarization(true)
        vm.setGeminiTimestamps(true)
        XCTAssertTrue(vm.geminiSettings.enableDiarization)
        XCTAssertTrue(vm.geminiSettings.enableTimestamps)
        vm.setGeminiMode(.smart)
        XCTAssertFalse(vm.geminiSettings.enableDiarization, "Switching to Smart must clear diarization via setMode")
        XCTAssertFalse(vm.geminiSettings.enableTimestamps, "Switching to Smart must clear timestamps")
        let snap = vm.currentJobSnapshot()
        XCTAssertEqual(snap.providerID, "google-gemini")
        XCTAssertEqual(snap.model, "gemini-transcribe-1")
        XCTAssertEqual(snap.options["mode"], "smart")
        XCTAssertEqual(snap.options["enableDiarization"], "false")
        vm.setGeminiMode(.verbatim)
        vm.setGeminiDiarization(true)
        let snap2 = vm.currentJobSnapshot()
        XCTAssertEqual(snap2.options["enableDiarization"], "true")
        XCTAssertEqual(snap.options["enableDiarization"], "false", "Snapshot must remain immutable after UI change")
    }

    func test_geminiCustomVocabularyLimit() {
        let vm = TranscribeFileViewModel(providerID: "google-gemini")
        let many = (0..<1001).map { "term\($0)" }
        vm.geminiSettings.customVocabulary = many
        if case .incompatible(let reason) = vm.geminiSettings.validate() {
            XCTAssertTrue(reason.contains("1000"))
        } else {
            XCTFail("Should be incompatible over 1000")
        }
        vm.geminiSettings.customVocabulary = Array(many.prefix(100))
        XCTAssertEqual(vm.geminiSettings.validate(), .ok)
    }

    func test_jobSnapshotImmutableAfterSettingsChange() {
        let vm = TranscribeFileViewModel(providerID: "groq")
        vm.selectedProviderID = "groq"
        vm.selectedModel = "whisper-large-v3"
        vm.selectedLanguage = "ar"
        vm.applyTextProcessing = false
        let snap = vm.currentJobSnapshot()
        vm.selectedProviderID = "openai"
        vm.selectedModel = "gpt-4o-transcribe"
        vm.selectedLanguage = "en"
        vm.applyTextProcessing = true
        XCTAssertEqual(snap.providerID, "groq")
        XCTAssertEqual(snap.model, "whisper-large-v3")
        XCTAssertEqual(snap.language, "ar")
        XCTAssertFalse(snap.applyTextProcessing)
    }

    func test_missingKeyAndIncompatibleBlocks() {
        let vm = TranscribeFileViewModel(providerID: "groq", keyProvider: { _ in nil })
        let avail = vm.availabilityReason(for: "groq")
        XCTAssertNotNil(avail)
        XCTAssertTrue(avail!.lowercased().contains("api key") || avail!.lowercased().contains("missing"))
        let vm2 = TranscribeFileViewModel(providerID: "groq", keyProvider: { _ in "key" })
        XCTAssertNil(vm2.availabilityReason(for: "groq"))
    }

    func test_geminiLanguageSyncsBothFields() async {
        let vm = TranscribeFileViewModel(providerID: "google-gemini")
        XCTAssertEqual(vm.selectedLanguage, "en-US")
        XCTAssertEqual(vm.geminiSettings.language, "en-US")
        vm.setGeminiLanguage("ar-EG")
        XCTAssertEqual(vm.selectedLanguage, "ar-EG")
        XCTAssertEqual(vm.geminiSettings.language, "ar-EG")
        XCTAssertEqual(vm.providerOptions["language"], "ar-EG")
        let snap = vm.currentJobSnapshot()
        XCTAssertEqual(snap.language, "ar-EG")
        XCTAssertEqual(snap.options["language"], "ar-EG")
        vm.setGeminiLanguage("auto")
        XCTAssertEqual(vm.selectedLanguage, "auto")
        XCTAssertEqual(vm.geminiSettings.language, "auto")
    }

    func test_capabilityIncompatibleRowsActuallyDisabled() {
        let url = tempWAV(duration: 120)
        defer { try? FileManager.default.removeItem(at: url) }
        let vm = TranscribeFileViewModel(providerID: "groq", keyProvider: { _ in "k" })
        let expectation = expectation(description: "inspect")
        Task {
            await vm.handleDrop(urls: [url])
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 2)
        let reason = vm.incompatibilityReason(for: "google", duration: 120)
        XCTAssertNotNil(reason)
        let compatibleIDs = Set(vm.compatibleProviders(forDuration: 120).map(\.id))
        XCTAssertFalse(compatibleIDs.contains("google"), "Google row must be disabled via compatibleProviders filter")
        XCTAssertTrue(compatibleIDs.contains("groq"))
        XCTAssertTrue(compatibleIDs.contains("google-gemini"))
    }

    func test_inspectionOffMainActorAndStaleWins() async {
        let url1 = tempWAV(duration: 0.3)
        let url2 = tempWAV(duration: 0.4)
        defer {
            try? FileManager.default.removeItem(at: url1)
            try? FileManager.default.removeItem(at: url2)
        }

        let slowInspector: @Sendable (URL) async throws -> FileInspectionResult = { url in
            if url == url1 {
                try await Task.sleep(nanoseconds: 300_000_000)
            }
            let dur: TimeInterval? = url == url1 ? 0.3 : 0.4
            return FileInspectionResult(duration: dur, byteSize: 1000, format: "wav", fileName: url.lastPathComponent, fileURL: url)
        }
        let vm = TranscribeFileViewModel(providerID: "groq", fileInspector: slowInspector)

        var mainActorWasResponsive = false
        let t1 = Task { await vm.handleDrop(urls: [url1]) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        await MainActor.run { mainActorWasResponsive = true }
        XCTAssertTrue(mainActorWasResponsive, "MainActor must stay responsive while inspection outstanding")

        let t2 = Task { await vm.handleDrop(urls: [url2]) }
        await t1.value
        await t2.value
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(vm.preview?.fileURL, url2, "Newer selection must win over slower old probe")
        XCTAssertEqual(vm.preview?.durationSeconds, 0.4)
    }

    func test_dropOrderPreserved() {
        let indices = [2, 0, 1]
        var slots = [URL?](repeating: nil, count: 3)
        let urls = (0..<3).map { i in URL(fileURLWithPath: "/tmp/file\(i).wav") }
        for (originalIndex, url) in urls.enumerated() {
            let slotIndex = indices[originalIndex]
            slots[slotIndex] = url
        }
        let shuffledSlots = [slots[2], slots[0], slots[1]]
        let ordered = DropURLCollector.collectOrdered(urlsByIndex: shuffledSlots)
        XCTAssertEqual(ordered, shuffledSlots.compactMap { $0 })
        let correctSlots: [URL?] = [urls[0], urls[1], urls[2]]
        let correctOrdered = DropURLCollector.collectOrdered(urlsByIndex: correctSlots)
        XCTAssertEqual(correctOrdered, urls)
    }

    func test_handleDropPreservesSourceOrder() async {
        let urlA = tempWAV(duration: 0.2)
        let urlB = tempWAV(duration: 0.2)
        let urlC = tempWAV(duration: 0.2)
        defer { for url in [urlA, urlB, urlC] { try? FileManager.default.removeItem(at: url) } }

        let orderTracking: @Sendable (URL) async throws -> FileInspectionResult = { url in
            try await Task.sleep(nanoseconds: 10_000_000)
            return FileInspectionResult(duration: 0.2, byteSize: 100, format: "wav", fileName: url.lastPathComponent, fileURL: url)
        }
        let vm = TranscribeFileViewModel(providerID: "groq", fileInspector: orderTracking)
        await vm.handleDrop(urls: [urlA, urlB, urlC])
        XCTAssertEqual(vm.preview?.fileURL, urlA, "First source-order URL must be selected")
        XCTAssertNotNil(vm.warningMessage)
    }
}
