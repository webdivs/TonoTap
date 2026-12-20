import XCTest

@testable import TonoTap

final class TransientErrorClassifierTests: XCTestCase {

    func test_offlineIsTransient() {
        let err = TranscriptionError.networkError("offline, no route to host")
        XCTAssertTrue(TransientErrorClassifier.isTransient(err))
        XCTAssertFalse(TransientErrorClassifier.isPermanent(err))
        let urlErr = URLError(.notConnectedToInternet)
        XCTAssertTrue(TransientErrorClassifier.isTransient(urlErr))
        let nsErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet, userInfo: [NSLocalizedDescriptionKey: "Not connected"])
        XCTAssertTrue(TransientErrorClassifier.isTransient(nsErr))
    }

    func test_timeoutIsTransient() {
        let err1 = TranscriptionError.networkError("request timed out")
        XCTAssertTrue(TransientErrorClassifier.isTransient(err1))
        let err2 = URLError(.timedOut)
        XCTAssertTrue(TransientErrorClassifier.isTransient(err2))
        let err3 = TranscriptionError.serverError(statusCode: 408, message: "timeout")
        XCTAssertTrue(TransientErrorClassifier.isTransient(err3))
        let nsErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: nil)
        XCTAssertTrue(TransientErrorClassifier.isTransient(nsErr))
    }

    func test_408IsTransient() {
        let err = TranscriptionError.serverError(statusCode: 408, message: "Request Timeout")
        XCTAssertTrue(TransientErrorClassifier.isTransient(err))
        XCTAssertFalse(TransientErrorClassifier.isPermanent(err))
    }

    func test_429IsTransient() {
        let err = TranscriptionError.serverError(statusCode: 429, message: "Too Many Requests")
        XCTAssertTrue(TransientErrorClassifier.isTransient(err))
    }

    func test_5xxAreTransient() {
        for code in [500, 502, 503, 504, 599] {
            let err = TranscriptionError.serverError(statusCode: code, message: "server error")
            XCTAssertTrue(TransientErrorClassifier.isTransient(err), "code \(code) should be transient")
        }
    }

    func test_400IsPermanent() {
        let err = TranscriptionError.serverError(statusCode: 400, message: "bad request")
        XCTAssertFalse(TransientErrorClassifier.isTransient(err))
        XCTAssertTrue(TransientErrorClassifier.isPermanent(err))
    }

    func test_401IsPermanent() {
        let err = TranscriptionError.serverError(statusCode: 401, message: "invalid api key")
        XCTAssertFalse(TransientErrorClassifier.isTransient(err))
        XCTAssertTrue(TransientErrorClassifier.isPermanent(err))
        let missing = TranscriptionError.missingAPIKey
        XCTAssertFalse(TransientErrorClassifier.isTransient(missing))
    }

    func test_missingFileIsPermanent() {
        let asset = AudioAsset(id: UUID(), source: .microphone, internalFileName: "missing.wav", originalFileName: nil, durationSeconds: 1, byteSize: 0, createdAt: Date(), expiresAt: nil, isPendingProtected: false)
        let err = NSError(domain: "AudioAssetStore", code: 404, userInfo: [NSLocalizedDescriptionKey: "Audio file not found"])
        XCTAssertFalse(TransientErrorClassifier.isTransient(err))
        XCTAssertTrue(TransientErrorClassifier.isPermanent(err))
        let nsErr = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError, userInfo: nil)
        XCTAssertFalse(TransientErrorClassifier.isTransient(nsErr))
    }

    func test_unsupportedIsPermanent() {
        let err = TranscriptionError.invalidResponse("unsupported file format")
        XCTAssertFalse(TransientErrorClassifier.isTransient(err))
        XCTAssertTrue(TransientErrorClassifier.isPermanent(err))
        let corrupt = TranscriptionError.invalidResponse("corrupt audio")
        XCTAssertFalse(TransientErrorClassifier.isTransient(corrupt))
        let incompatible = TranscriptionError.invalidResponse("incompatible options")
        XCTAssertFalse(TransientErrorClassifier.isTransient(incompatible))
    }

    func test_failureReason() {
        let err = TranscriptionError.serverError(statusCode: 500, message: "boom")
        let reason = TransientErrorClassifier.failureReason(for: err)
        XCTAssertFalse(reason.isEmpty)
        XCTAssertTrue(reason.contains("500") || reason.contains("boom"))
    }

    func test_noRouteTimeoutVariants() {
        let err = NSError(domain: NSURLErrorDomain, code: -1009, userInfo: [NSLocalizedDescriptionKey: "The Internet connection appears to be offline."])
        XCTAssertTrue(TransientErrorClassifier.isTransient(err))
        let err2 = TranscriptionError.networkError("NSURLErrorDomain Code=-1001 timeout")
        XCTAssertTrue(TransientErrorClassifier.isTransient(err2))
    }

    func test_genericMessagesStatusCodeExtraction() {
        let api429 = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "API error (429). Check your key in Settings."])
        XCTAssertTrue(TransientErrorClassifier.isTransient(api429), "API error (429) must be transient via extraction")
        let server503 = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "Server error (503): boom"])
        XCTAssertTrue(TransientErrorClassifier.isTransient(server503))
        let http503 = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "HTTP 503 Service Unavailable"])
        XCTAssertTrue(TransientErrorClassifier.isTransient(http503))
        let statusEq = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "statusCode=503"])
        XCTAssertTrue(TransientErrorClassifier.isTransient(statusEq))
        let status408 = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "statusCode: 408 timeout"])
        XCTAssertTrue(TransientErrorClassifier.isTransient(status408))
        let api400 = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "API error (400). Check your key."])
        XCTAssertFalse(TransientErrorClassifier.isTransient(api400), "400 must remain permanent")
        XCTAssertTrue(TransientErrorClassifier.isPermanent(api400))
        let api401 = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "API error (401). Check your key."])
        XCTAssertFalse(TransientErrorClassifier.isTransient(api401))
        XCTAssertTrue(TransientErrorClassifier.isPermanent(api401))
        let trans429 = TranscriptionError.networkError("API error (429). Check your key.")
        XCTAssertTrue(TransientErrorClassifier.isTransient(trans429))
        let trans500 = TranscriptionError.invalidResponse("Server error (500)")
        XCTAssertTrue(TransientErrorClassifier.isTransient(trans500))
    }

    func test_secureConnectionAndUnknownRemainPermanent() {
        XCTAssertFalse(TransientErrorClassifier.isTransient(URLError(.secureConnectionFailed)))
        XCTAssertFalse(TransientErrorClassifier.isTransient(URLError(.dataNotAllowed)))
        XCTAssertFalse(TransientErrorClassifier.isTransient(URLError(.internationalRoamingOff)))
        XCTAssertFalse(TransientErrorClassifier.isTransient(URLError(.callIsActive)))
        let nsSecure = NSError(domain: NSURLErrorDomain, code: NSURLErrorSecureConnectionFailed, userInfo: nil)
        XCTAssertFalse(TransientErrorClassifier.isTransient(nsSecure))
        XCTAssertFalse(TransientErrorClassifier.isTransient(URLError(.cannotParseResponse)))
    }

    func test_statusCodeExtractionHelper() {
        XCTAssertEqual(TransientErrorClassifier.statusCodeFromMessage("API error (429)"), 429)
        XCTAssertEqual(TransientErrorClassifier.statusCodeFromMessage("Server error (503)"), 503)
        XCTAssertEqual(TransientErrorClassifier.statusCodeFromMessage("HTTP 503"), 503)
        XCTAssertEqual(TransientErrorClassifier.statusCodeFromMessage("statusCode=408"), 408)
        XCTAssertEqual(TransientErrorClassifier.statusCodeFromMessage("no code here"), nil)
        XCTAssertNil(TransientErrorClassifier.statusCodeFromMessage("Audio supports up to 500 seconds"))
        XCTAssertNil(TransientErrorClassifier.statusCodeFromMessage("Maximum file size is 500 MB"))
    }

    func test_falseHTTPStatusRegression() {
        let durationMsg = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "Audio supports up to 500 seconds"])
        XCTAssertFalse(TransientErrorClassifier.isTransient(durationMsg), "Generic 500 in duration context must not be transient")
        XCTAssertTrue(TransientErrorClassifier.isPermanent(durationMsg))
        let fileSizeMsg = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "Maximum file size is 500 MB"])
        XCTAssertFalse(TransientErrorClassifier.isTransient(fileSizeMsg))
        let parenthesized = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "Audio supports up to (500) seconds"])
        XCTAssertFalse(TransientErrorClassifier.isTransient(parenthesized), "Parenthesized 500 without API/server context must not be transient")
        XCTAssertNil(TransientErrorClassifier.statusCodeFromMessage("Audio supports up to (500) seconds"))
        let perm400 = NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "Duration 500 seconds exceeds limit"])
        XCTAssertFalse(TransientErrorClassifier.isTransient(perm400))
        // Required contextual forms remain transient
        XCTAssertTrue(TransientErrorClassifier.isTransient(NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "API error (429). Check"])))
        XCTAssertTrue(TransientErrorClassifier.isTransient(NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "Server error (503)"])))
        XCTAssertTrue(TransientErrorClassifier.isTransient(NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "HTTP 503 Service Unavailable"])))
        XCTAssertTrue(TransientErrorClassifier.isTransient(NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "statusCode=503"])))
        XCTAssertTrue(TransientErrorClassifier.isTransient(NSError(domain: "Transcription", code: 0, userInfo: [NSLocalizedDescriptionKey: "statusCode: 408"])))
        // Structured error still exact
        XCTAssertTrue(TransientErrorClassifier.isTransient(TranscriptionError.serverError(statusCode: 429, message: "x")))
        XCTAssertTrue(TransientErrorClassifier.isTransient(TranscriptionError.serverError(statusCode: 503, message: "x")))
        XCTAssertFalse(TransientErrorClassifier.isTransient(TranscriptionError.serverError(statusCode: 400, message: "x")))
    }
}
