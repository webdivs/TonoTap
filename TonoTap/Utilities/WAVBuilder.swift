import Foundation

enum WAVBuilder {
    /// Builds a valid WAV file from PCM data (16-bit mono).
    /// - Parameters:
    ///   - pcmData: Raw PCM samples (16-bit signed, little-endian)
    ///   - sampleRate: Sample rate in Hz (e.g. 16000)
    ///   - channels: Number of channels (typically 1 for mono)
    /// - Returns: Complete WAV file data
    static func buildWAV(pcmData: Data, sampleRate: UInt32, channels: UInt16 = 1) -> Data {
        let bitsPerSample: UInt16 = 16
        let bytesPerSample = bitsPerSample / 8
        let blockAlign = channels * bytesPerSample
        let byteRate = sampleRate * UInt32(blockAlign)
        let dataSize = UInt32(pcmData.count)
        let fileSize = 36 + dataSize

        var wav = Data()

        // RIFF header
        wav.append(Data("RIFF".utf8))
        wav.append(withUnsafeBytes(of: fileSize.littleEndian) { Data($0) })
        wav.append(Data("WAVE".utf8))

        // fmt chunk
        wav.append(Data("fmt ".utf8))
        wav.append(withUnsafeBytes(of: UInt32(16).littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) })  // PCM format
        wav.append(withUnsafeBytes(of: channels.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: sampleRate.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: byteRate.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: blockAlign.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: bitsPerSample.littleEndian) { Data($0) })

        // data chunk
        wav.append(Data("data".utf8))
        wav.append(withUnsafeBytes(of: dataSize.littleEndian) { Data($0) })
        wav.append(pcmData)

        return wav
    }
}
