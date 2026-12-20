import Foundation
import WhisperKit

/// Implements TranscriptionProvider using WhisperKit for fully on-device inference.
/// Audio never leaves the device. Requires a downloaded model on disk.
final class WhisperKitTranscriber: TranscriptionProvider, @unchecked Sendable {
    let providerID: String = "local-whisper"
    let displayName: String = "Local Whisper"
    let requiresNetwork: Bool = false
    let requiresAPIKey: Bool = false
    let supportedLanguages: [String] = [
        "ar", "en", "es", "fr", "de", "it", "ja", "ko", "pt", "ru", "zh",
        "nl", "pl", "sv", "tr", "uk", "hi", "id", "th", "vi", "he", "fa",
    ]
    let availableModels: [String] = [
        "large-v3-turbo", "large-v3", "small", "base", "tiny",
    ]

    var initialPrompt: String = ""

    private var whisperKit: WhisperKit?
    private let modelPath: String
    private let lock = NSLock()

    init(modelPath: String) {
        self.modelPath = modelPath
    }

    func transcribe(audioData: Data, model: String, language: String) async throws -> TranscriptionResult {
        let kit = try await getOrLoadWhisperKit()
        let audioSamples = try convertWAVToFloatArray(audioData)

        // Encode the initial prompt into conditioning tokens so the decoder is
        // primed toward the expected spelling/style (e.g. Arabic orthography).
        // WhisperKit trims/filters special tokens internally; we pass the raw
        // encoding. A leading space matches Whisper's prompt-tokenization convention.
        var promptTokens: [Int]?
        let trimmedPrompt = initialPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPrompt.isEmpty, let tokenizer = kit.tokenizer {
            let encoded = tokenizer.encode(text: " " + trimmedPrompt)
                .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
            promptTokens = encoded.isEmpty ? nil : encoded
        }

        let options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: language.isEmpty ? nil : language,
            temperature: 0.0,
            usePrefillPrompt: true,
            detectLanguage: language.isEmpty,
            promptTokens: promptTokens
        )

        let results = try await kit.transcribe(audioArray: audioSamples, decodeOptions: options)
        let text = results.map { $0.text }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let detectedLang = results.first?.language

        return TranscriptionResult(
            text: text,
            language: detectedLang ?? language,
            duration: nil,
            provider: displayName
        )
    }

    /// Loads the model in the background so it's ready before the first transcription.
    /// Call this at app/pipeline startup to hide load time from the user.
    func preload() async throws {
        _ = try await getOrLoadWhisperKit()
    }

    // MARK: - Private

    /// Lazily loads the WhisperKit pipeline. Thread-safe via NSLock.
    private func getOrLoadWhisperKit() async throws -> WhisperKit {
        if let existing = lock.withLock({ whisperKit }) {
            return existing
        }

        // Force cpuAndGPU for all compute units to bypass the slow ANE
        // (Neural Engine) compilation that takes 60-150s on first load.
        // M-series GPUs are fast enough: inference stays under 5 seconds.
        let compute = ModelComputeOptions(
            melCompute: .cpuAndGPU,
            audioEncoderCompute: .cpuAndGPU,
            textDecoderCompute: .cpuAndGPU
        )

        let config = WhisperKitConfig(
            modelFolder: modelPath,
            computeOptions: compute,
            verbose: false,
            logLevel: .none,
            prewarm: false,
            load: true
        )
        let kit = try await WhisperKit(config)
        lock.withLock { self.whisperKit = kit }
        return kit
    }

    /// Strips the 44-byte WAV header and converts Int16 PCM samples to Float in [-1.0, 1.0].
    private func convertWAVToFloatArray(_ wavData: Data) throws -> [Float] {
        guard wavData.count > 44 else {
            throw TranscriptionError.invalidResponse("Audio data too short to contain WAV header")
        }
        let pcmData = wavData.dropFirst(44)
        let sampleCount = pcmData.count / MemoryLayout<Int16>.size
        guard sampleCount > 0 else {
            throw TranscriptionError.invalidResponse("No audio samples in WAV data")
        }
        var floats = [Float](repeating: 0, count: sampleCount)
        pcmData.withUnsafeBytes { rawBuffer in
            let int16Buffer = rawBuffer.bindMemory(to: Int16.self)
            for i in 0..<sampleCount {
                floats[i] = Float(int16Buffer[i]) / Float(Int16.max)
            }
        }
        return floats
    }
}
