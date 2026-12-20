import Foundation

enum TransientErrorClassifier {

    static func isTransient(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            return isTransientURLError(urlError)
        }
        if let transcriptionError = error as? TranscriptionError {
            switch transcriptionError {
            case .serverError(let code, _):
                if code == 408 || code == 429 { return true }
                if (500...599).contains(code) { return true }
                if code == 400 || code == 401 { return false }
                return false
            case .networkError(let message):
                return isTransientMessage(message)
            case .missingAPIKey:
                return false
            case .invalidResponse(let message):
                if isTransientMessage(message) { return true }
                return false
            }
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            if isTransientNSErrorCode(nsError.code) { return true }
            return isTransientMessage(nsError.localizedDescription)
        }
        if nsError.domain == NSCocoaErrorDomain {
            if nsError.code == NSFileReadNoSuchFileError || nsError.code == NSFileNoSuchFileError {
                return false
            }
        }
        if nsError.domain == "AudioAssetStore" {
            if nsError.code == 404 { return false }
            if nsError.code == 400 { return false }
        }
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        if isTransientMessage(message) { return true }
        if isPermanentMessage(message) { return false }
        return false
    }

    static func isPermanent(_ error: Error) -> Bool {
        !isTransient(error)
    }

    static func failureReason(for error: Error) -> String {
        if let e = error as? LocalizedError, let desc = e.errorDescription, !desc.isEmpty {
            return desc
        }
        let desc = error.localizedDescription
        if !desc.isEmpty { return desc }
        return String(describing: error)
    }

    private static func isTransientURLError(_ error: URLError) -> Bool {
        switch error.code {
        case .notConnectedToInternet,
            .networkConnectionLost,
            .cannotFindHost,
            .cannotConnectToHost,
            .dnsLookupFailed,
            .timedOut:
            return true
        default:
            if let code = statusCodeFromMessage(error.localizedDescription), isTransientStatusCode(code) { return true }
            return isTransientMessage(error.localizedDescription)
        }
    }

    private static func isTransientNSErrorCode(_ code: Int) -> Bool {
        switch code {
        case NSURLErrorNotConnectedToInternet,
            NSURLErrorNetworkConnectionLost,
            NSURLErrorCannotFindHost,
            NSURLErrorCannotConnectToHost,
            NSURLErrorDNSLookupFailed,
            NSURLErrorTimedOut:
            return true
        default:
            return false
        }
    }

    private static func isTransientStatusCode(_ code: Int) -> Bool {
        if code == 408 || code == 429 { return true }
        if (500...599).contains(code) { return true }
        return false
    }

    private static func isPermanentStatusCode(_ code: Int) -> Bool {
        if code == 400 || code == 401 { return true }
        return false
    }

    static func statusCodeFromMessage(_ message: String) -> Int? {
        let lower = message.lowercased()
        let patterns = [
            #"statuscode\s*[:=]\s*(\d{3})"#,
            #"http\s+(\d{3})"#,
            #"api\s+error\s*\(\s*(\d{3})\s*\)"#,
            #"server\s+error\s*\(\s*(\d{3})\s*\)"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            let ns = lower as NSString
            let matches = regex.matches(in: lower, options: [], range: NSRange(location: 0, length: ns.length))
            for m in matches {
                if m.numberOfRanges >= 2 {
                    let r = m.range(at: 1)
                    if r.location != NSNotFound, let sub = ns.substring(with: r) as String?, let code = Int(sub) {
                        if (400...599).contains(code) { return code }
                    }
                }
            }
        }
        return nil
    }

    private static func isTransientMessage(_ message: String) -> Bool {
        if let code = statusCodeFromMessage(message), isTransientStatusCode(code) { return true }
        let lower = message.lowercased()
        if lower.contains("offline") { return true }
        if lower.contains("no route") { return true }
        if lower.contains("not connected") { return true }
        if lower.contains("network connection lost") { return true }
        if lower.contains("cannot find host") { return true }
        if lower.contains("cannot connect") { return true }
        if lower.contains("dns") { return true }
        if lower.contains("timed out") { return true }
        if lower.contains("timeout") { return true }
        if lower.contains("timedout") { return true }
        if lower.contains("nsurlerrordomain") {
            if lower.contains("-1009") { return true }
            if lower.contains("-1005") { return true }
            if lower.contains("-1003") { return true }
            if lower.contains("-1004") { return true }
            if lower.contains("-1006") { return true }
            if lower.contains("-1001") { return true }
        }
        if lower.contains("code=-1009") { return true }
        if lower.contains("code=-1005") { return true }
        if lower.contains("code=-1001") { return true }
        return false
    }

    private static func isPermanentMessage(_ message: String) -> Bool {
        let lower = message.lowercased()
        if lower.contains("unauthorized") { return true }
        if lower.contains("invalid api key") { return true }
        if lower.contains("unsupported") { return true }
        if lower.contains("corrupt") { return true }
        if lower.contains("incompatible") { return true }
        if lower.contains("missing") { return true }
        if lower.contains("expired") { return true }
        if lower.contains("not found") { return true }
        if lower.contains("audio unavailable") { return true }
        if lower.contains("400") { return true }
        if lower.contains("401") { return true }
        return false
    }
}
