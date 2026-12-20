import Foundation

/// Contract for audio delivered to every `TranscriptionProvider`:
/// all imported and microphone audio is normalized to signed little-endian
/// PCM WAV, 16 kHz, mono, 16-bit, canonical 44-byte header (see
/// `AudioNormalizer`), so providers do not need per-format branching or
/// chunking. Duration limits remain provider-specific via `maxDurationSeconds`.
struct ProviderCapabilities: Sendable, Equatable {
    let maxDurationSeconds: TimeInterval?
    let requiresNetwork: Bool
    let supportedLanguages: [String]
    let availableModels: [String]
    let providerOptions: [String]
    let supportsTimestamps: Bool
    let supportsDiarization: Bool
    let supportsSubtitleExport: Bool

    func isDurationCompatible(_ seconds: TimeInterval) -> Bool {
        guard let max = maxDurationSeconds else { return true }
        return seconds <= max
    }

    func explanationForIncompatibleDuration(fileSeconds: TimeInterval) -> String {
        if let max = maxDurationSeconds {
            let maxInt = Int(max)
            let fileInt = Int(fileSeconds.rounded())
            return "This provider supports up to \(maxInt)s; file is \(fileInt)s. This provider is disabled: choose a shorter recording or another provider."
        }
        return "Duration \(fileSeconds)s exceeds provider limit."
    }
}

enum ValidationResult: Sendable, Equatable {
    case ok
    case incompatible(reason: String)
}
