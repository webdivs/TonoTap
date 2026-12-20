import AVFoundation
import XCTest

@testable import TonoTap

private func smokeWAVData() -> Data {
    WAVBuilder.buildWAV(pcmData: Data(count: 16000 * 2), sampleRate: 16000, channels: 1)
}

private func smokeMakeWAVFile(at dir: URL, duration: Double = 0.2) throws -> URL {
    let url = dir.appendingPathComponent(UUID().uuidString + ".wav")
    let pcm = Data(count: Int(16000 * 2 * duration))
    let wav = WAVBuilder.buildWAV(pcmData: pcm, sampleRate: 16000, channels: 1)
    try wav.write(to: url, options: .atomic)
    return url
}

private struct SmokeAudioStore: AudioAssetStoreProtocol {
    let existsMap: [String: Bool]
    func exists(_ asset: AudioAsset) -> Bool { existsMap[asset.internalFileName] ?? false }
    func url(for asset: AudioAsset) -> URL { URL(fileURLWithPath: "/tmp/\(asset.internalFileName)") }
}

@MainActor
final class UISmokeTests: XCTestCase {

    private var tmpDir: URL!

    override func setUp() async throws {
        try await super.setUp()
        tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let tmpDir { try? FileManager.default.removeItem(at: tmpDir) }
        try await super.tearDown()
    }

    // MARK: Transcribe File pane states

    func test_transcribeFilePaneInitialState() {
        let vm = TranscribeFileViewModel(providerID: "groq")
        XCTAssertEqual(vm.progress, .idle)
        XCTAssertNil(vm.preview)
        XCTAssertNil(vm.resultText)
        XCTAssertNil(vm.errorMessage)
        XCTAssertFalse(vm.applyTextProcessing, "Imported file must default OFF")
        XCTAssertEqual(vm.selectedProviderID, "groq")
    }

    func test_transcribeFileApplyTextProcessingDefaultsOff() {
        let vm1 = TranscribeFileViewModel(settings: AppSettings())
        XCTAssertFalse(vm1.applyTextProcessing)
        let vm2 = TranscribeFileViewModel(providerID: "google-gemini")
        XCTAssertFalse(vm2.applyTextProcessing)
        vm2.applyTextProcessing = true
        XCTAssertTrue(vm2.applyTextProcessing)
        let vm3 = TranscribeFileViewModel(settings: AppSettings())
        XCTAssertFalse(vm3.applyTextProcessing, "New VM must not inherit global ON")
    }

    func test_transcribeFileOneFileAtATimeAndWarning() async throws {
        let file1 = try smokeMakeWAVFile(at: tmpDir, duration: 0.15)
        let file2 = try smokeMakeWAVFile(at: tmpDir, duration: 0.15)
        let vm = TranscribeFileViewModel(
            providerID: "groq",
            fileInspector: { url in
                FileInspectionResult(duration: 0.15, byteSize: 1000, format: "wav", fileName: url.lastPathComponent, fileURL: url)
            })
        await vm.handleDrop(urls: [file1, file2])
        XCTAssertEqual(vm.preview?.fileName, file1.lastPathComponent, "Only first file processed")
        XCTAssertNotNil(vm.warningMessage, "Extra files must warn")
        XCTAssertTrue(vm.warningMessage?.contains("1") ?? false || vm.warningMessage?.contains(file1.lastPathComponent) ?? false)

        let vm2 = TranscribeFileViewModel(
            providerID: "groq",
            fileInspector: { url in
                FileInspectionResult(duration: 0.15, byteSize: 1000, format: "wav", fileName: url.lastPathComponent, fileURL: url)
            })
        await vm2.handleDrop(urls: [file2])
        XCTAssertNil(vm2.warningMessage)
        XCTAssertEqual(vm2.preview?.fileName, file2.lastPathComponent)
    }

    func test_transcribeFileIncompatibleProviderFiltering() {
        let vm = TranscribeFileViewModel(providerID: "groq")
        let compatible60 = vm.compatibleProviders(forDuration: 60)
        XCTAssertNotNil(compatible60.first(where: { $0.id == "google" }), "Google must be compatible at exactly 60s")
        let compatible61 = vm.compatibleProviders(forDuration: 61)
        XCTAssertNil(compatible61.first(where: { $0.id == "google" }), "Google must be filtered at 61s")
        let reason61 = vm.incompatibilityReason(for: "google", duration: 61)
        XCTAssertNotNil(reason61)
        XCTAssertTrue(reason61!.contains("60"), "Reason must contain max 60")
        XCTAssertTrue(reason61!.contains("61") || reason61!.contains("60"), "Reason must reference file duration or limit")
        let reasonGeminiLong = vm.incompatibilityReason(for: "google-gemini", duration: 600)
        XCTAssertNil(reasonGeminiLong, "Gemini must accept 600s")
    }

    func test_transcribeFileDisabledProviderExplanationMissingKey() {
        let vm = TranscribeFileViewModel(providerID: "groq", keyProvider: { _ in nil })
        let reason = vm.availabilityReason(for: "groq")
        XCTAssertNotNil(reason)
        XCTAssertTrue(reason!.contains("API key") || reason!.contains("Providers"))
        let vmWithKey = TranscribeFileViewModel(providerID: "groq", keyProvider: { _ in "fake" })
        XCTAssertNil(vmWithKey.availabilityReason(for: "groq"))
        let vmLocalMissing = TranscribeFileViewModel(providerID: "local-whisper", modelAvailabilityChecker: { _, _ in false })
        XCTAssertNotNil(vmLocalMissing.availabilityReason(for: "local-whisper"))
        let vmLocalAvailable = TranscribeFileViewModel(providerID: "local-whisper", modelAvailabilityChecker: { _, _ in true })
        XCTAssertNil(vmLocalAvailable.availabilityReason(for: "local-whisper"))
    }

    func test_transcribeFilePreviewAndErrorStates() async {
        let goodURL = try! smokeMakeWAVFile(at: tmpDir, duration: 0.2)
        let vm = TranscribeFileViewModel(
            providerID: "groq",
            fileInspector: { url in
                FileInspectionResult(duration: 0.25, byteSize: 12345, format: "wav", fileName: url.lastPathComponent, fileURL: url)
            })
        await vm.handleSelectedFile(url: goodURL)
        XCTAssertNotNil(vm.preview)
        XCTAssertEqual(vm.preview?.format, "wav")
        XCTAssertEqual(vm.preview?.byteSize, 12345)
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.progress, .idle)

        let badVM = TranscribeFileViewModel(providerID: "groq", fileInspector: { _ in throw AudioNormalizerError.unsupportedFormat("Unsupported audio format \"ogg\": supported formats are: WAV, MP3, M4A, AAC, AIFF, AIF.") })
        let badURL = tmpDir.appendingPathComponent("bad.ogg")
        try? Data("x".utf8).write(to: badURL)
        await badVM.handleSelectedFile(url: badURL)
        XCTAssertNil(badVM.preview)
        XCTAssertNotNil(badVM.errorMessage)
        XCTAssertTrue(badVM.errorMessage!.lowercased().contains("unsupported"))
        if case .failed(let msg) = badVM.progress {
            XCTAssertTrue(msg.lowercased().contains("unsupported"))
        } else {
            XCTFail("progress should be failed")
        }
    }

    func test_transcribeFileGeminiSmartClearsFlags() {
        let vm = TranscribeFileViewModel(providerID: "google-gemini")
        vm.setGeminiMode(.verbatim)
        vm.setGeminiDiarization(true)
        vm.setGeminiTimestamps(true)
        XCTAssertTrue(vm.geminiSettings.enableDiarization)
        XCTAssertTrue(vm.geminiSettings.enableTimestamps)
        vm.setGeminiMode(.smart)
        XCTAssertFalse(vm.geminiSettings.enableDiarization, "Smart must clear diarization")
        XCTAssertFalse(vm.geminiSettings.enableTimestamps, "Smart must clear timestamps")
        vm.setGeminiLanguage("ar-EG")
        XCTAssertEqual(vm.selectedLanguage, "ar-EG")
        XCTAssertEqual(vm.geminiSettings.language, "ar-EG")
        XCTAssertNil(vm.incompatibilityReason(for: "google-gemini", duration: 10))
        vm.geminiSettings.enableTimestamps = true
        vm.geminiSettings.mode = .smart
        let reason = vm.incompatibilityReason(for: "google-gemini", duration: 10)
        XCTAssertNotNil(reason)
        XCTAssertTrue(reason!.lowercased().contains("verbatim"))
    }

    func test_transcribeFileProgressIsBusy() {
        XCTAssertFalse(TranscribeFileProgressState.idle.isBusy)
        XCTAssertTrue(TranscribeFileProgressState.normalizing.isBusy)
        XCTAssertTrue(TranscribeFileProgressState.transcribing.isBusy)
        XCTAssertTrue(TranscribeFileProgressState.cancelling.isBusy)
        XCTAssertFalse(TranscribeFileProgressState.done.isBusy)
        XCTAssertFalse(TranscribeFileProgressState.failed("x").isBusy)
        XCTAssertFalse(TranscribeFileProgressState.cancelled.isBusy)
    }

    func test_transcribeFileCoordinatorBusyBlocksSecondStart() async {
        var history: [HistoryItem] = []
        let storeDir = tmpDir.appendingPathComponent("StoreBusy")
        try! FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        let store = AudioAssetStore(recordingsDirectory: storeDir)
        let coordinator = TranscribeFileCoordinator(
            saveImportedAudio: { url in try await store.saveImportedAudio(fileAt: url) },
            loadWAVData: { asset in try store.loadWAVData(for: asset) },
            deleteAsset: { asset in try store.deleteAsset(asset) },
            getHistory: { history },
            setHistory: { history = $0 },
            saveHistory: {},
            engineRunner: { _, _ in
                try? await Task.sleep(for: .milliseconds(300))
                let att = TranscriptionAttempt(providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "ok", processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: Date(), durationMs: 200)
                return JobResult(jobID: UUID(), attempt: att, authoritativeText: "ok")
            },
            engineCanceller: { _ in },
            retryRegistrar: { _, _, _ in },
            onLog: { _, _ in }
        )
        let file = try! smokeMakeWAVFile(at: tmpDir, duration: 0.15)
        async let first: Void = coordinator.transcribeFile(fileURL: file, providerID: "groq", model: "whisper-large-v3", language: "ar", options: [:], applyTextProcessing: false)
        try? await Task.sleep(for: .milliseconds(50))
        await coordinator.transcribeFile(fileURL: file, providerID: "groq", model: "whisper-large-v3", language: "ar", options: [:], applyTextProcessing: false)
        XCTAssertNotNil(coordinator.errorMessage)
        XCTAssertTrue(coordinator.errorMessage?.contains("Already") ?? false)
        await first
        XCTAssertEqual(history.count, 1)
    }

    // MARK: History grouping

    func test_historyGroupingChronologicalAndAuthoritative() {
        let now = Date()
        let a = TranscriptionAttempt(providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "first", processedText: nil, authoritativeText: "first", status: .success, failureReason: nil, createdAt: now.addingTimeInterval(10), durationMs: 300)
        let b = TranscriptionAttempt(providerID: "openai", modelName: "m2", languageCode: "en", providerOptions: [:], applyTextProcessing: false, rawText: "second", processedText: nil, authoritativeText: "second", status: .success, failureReason: nil, createdAt: now, durationMs: 300)
        let item = HistoryItem(id: UUID(), audioAsset: AudioAsset(id: UUID(), source: .microphone, internalFileName: "x.wav", originalFileName: nil, durationSeconds: 0.3, byteSize: 100, createdAt: now, expiresAt: nil, isPendingProtected: false), attempts: [a, b], authoritativeAttemptID: a.id, createdAt: now)
        let store = SmokeAudioStore(existsMap: ["x.wav": true])
        let vm = HistoryItemViewModel(item: item, store: store, whisperAvailable: false)
        XCTAssertEqual(vm.chronologicalAttempts.map(\.id), [b.id, a.id], "Chronological must sort by createdAt")
        XCTAssertEqual(vm.authoritativeAttempt?.id, a.id)
        XCTAssertEqual(vm.authoritativePreview, "first")
        XCTAssertEqual(vm.statusDescription, "Completed")
    }

    func test_historyAudioUnavailableGating() {
        let failed = TranscriptionAttempt(providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "timeout", createdAt: Date(), durationMs: 300)
        let missingAsset = AudioAsset(id: UUID(), source: .microphone, internalFileName: "missing.wav", originalFileName: nil, durationSeconds: 0.3, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: false)
        let itemMissing = HistoryItem(id: UUID(), audioAsset: missingAsset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let storeMissing = SmokeAudioStore(existsMap: [:])
        let vmMissing = HistoryItemViewModel(item: itemMissing, store: storeMissing, whisperAvailable: true)
        XCTAssertFalse(vmMissing.isAudioAvailable)
        XCTAssertEqual(vmMissing.audioUnavailableTooltip, "Audio unavailable")
        XCTAssertFalse(vmMissing.canRetry)
        XCTAssertFalse(vmMissing.canReTranscribe)
        XCTAssertFalse(vmMissing.showsOfflineFallback, "Offline fallback must be false when audio unavailable")
        XCTAssertFalse(vmMissing.canRetry(attempt: failed))
        XCTAssertFalse(vmMissing.canReTranscribe(attempt: failed))

        let nilItem = HistoryItem(id: UUID(), audioAsset: nil, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let vmNil = HistoryItemViewModel(item: nilItem, store: storeMissing, whisperAvailable: true)
        XCTAssertFalse(vmNil.isAudioAvailable)
        XCTAssertFalse(vmNil.canRetry)
        XCTAssertFalse(vmNil.canReTranscribe)

        let availableStore = SmokeAudioStore(existsMap: ["present.wav": true])
        let presentAsset = AudioAsset(id: UUID(), source: .importedFile, internalFileName: "present.wav", originalFileName: "orig.m4a", durationSeconds: 0.3, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: false)
        let itemPresent = HistoryItem(id: UUID(), audioAsset: presentAsset, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        let vmPresent = HistoryItemViewModel(item: itemPresent, store: availableStore, whisperAvailable: true)
        XCTAssertTrue(vmPresent.isAudioAvailable)
        XCTAssertNil(vmPresent.audioUnavailableTooltip)
        XCTAssertTrue(vmPresent.canRetry)
        XCTAssertTrue(vmPresent.canReTranscribe)
        XCTAssertTrue(vmPresent.canRetry(attempt: failed))
    }

    func test_historyDisabledProviderExplanationAndOfflineFallback() {
        let failedCloud = TranscriptionAttempt(providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "timeout", createdAt: Date(), durationMs: 300)
        let asset = AudioAsset(id: UUID(), source: .microphone, internalFileName: "ok.wav", originalFileName: nil, durationSeconds: 0.3, byteSize: 100, createdAt: Date(), expiresAt: nil, isPendingProtected: false)
        let item = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failedCloud], authoritativeAttemptID: nil, createdAt: Date())
        let store = SmokeAudioStore(existsMap: ["ok.wav": true])
        let vmNoWhisper = HistoryItemViewModel(item: item, store: store, whisperAvailable: false)
        XCTAssertFalse(vmNoWhisper.showsOfflineFallback)
        XCTAssertFalse(vmNoWhisper.showsOfflineFallback(for: failedCloud))
        let vmWhisper = HistoryItemViewModel(item: item, store: store, whisperAvailable: true)
        XCTAssertTrue(vmWhisper.showsOfflineFallback)
        XCTAssertTrue(vmWhisper.showsOfflineFallback(for: failedCloud))
        let failedLocal = TranscriptionAttempt(providerID: "local-whisper", modelName: "large", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "x", createdAt: Date(), durationMs: 300)
        let itemLocal = HistoryItem(id: UUID(), audioAsset: asset, attempts: [failedLocal], authoritativeAttemptID: nil, createdAt: Date())
        let vmLocal = HistoryItemViewModel(item: itemLocal, store: store, whisperAvailable: true)
        XCTAssertFalse(vmLocal.showsOfflineFallback, "Local-whisper failures must not show offline fallback")

        let vm = TranscribeFileViewModel(providerID: "groq", keyProvider: { _ in nil })
        let reason = vm.availabilityReason(for: "groq")
        XCTAssertNotNil(reason)
        XCTAssertTrue(reason!.contains("Providers") || reason!.contains("API key"))

        let googleVM = TranscribeFileViewModel(providerID: "groq")
        let incompat = googleVM.incompatibilityReason(for: "google", duration: 120)
        XCTAssertNotNil(incompat)
        XCTAssertTrue(incompat!.contains("60"))
    }

    func test_historyAuthoritativeSelectionOnlyChangesPointer() {
        let s1 = TranscriptionAttempt(providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "one", processedText: nil, authoritativeText: "one", status: .success, failureReason: nil, createdAt: Date(), durationMs: 300)
        let s2 = TranscriptionAttempt(providerID: "openai", modelName: "m2", languageCode: "en", providerOptions: [:], applyTextProcessing: false, rawText: "two", processedText: nil, authoritativeText: "two", status: .success, failureReason: nil, createdAt: Date().addingTimeInterval(10), durationMs: 300)
        var item = HistoryItem(id: UUID(), audioAsset: nil, attempts: [s1, s2], authoritativeAttemptID: s1.id, createdAt: Date())
        let before = item.attempts
        item.setAuthoritativeAttempt(id: s2.id)
        XCTAssertEqual(item.authoritativeAttemptID, s2.id)
        XCTAssertEqual(item.attempts, before, "setAuthoritativeAttempt must not mutate attempts")
    }

    func test_historyStatusDescriptions() {
        let pending = TranscriptionAttempt(providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .pending, failureReason: nil, createdAt: Date(), durationMs: 300)
        let success = TranscriptionAttempt(providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: "ok", processedText: nil, authoritativeText: "ok", status: .success, failureReason: nil, createdAt: Date(), durationMs: 300)
        let failed = TranscriptionAttempt(providerID: "groq", modelName: "m", languageCode: "ar", providerOptions: [:], applyTextProcessing: false, rawText: nil, processedText: nil, authoritativeText: nil, status: .failed, failureReason: "x", createdAt: Date(), durationMs: 300)
        let store = SmokeAudioStore(existsMap: [:])
        let itemPending = HistoryItem(id: UUID(), audioAsset: nil, attempts: [pending], authoritativeAttemptID: nil, createdAt: Date())
        XCTAssertEqual(HistoryItemViewModel(item: itemPending, store: store, whisperAvailable: false).statusDescription, "Transcribing…")
        let itemSuccess = HistoryItem(id: UUID(), audioAsset: nil, attempts: [success], authoritativeAttemptID: success.id, createdAt: Date())
        XCTAssertEqual(HistoryItemViewModel(item: itemSuccess, store: store, whisperAvailable: false).statusDescription, "Completed")
        let itemFailed = HistoryItem(id: UUID(), audioAsset: nil, attempts: [failed], authoritativeAttemptID: nil, createdAt: Date())
        XCTAssertEqual(HistoryItemViewModel(item: itemFailed, store: store, whisperAvailable: false).statusDescription, "Failed")
    }
}
