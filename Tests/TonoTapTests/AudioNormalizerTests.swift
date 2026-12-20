import AVFoundation
import XCTest

@testable import TonoTap

@MainActor
final class AudioNormalizerTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("AudioNormalizerTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    private func tempURL(ext: String) -> URL {
        tempDir.appendingPathComponent(UUID().uuidString + "." + ext)
    }

    private func parseWAVHeader(_ data: Data) -> (valid: Bool, sampleRate: UInt32, channels: UInt16, bits: UInt16, format: UInt16, dataSize: UInt32) {
        guard data.count >= 44 else { return (false, 0, 0, 0, 0, 0) }
        guard data[0..<4].elementsEqual(Data("RIFF".utf8)), data[8..<12].elementsEqual(Data("WAVE".utf8)) else { return (false, 0, 0, 0, 0, 0) }
        func u32(_ o: Int) -> UInt32 { UInt32(data[o]) | (UInt32(data[o + 1]) << 8) | (UInt32(data[o + 2]) << 16) | (UInt32(data[o + 3]) << 24) }
        func u16(_ o: Int) -> UInt16 { UInt16(data[o]) | (UInt16(data[o + 1]) << 8) }
        let format = u16(20)
        let channels = u16(22)
        let sampleRate = u32(24)
        let bits = u16(34)
        let dataSize = u32(40)
        return (true, sampleRate, channels, bits, format, dataSize)
    }

    private func wavDuration(_ data: Data) -> Double? {
        let h = parseWAVHeader(data)
        guard h.valid, h.sampleRate > 0, h.channels > 0, h.bits > 0 else { return nil }
        let bytesPerSec = Double(h.sampleRate) * Double(h.channels) * Double(h.bits) / 8.0
        return Double(h.dataSize) / bytesPerSec
    }

    private func makeSinePCM(sampleRate: Double, channels: Int, duration: Double, frequency: Double = 440) -> Data {
        let frames = Int(sampleRate * duration)
        var ints = [Int16](repeating: 0, count: frames * channels)
        for i in 0..<frames {
            let v = sin(2.0 * .pi * frequency * Double(i) / sampleRate)
            let s = Int16(v * Double(Int16.max) * 0.5)
            for ch in 0..<channels {
                ints[i * channels + ch] = s
            }
        }
        return ints.withUnsafeBytes { Data($0) }
    }

    private func writeWAVFile(at url: URL, sampleRate: UInt32, channels: UInt16, duration: Double) throws {
        let pcm = makeSinePCM(sampleRate: Double(sampleRate), channels: Int(channels), duration: duration)
        let wav = WAVBuilder.buildWAV(pcmData: pcm, sampleRate: sampleRate, channels: channels)
        try wav.write(to: url, options: .atomic)
    }

    private func writeAIFFFile(at url: URL, sampleRate: Double, channels: Int, duration: Double) throws {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: AVAudioChannelCount(channels), interleaved: false) else {
            throw NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "cannot create format"])
        }
        let frames = AVAudioFrameCount(sampleRate * duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
            throw NSError(domain: "Test", code: 2, userInfo: nil)
        }
        buffer.frameLength = frames
        for ch in 0..<channels {
            let ptr = buffer.floatChannelData![ch]
            for i in 0..<Int(frames) {
                ptr[i] = Float(sin(2.0 * .pi * 440.0 * Double(i) / sampleRate)) * 0.5
            }
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: false)
        try file.write(from: buffer)
    }

    private static let mp3Base64 = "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"

    private static let m4aBase64 = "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"

    private static let aacBase64 = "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"

    private func writeEmbeddedFile(base64: String, ext: String) throws -> URL {
        let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters)!
        let url = tempURL(ext: ext)
        try data.write(to: url, options: .atomic)
        return url
    }

    func test_wavPassThroughProducesValidHeader() async throws {
        let url = tempURL(ext: "wav")
        try writeWAVFile(at: url, sampleRate: 16000, channels: 1, duration: 0.2)
        let originalDuration = try AudioNormalizer.probeDurationSeconds(fileAt: url)
        let normalized = try await AudioNormalizer.normalize(fileAt: url)
        let header = parseWAVHeader(normalized)
        XCTAssertTrue(header.valid, "RIFF/WAVE header invalid")
        XCTAssertEqual(header.format, 1, "PCM format must be 1")
        XCTAssertEqual(header.sampleRate, 16000)
        XCTAssertEqual(header.channels, 1)
        XCTAssertEqual(header.bits, 16)
        XCTAssertEqual(normalized.count >= 44, true)
        XCTAssertGreaterThan(header.dataSize, 0)
        let normDuration = wavDuration(normalized) ?? 0
        XCTAssertEqual(originalDuration, normDuration, accuracy: 0.005, "Duration must be within 5ms")
        XCTAssertEqual(normDuration, 0.2, accuracy: 0.015)
    }

    func test_mp3ConvertsToTargetFormat() async throws {
        let url = try writeEmbeddedFile(base64: Self.mp3Base64, ext: "mp3")
        let normalized = try await AudioNormalizer.normalize(fileAt: url)
        let header = parseWAVHeader(normalized)
        XCTAssertTrue(header.valid)
        XCTAssertEqual(header.sampleRate, 16000)
        XCTAssertEqual(header.channels, 1)
        XCTAssertEqual(header.bits, 16)
        XCTAssertEqual(header.format, 1)
        XCTAssertGreaterThan(header.dataSize, 0)
        XCTAssertEqual(normalized.count, Int(header.dataSize) + 44)
        let dur = wavDuration(normalized) ?? 0
        XCTAssertGreaterThan(dur, 0.3)
        XCTAssertLessThan(dur, 0.7)
    }

    func test_m4aConvertsToTargetFormat() async throws {
        let url = try writeEmbeddedFile(base64: Self.m4aBase64, ext: "m4a")
        let normalized = try await AudioNormalizer.normalize(fileAt: url)
        let header = parseWAVHeader(normalized)
        XCTAssertTrue(header.valid)
        XCTAssertEqual(header.sampleRate, 16000)
        XCTAssertEqual(header.channels, 1)
        XCTAssertEqual(header.bits, 16)
        XCTAssertGreaterThan(header.dataSize, 0)
    }

    func test_aacConvertsToTargetFormat() async throws {
        let url = try writeEmbeddedFile(base64: Self.aacBase64, ext: "aac")
        let normalized = try await AudioNormalizer.normalize(fileAt: url)
        let header = parseWAVHeader(normalized)
        XCTAssertTrue(header.valid)
        XCTAssertEqual(header.sampleRate, 16000)
        XCTAssertEqual(header.channels, 1)
        XCTAssertEqual(header.bits, 16)
        XCTAssertGreaterThan(header.dataSize, 0)
    }

    func test_aiffAndAifNormalization() async throws {
        for ext in ["aiff", "aif"] {
            let url = tempURL(ext: ext)
            try writeAIFFFile(at: url, sampleRate: 44100, channels: 1, duration: 0.3)
            let normalized = try await AudioNormalizer.normalize(fileAt: url)
            let header = parseWAVHeader(normalized)
            XCTAssertTrue(header.valid, "AIFF \(ext) normalized header invalid")
            XCTAssertEqual(header.sampleRate, 16000, "AIFF \(ext) sampleRate")
            XCTAssertEqual(header.channels, 1)
            XCTAssertEqual(header.bits, 16)
            XCTAssertGreaterThan(header.dataSize, 0, "AIFF \(ext) dataSize")
        }
    }

    func test_validateExtensionCaseInsensitive() async throws {
        let urlLower = tempURL(ext: "wav")
        try writeWAVFile(at: urlLower, sampleRate: 16000, channels: 1, duration: 0.1)
        let urlUpper = tempDir.appendingPathComponent(UUID().uuidString + ".WAV")
        try FileManager.default.copyItem(at: urlLower, to: urlUpper)
        let normalized = try await AudioNormalizer.normalize(fileAt: urlUpper)
        XCTAssertTrue(parseWAVHeader(normalized).valid)

        let urlMp3Upper = try writeEmbeddedFile(base64: Self.mp3Base64, ext: "WAV")
        let urlCopy = tempDir.appendingPathComponent(UUID().uuidString + ".Mp3")
        try FileManager.default.copyItem(at: urlMp3Upper, to: urlCopy)
        try? FileManager.default.removeItem(at: urlMp3Upper)
        let mp3Data = try Data(contentsOf: try writeEmbeddedFile(base64: Self.mp3Base64, ext: "mp3"))
        let mp3Tmp = tempDir.appendingPathComponent(UUID().uuidString + ".Mp3")
        try mp3Data.write(to: mp3Tmp)
        let n2 = try await AudioNormalizer.normalize(fileAt: mp3Tmp)
        XCTAssertTrue(parseWAVHeader(n2).valid)

        XCTAssertNoThrow(try AudioNormalizer.validateExtension("WAV"))
        XCTAssertNoThrow(try AudioNormalizer.validateExtension("Mp3"))
        XCTAssertNoThrow(try AudioNormalizer.validateExtension(".aIfF"))
    }

    func test_unsupportedExtensionThrows() async {
        let url = tempURL(ext: "ogg")
        try? Data("not audio".utf8).write(to: url)
        do {
            _ = try await AudioNormalizer.normalize(fileAt: url)
            XCTFail("should throw unsupportedFormat for .ogg")
        } catch let error as AudioNormalizerError {
            if case .unsupportedFormat(let msg) = error {
                XCTAssertTrue(msg.lowercased().contains("unsupported"), "message: \(msg)")
                XCTAssertTrue(msg.lowercased().contains("ogg"), "message must name extension: \(msg)")
                XCTAssertTrue(msg.contains("WAV") || msg.contains("MP3"), "must list supported formats: \(msg)")
            } else {
                XCTFail("wrong case \(error)")
            }
        } catch {
            XCTFail("wrong error \(error)")
        }
        do {
            try AudioNormalizer.validateExtension("ogg")
            XCTFail("validateExtension should throw")
        } catch let error as AudioNormalizerError {
            if case .unsupportedFormat(let msg) = error {
                XCTAssertTrue(msg.lowercased().contains("ogg"))
            } else {
                XCTFail("wrong")
            }
        } catch { XCTFail("wrong") }
    }

    func test_supportedCorruptFileThrowsCorrupt() async {
        let url = tempURL(ext: "wav")
        try? Data("corrupt not a wav header at all!!!!".utf8).write(to: url)
        do {
            _ = try await AudioNormalizer.normalize(fileAt: url)
            XCTFail("corrupt wav should throw corruptFile")
        } catch let error as AudioNormalizerError {
            if case .corruptFile(let msg) = error {
                XCTAssertTrue(msg.lowercased().contains("cannot read") || msg.lowercased().contains("corrupt"), "\(msg)")
            } else {
                XCTFail("expected corruptFile got \(error)")
            }
        } catch {
            XCTFail("expected AudioNormalizerError")
        }

        let url2 = tempURL(ext: "m4a")
        try? Data([0x00, 0x01, 0x02, 0x03, 0xFF]).write(to: url2)
        do {
            _ = try await AudioNormalizer.normalize(fileAt: url2)
            XCTFail("corrupt m4a should throw")
        } catch let error as AudioNormalizerError {
            if case .corruptFile = error {} else { XCTFail("expected corruptFile \(error)") }
        } catch { XCTFail("wrong") }
    }

    func test_probeDurationMatchesNormalizedWithin10ms() async throws {
        let url = tempURL(ext: "wav")
        try writeWAVFile(at: url, sampleRate: 44100, channels: 2, duration: 0.6)
        let probed = try AudioNormalizer.probeDurationSeconds(fileAt: url)
        let normalized = try await AudioNormalizer.normalize(fileAt: url)
        let normDur = wavDuration(normalized) ?? 0
        XCTAssertEqual(probed, normDur, accuracy: 0.010, "probe \(probed) vs normalized \(normDur)")
        XCTAssertEqual(probed, 0.6, accuracy: 0.02)
    }

    func test_probeDurationFiniteNonNegative() throws {
        let url = tempURL(ext: "wav")
        try writeWAVFile(at: url, sampleRate: 16000, channels: 1, duration: 0.15)
        let d = try AudioNormalizer.probeDurationSeconds(fileAt: url)
        XCTAssertTrue(d.isFinite)
        XCTAssertGreaterThanOrEqual(d, 0)
        XCTAssertEqual(d, 0.15, accuracy: 0.01)
    }

    func test_audioAssetStoreImportedPersistsNormalizedCanonical() async throws {
        let storeDir = tempDir.appendingPathComponent("Store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        let store = AudioAssetStore(recordingsDirectory: storeDir)
        let src = tempURL(ext: "wav")
        try writeWAVFile(at: src, sampleRate: 48000, channels: 2, duration: 0.4)
        let originalName = src.lastPathComponent
        let asset = try await store.saveImportedAudio(fileAt: src)
        XCTAssertEqual(asset.source, .importedFile)
        XCTAssertEqual(asset.originalFileName, originalName)
        XCTAssertTrue(store.exists(asset))
        let loaded = try store.loadWAVData(for: asset)
        let header = parseWAVHeader(loaded)
        XCTAssertTrue(header.valid)
        XCTAssertEqual(header.sampleRate, 16000)
        XCTAssertEqual(header.channels, 1)
        XCTAssertEqual(header.bits, 16)
        XCTAssertEqual(asset.byteSize, loaded.count)
        let expectedDur = wavDuration(loaded) ?? 0
        XCTAssertNotNil(asset.durationSeconds)
        XCTAssertEqual(asset.durationSeconds ?? 0, expectedDur, accuracy: 0.010)
        XCTAssertEqual(asset.byteSize, loaded.count)
    }

    func test_multiBufferLongInputDoesNotTruncate() async throws {
        let url = tempURL(ext: "wav")
        try writeWAVFile(at: url, sampleRate: 48000, channels: 2, duration: 3.2)
        let normalized = try await AudioNormalizer.normalize(fileAt: url)
        let header = parseWAVHeader(normalized)
        XCTAssertTrue(header.valid)
        XCTAssertEqual(header.sampleRate, 16000)
        XCTAssertEqual(header.channels, 1)
        let dur = wavDuration(normalized) ?? 0
        XCTAssertEqual(dur, 3.2, accuracy: 0.015, "Long input must not truncate, got \(dur)")
        let expectedDataSize = Int(3.2 * 16000 * 2)
        XCTAssertEqual(Int(header.dataSize), expectedDataSize, accuracy: 4000, "Data size should reflect full duration")
    }

    func test_normalizeDataWithExtension() async throws {
        let url = tempURL(ext: "wav")
        try writeWAVFile(at: url, sampleRate: 44100, channels: 1, duration: 0.25)
        let data = try Data(contentsOf: url)
        let normalized = try await AudioNormalizer.normalize(data: data, fileExtension: "wav")
        let h = parseWAVHeader(normalized)
        XCTAssertTrue(h.valid)
        XCTAssertEqual(h.sampleRate, 16000)
    }

    func test_normalizeDataCaseInsensitiveExtension() async throws {
        let url = tempURL(ext: "wav")
        try writeWAVFile(at: url, sampleRate: 16000, channels: 1, duration: 0.1)
        let data = try Data(contentsOf: url)
        let normalized = try await AudioNormalizer.normalize(data: data, fileExtension: "WAV")
        XCTAssertTrue(parseWAVHeader(normalized).valid)
    }

    func test_readFailureIsNotSilentlyTruncated() async throws {
        let url = tempURL(ext: "wav")
        try writeWAVFile(at: url, sampleRate: 44100, channels: 2, duration: 1.0)
        do {
            _ = try await AudioNormalizer.normalize(fileAt: url, testHooks: .init(injectReadErrorAfterChunks: 1))
            XCTFail("Injected read failure should throw conversionFailed, not return truncated WAV")
        } catch let error as AudioNormalizerError {
            if case .conversionFailed(let msg) = error {
                XCTAssertTrue(msg.contains(url.lastPathComponent) || msg.lowercased().contains("cannot read"), "Message must name file and indicate read failure: \(msg)")
            } else {
                XCTFail("Expected conversionFailed, got \(error)")
            }
        }
        let ok = try await AudioNormalizer.normalize(fileAt: url)
        XCTAssertTrue(parseWAVHeader(ok).valid, "Production path after injected failure must succeed and not be contaminated")
    }

    func test_maxIterationsLimitThrowsExplicitly() async throws {
        let url = tempURL(ext: "wav")
        try writeWAVFile(at: url, sampleRate: 48000, channels: 2, duration: 2.5)
        do {
            _ = try await AudioNormalizer.normalize(fileAt: url, testHooks: .init(maxIterations: 2))
            XCTFail("Hitting maxIterations should throw conversionFailed, not return partial")
        } catch let error as AudioNormalizerError {
            if case .conversionFailed(let msg) = error {
                XCTAssertTrue(msg.lowercased().contains("did not finish") || msg.lowercased().contains("iterations"), "Message must indicate iteration limit: \(msg)")
                XCTAssertTrue(msg.contains(url.lastPathComponent), "Message must name file: \(msg)")
            } else {
                XCTFail("Expected conversionFailed, got \(error)")
            }
        }
        let ok = try await AudioNormalizer.normalize(fileAt: url)
        let dur = wavDuration(ok) ?? 0
        XCTAssertEqual(dur, 2.5, accuracy: 0.02, "Production path after injected limit must not be contaminated")
    }

    func test_inputBufferAllocationFailureThrows() async throws {
        let url = tempURL(ext: "wav")
        try writeWAVFile(at: url, sampleRate: 44100, channels: 1, duration: 0.5)
        do {
            _ = try await AudioNormalizer.normalize(fileAt: url, testHooks: .init(injectInputBufferAllocationFailure: true))
            XCTFail("Injected allocation failure should throw conversionFailed, not return truncated WAV")
        } catch let error as AudioNormalizerError {
            if case .conversionFailed(let msg) = error {
                XCTAssertTrue(msg.contains(url.lastPathComponent), "Message must name file: \(msg)")
                XCTAssertTrue(msg.lowercased().contains("allocate"), "Message must indicate allocation failure: \(msg)")
            } else {
                XCTFail("Expected conversionFailed, got \(error)")
            }
        }
        let ok = try await AudioNormalizer.normalize(fileAt: url)
        XCTAssertTrue(parseWAVHeader(ok).valid, "Production path after allocation failure injection must succeed")
    }

    func test_normalizedAudioAcceptedByCloudMockAndWhisperKitStub() async throws {
        struct CloudMock: TranscriptionProvider {
            var providerID: String { "groq" }
            var displayName: String { "Groq" }
            var requiresNetwork: Bool { true }
            var requiresAPIKey: Bool { true }
            var supportedLanguages: [String] { ["ar"] }
            var availableModels: [String] { ["whisper-large-v3"] }
            func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                guard audioData.count >= 44, audioData[0..<4].elementsEqual(Data("RIFF".utf8)) else { throw TranscriptionError.invalidResponse("bad wav") }
                return TranscriptionResult(text: "cloud accepted", language: language, duration: nil, provider: providerID)
            }
        }
        struct WhisperStub: TranscriptionProvider {
            var providerID: String { "local-whisper" }
            var displayName: String { "Local" }
            var requiresNetwork: Bool { false }
            var requiresAPIKey: Bool { false }
            var supportedLanguages: [String] { ["ar"] }
            var availableModels: [String] { ["large"] }
            func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
                guard audioData.count >= 44 else { throw TranscriptionError.invalidResponse("too short") }
                guard audioData[8..<12].elementsEqual(Data("WAVE".utf8)) else { throw TranscriptionError.invalidResponse("no WAVE") }
                return TranscriptionResult(text: "whisper accepted", language: language, duration: nil, provider: providerID)
            }
        }
        let wavURL = tempURL(ext: "wav")
        try writeWAVFile(at: wavURL, sampleRate: 44100, channels: 2, duration: 0.35)
        let mp3URL = try writeEmbeddedFile(base64: Self.mp3Base64, ext: "mp3")
        for url in [wavURL, mp3URL] {
            let normalized = try await AudioNormalizer.normalize(fileAt: url)
            let h = parseWAVHeader(normalized)
            XCTAssertTrue(h.valid, "normalized header invalid for \(url.lastPathComponent)")
            XCTAssertEqual(h.sampleRate, 16000)
            XCTAssertEqual(h.channels, 1)
            XCTAssertEqual(h.bits, 16)
            let cloud = CloudMock()
            let cRes = try await cloud.transcribe(audioData: normalized, model: "whisper-large-v3", language: "ar")
            XCTAssertEqual(cRes.text, "cloud accepted")
            let whisper = WhisperStub()
            let wRes = try await whisper.transcribe(audioData: normalized, model: "large", language: "ar")
            XCTAssertEqual(wRes.text, "whisper accepted")
            let engineCloud = TranscriptionJobEngine(transcriberFactory: { id, _ in id == "groq" ? cloud : nil }, textProcessor: { _, _ in nil }, onPersist: { _, _ in }, clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false }, durationEstimator: { _ in 0.35 }, onLog: { _, _ in })
            let job = TranscriptionJob(audioAssetID: UUID(), providerID: "groq", modelName: "whisper-large-v3", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
            let eRes = await engineCloud.run(job: job, audioData: normalized)
            XCTAssertEqual(eRes.attempt.status, .success)
            let engineLocal = TranscriptionJobEngine(transcriberFactory: { id, _ in id == "local-whisper" ? whisper : nil }, textProcessor: { _, _ in nil }, onPersist: { _, _ in }, clipboardWriter: { _ in }, notifier: { _ in }, isDelayed: { false }, durationEstimator: { _ in 0.35 }, onLog: { _, _ in })
            let jobLocal = TranscriptionJob(audioAssetID: UUID(), providerID: "local-whisper", modelName: "large", languageCode: "ar", providerOptions: [:], applyTextProcessing: false)
            let eResLocal = await engineLocal.run(job: jobLocal, audioData: normalized)
            XCTAssertEqual(eResLocal.attempt.status, .success)
        }
        let aiffURL = tempURL(ext: "aiff")
        try writeAIFFFile(at: aiffURL, sampleRate: 44100, channels: 1, duration: 0.3)
        let aiffNorm = try await AudioNormalizer.normalize(fileAt: aiffURL)
        XCTAssertTrue(parseWAVHeader(aiffNorm).valid)
        let cloud2 = CloudMock()
        let c2 = try await cloud2.transcribe(audioData: aiffNorm, model: "m", language: "ar")
        XCTAssertEqual(c2.text, "cloud accepted")
    }
}
