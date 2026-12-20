import AVFoundation
import Foundation

enum AudioNormalizerError: LocalizedError, Sendable {
    case unsupportedFormat(String)
    case corruptFile(String)
    case conversionFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let msg): return msg
        case .corruptFile(let msg): return msg
        case .conversionFailed(let msg): return msg
        }
    }
}

enum AudioNormalizer {
    static let supportedExtensions: Set<String> = ["wav", "mp3", "m4a", "aac", "aiff", "aif"]
    static let supportedListForMessage = "WAV, MP3, M4A, AAC, AIFF, AIF"
    static let targetSampleRate: Double = 16_000
    static let targetChannels: Int = 1
    static let targetBitsPerSample: Int = 16

    static func validateExtension(_ ext: String) throws {
        let trimmed = ext.trimmingCharacters(in: .whitespacesAndNewlines)
        var lower = trimmed.lowercased()
        if lower.hasPrefix(".") {
            lower = String(lower.dropFirst())
        }
        if lower.isEmpty {
            throw AudioNormalizerError.unsupportedFormat(
                "Unsupported audio format \"\(ext)\": supported formats are: \(supportedListForMessage)."
            )
        }
        if supportedExtensions.contains(lower) { return }
        throw AudioNormalizerError.unsupportedFormat(
            "Unsupported audio format \"\(ext)\": supported formats are: \(supportedListForMessage)."
        )
    }

    internal struct NormalizationTestHooks: Sendable {
        var maxIterations: Int? = nil
        var injectReadErrorAfterChunks: Int? = nil
        var injectInputBufferAllocationFailure: Bool = false
        static let `default` = NormalizationTestHooks()
    }

    static func normalize(fileAt url: URL) async throws -> Data {
        try await normalize(fileAt: url, testHooks: .default)
    }

    internal static func normalize(fileAt url: URL, testHooks: NormalizationTestHooks) async throws -> Data {
        let ext = url.pathExtension
        do {
            try validateExtension(ext)
        } catch {
            if case AudioNormalizerError.unsupportedFormat = error {
                let name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
                throw AudioNormalizerError.unsupportedFormat(
                    "Unsupported audio format \"\(ext.isEmpty ? name : ext)\" for file \"\(name)\", supported formats are: \(supportedListForMessage)."
                )
            }
            throw error
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw AudioNormalizerError.corruptFile(
                "Cannot read audio file \"\(url.lastPathComponent)\": file not found."
            )
        }
        let hooks = testHooks
        return try await Task.detached(priority: .userInitiated) {
            try syncNormalize(fileAt: url, testHooks: hooks)
        }.value
    }

    static func normalize(data: Data, fileExtension: String) async throws -> Data {
        try validateExtension(fileExtension)
        let lower = fileExtension.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = lower.hasPrefix(".") ? String(lower.dropFirst()) : lower
        let ext = clean.isEmpty ? "wav" : clean
        return try await Task.detached(priority: .userInitiated) {
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("tonotap_normalize_\(UUID().uuidString).\(ext)")
            try data.write(to: tmp, options: .atomic)
            defer { try? FileManager.default.removeItem(at: tmp) }
            do {
                return try syncNormalize(fileAt: tmp)
            } catch let error as AudioNormalizerError {
                throw error
            } catch {
                throw AudioNormalizerError.corruptFile(
                    "Cannot read audio data with extension \"\(fileExtension)\": \(error.localizedDescription). Supported formats are: \(supportedListForMessage)."
                )
            }
        }.value
    }

    static func probeDurationSeconds(fileAt url: URL) throws -> TimeInterval {
        let ext = url.pathExtension
        try validateExtension(ext)
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw AudioNormalizerError.corruptFile(
                "Cannot read audio file \"\(url.lastPathComponent)\": \(error.localizedDescription). Supported formats are: \(supportedListForMessage)."
            )
        }
        let sampleRate = file.processingFormat.sampleRate
        guard sampleRate > 0, file.length >= 0 else {
            throw AudioNormalizerError.corruptFile(
                "Cannot determine duration for \"\(url.lastPathComponent)\": invalid audio format."
            )
        }
        let duration = Double(file.length) / sampleRate
        guard duration.isFinite, duration >= 0 else {
            throw AudioNormalizerError.corruptFile(
                "Cannot determine duration for \"\(url.lastPathComponent)\": invalid duration."
            )
        }
        return duration
    }

    private static func syncNormalize(fileAt url: URL, testHooks: NormalizationTestHooks = .default) throws -> Data {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw AudioNormalizerError.corruptFile(
                "Cannot read audio file \"\(url.lastPathComponent)\": \(error.localizedDescription). Supported formats are: \(supportedListForMessage)."
            )
        }

        let sourceFormat = file.processingFormat
        guard sourceFormat.sampleRate > 0, sourceFormat.channelCount > 0 else {
            throw AudioNormalizerError.corruptFile(
                "Cannot read audio file \"\(url.lastPathComponent)\": invalid source format."
            )
        }

        guard
            let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: targetSampleRate,
                channels: AVAudioChannelCount(targetChannels),
                interleaved: false
            )
        else {
            throw AudioNormalizerError.conversionFailed(
                "Conversion failed for \"\(url.lastPathComponent)\": cannot create target format."
            )
        }

        guard let converter = AVAudioConverter(from: sourceFormat, to: targetFormat) else {
            throw AudioNormalizerError.conversionFailed(
                "Conversion failed for \"\(url.lastPathComponent)\": cannot create audio converter."
            )
        }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering

        if file.length == 0 {
            return WAVBuilder.buildWAV(
                pcmData: Data(),
                sampleRate: UInt32(targetSampleRate),
                channels: UInt16(targetChannels)
            )
        }

        var outputSamples: [Float] = []
        outputSamples.reserveCapacity(Int(Double(file.length) * targetSampleRate / sourceFormat.sampleRate) + 1024)

        var eof = false
        var capturedReadError: Error?
        var chunksProvided = 0
        let chunkSize: AVAudioFrameCount = 4096

        let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
            if capturedReadError != nil {
                outStatus.pointee = .endOfStream
                return nil
            }
            if eof {
                outStatus.pointee = .endOfStream
                return nil
            }
            if file.framePosition >= file.length {
                eof = true
                outStatus.pointee = .endOfStream
                return nil
            }
            if testHooks.injectInputBufferAllocationFailure {
                capturedReadError = NSError(domain: "AudioNormalizer", code: 1001, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate input buffer for \"\(url.lastPathComponent)\""])
                eof = true
                outStatus.pointee = .endOfStream
                return nil
            }
            if let trigger = testHooks.injectReadErrorAfterChunks, chunksProvided == trigger {
                capturedReadError = NSError(domain: "AudioNormalizerTest", code: 999, userInfo: [NSLocalizedDescriptionKey: "Simulated read failure for \"\(url.lastPathComponent)\""])
                eof = true
                outStatus.pointee = .endOfStream
                return nil
            }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: chunkSize) else {
                capturedReadError = NSError(domain: "AudioNormalizer", code: 1001, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate input buffer for \"\(url.lastPathComponent)\""])
                eof = true
                outStatus.pointee = .endOfStream
                return nil
            }
            do {
                try file.read(into: buffer)
            } catch {
                if file.framePosition >= file.length {
                    eof = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                capturedReadError = error
                eof = true
                outStatus.pointee = .endOfStream
                return nil
            }
            if buffer.frameLength == 0 {
                eof = true
                outStatus.pointee = .endOfStream
                return nil
            }
            chunksProvided += 1
            outStatus.pointee = .haveData
            return buffer
        }

        var conversionDone = false
        var iteration = 0
        let maxIterations = testHooks.maxIterations ?? 20000

        while !conversionDone, iteration < maxIterations {
            iteration += 1
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: 8192) else {
                throw AudioNormalizerError.conversionFailed(
                    "Conversion failed for \"\(url.lastPathComponent)\": cannot allocate output buffer."
                )
            }
            var convError: NSError?
            let status = converter.convert(to: outBuffer, error: &convError, withInputFrom: inputBlock)
            if let convError {
                throw AudioNormalizerError.conversionFailed(
                    "Conversion failed for \"\(url.lastPathComponent)\": \(convError.localizedDescription)"
                )
            }
            if let captured = capturedReadError {
                throw AudioNormalizerError.conversionFailed(
                    "Cannot read audio file \"\(url.lastPathComponent)\": \(captured.localizedDescription)"
                )
            }
            if outBuffer.frameLength > 0, let channelData = outBuffer.floatChannelData {
                let count = Int(outBuffer.frameLength)
                outputSamples.append(contentsOf: UnsafeBufferPointer(start: channelData[0], count: count))
            }
            switch status {
            case .endOfStream:
                conversionDone = true
            case .error:
                throw AudioNormalizerError.conversionFailed(
                    "Conversion failed for \"\(url.lastPathComponent)\"."
                )
            case .inputRanDry:
                if eof && outBuffer.frameLength == 0 {
                    conversionDone = true
                }
            case .haveData:
                break
            @unknown default:
                break
            }
        }

        if let captured = capturedReadError {
            throw AudioNormalizerError.conversionFailed(
                "Cannot read audio file \"\(url.lastPathComponent)\": \(captured.localizedDescription)"
            )
        }
        if !conversionDone {
            throw AudioNormalizerError.conversionFailed(
                "Conversion failed for \"\(url.lastPathComponent)\": converter did not finish within \(maxIterations) iterations."
            )
        }

        let pcmData = floatToInt16Data(outputSamples)
        return WAVBuilder.buildWAV(
            pcmData: pcmData,
            sampleRate: UInt32(targetSampleRate),
            channels: UInt16(targetChannels)
        )
    }

    private static func floatToInt16Data(_ samples: [Float]) -> Data {
        guard !samples.isEmpty else { return Data() }
        var ints = [Int16](repeating: 0, count: samples.count)
        for i in 0..<samples.count {
            let clamped = max(-1.0, min(1.0, samples[i]))
            let scaled = clamped * Float(Int16.max)
            ints[i] = Int16(scaled)
        }
        return ints.withUnsafeBytes { Data($0) }
    }

    static func durationSeconds(forWAVData data: Data) -> TimeInterval? {
        guard data.count >= 44 else { return nil }
        guard data.prefix(4).elementsEqual(Data("RIFF".utf8)),
            data[8..<12].elementsEqual(Data("WAVE".utf8))
        else { return nil }
        func readU32LE(_ offset: Int) -> UInt32? {
            guard offset + 4 <= data.count else { return nil }
            return UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8) | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
        }
        func readU16LE(_ offset: Int) -> UInt16? {
            guard offset + 2 <= data.count else { return nil }
            return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
        }
        guard let sampleRate = readU32LE(24),
            let channels = readU16LE(22),
            let bitsPerSample = readU16LE(34),
            let dataSize = readU32LE(40),
            sampleRate > 0, channels > 0, bitsPerSample > 0
        else { return nil }
        let bytesPerSecond = Double(sampleRate) * Double(channels) * Double(bitsPerSample) / 8.0
        guard bytesPerSecond > 0 else { return nil }
        return Double(dataSize) / bytesPerSecond
    }
}
