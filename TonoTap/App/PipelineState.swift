import Foundation

// MARK: - PipelineState

enum PipelineState: Sendable {
    case idle
    case recording
    case processing
    case error(String)

    /// True while a recording is being captured or transcribed.
    var isBusy: Bool {
        switch self {
        case .recording, .processing: true
        case .idle, .error: false
        }
    }

    var isError: Bool {
        if case .error = self { return true }
        return false
    }
}
