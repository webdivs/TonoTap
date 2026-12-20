import AppKit

enum DictationSound {
    case recordingStart
    case transcriptionSuccess
    case transcriptionError
}

final class SoundService: @unchecked Sendable {
    static let shared = SoundService()
    private init() {}

    func play(_ sound: DictationSound) {
        DispatchQueue.main.async {
            switch sound {
            case .recordingStart: NSSound(named: "Tink")?.play()
            case .transcriptionSuccess: NSSound(named: "Pop")?.play()
            case .transcriptionError: NSSound(named: "Basso")?.play()
            }
        }
    }
}
