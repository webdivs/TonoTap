import XCTest

@testable import TonoTap

final class GeminiLiveTranscriberTests: XCTestCase {
    func testParsesSetupInterimAndFinalWithoutTreatingInterimAsFinal() throws {
        let setup = try GeminiLiveSession.parseServerMessage(Data(#"{"setupComplete":{}}"#.utf8))
        XCTAssertTrue(setup.setupComplete)
        XCTAssertNil(setup.final)

        let interim = try GeminiLiveSession.parseServerMessage(Data(#"{"serverContent":{"interimInputTranscription":{"text":"draft"}}}"#.utf8))
        XCTAssertEqual(interim.interim, "draft")
        XCTAssertNil(interim.final)

        let final = try GeminiLiveSession.parseServerMessage(Data(#"{"serverContent":{"inputTranscription":{"text":"committed"}}}"#.utf8))
        XCTAssertEqual(final.final, "committed")
        XCTAssertNil(final.interim)
    }

    func testLiveModelIsOnlyTheActiveMicrophoneModel() {
        var settings = AppSettings()
        settings.activeProviderID = "google-gemini"
        settings.gemini.microphoneModel = .live
        XCTAssertEqual(settings.activeModel, GeminiLiveSession.modelID)
        XCTAssertEqual(settings.model(forProvider: "google-gemini"), "gemini-transcribe-1")
    }

    func testFallbackOnlyForRecoverableLiveTransportFailures() {
        XCTAssertTrue(DictationPipeline.canFallbackFromLive(TranscriptionError.networkError("timed out")))
        XCTAssertTrue(DictationPipeline.canFallbackFromLive(TranscriptionError.serverError(statusCode: 503, message: "unavailable")))
        XCTAssertFalse(DictationPipeline.canFallbackFromLive(TranscriptionError.missingAPIKey))
        XCTAssertFalse(DictationPipeline.canFallbackFromLive(TranscriptionError.invalidResponse("bad setup")))
        XCTAssertFalse(DictationPipeline.canFallbackFromLive(CancellationError()))
    }

    func testCompletionAggregatesMultipleFinalsWithWhitespace() {
        var state = GeminiLiveCompletionState()
        let now = Date(timeIntervalSince1970: 100)
        state.markActivityEndSent()
        state.appendFinal("مرحبا", at: now)
        state.appendFinal("بالعالم", at: now)
        state.markTurnComplete()
        XCTAssertEqual(state.completedText(now: now, settleAfter: 0.35), "مرحبا بالعالم")
    }

    func testCompletionDoesNotReleaseBeforeActivityEndAndCompletion() {
        var state = GeminiLiveCompletionState()
        let now = Date(timeIntervalSince1970: 100)
        state.appendFinal("first", at: now)
        state.markTurnComplete()
        XCTAssertNil(state.completedText(now: now, settleAfter: 0.35), "A final before manual VAD end is not complete")

        state.markActivityEndSent()
        // A second final may still arrive before the server declares the turn complete.
        var settleState = GeminiLiveCompletionState()
        settleState.markActivityEndSent(at: now)
        settleState.appendFinal("first", at: now)
        XCTAssertNil(settleState.completedText(now: now, settleAfter: 0.35))
        settleState.appendFinal("second", at: now.addingTimeInterval(0.1))
        XCTAssertNil(settleState.completedText(now: now.addingTimeInterval(0.2), settleAfter: 0.35))
        XCTAssertEqual(settleState.completedText(now: now.addingTimeInterval(0.46), settleAfter: 0.35), "first second")
    }

    func testOldFinalStillSettlesAfterActivityEndBeforeRelease() {
        var state = GeminiLiveCompletionState()
        let oldFinal = Date(timeIntervalSince1970: 100)
        let activityEnd = oldFinal.addingTimeInterval(2)
        state.appendFinal("first", at: oldFinal)
        state.markActivityEndSent(at: activityEnd)

        XCTAssertNil(state.completedText(now: activityEnd, settleAfter: 0.35))
        XCTAssertNil(state.completedText(now: activityEnd.addingTimeInterval(0.34), settleAfter: 0.35))
        XCTAssertEqual(state.completedText(now: activityEnd.addingTimeInterval(0.35), settleAfter: 0.35), "first")
    }

    func testProductionSettleWaitsForLateCodeSwitchCorrection() {
        var state = GeminiLiveCompletionState()
        let activityEnd = Date(timeIntervalSince1970: 100)
        let correctedFinal = activityEnd.addingTimeInterval(0.55)
        state.markActivityEndSent(at: activityEnd)
        state.appendFinal("ممكن نشغل المشروع", at: activityEnd.addingTimeInterval(0.1))

        XCTAssertNil(
            state.completedText(
                now: activityEnd.addingTimeInterval(0.5),
                settleAfter: GeminiLiveSession.completionSettleSeconds
            ),
            "The production fallback must not commit before Google's late code-switch correction can arrive"
        )

        state.appendFinal("في WorkTree", at: correctedFinal)
        XCTAssertNil(
            state.completedText(
                now: correctedFinal.addingTimeInterval(GeminiLiveSession.completionSettleSeconds - 0.01),
                settleAfter: GeminiLiveSession.completionSettleSeconds
            )
        )
        XCTAssertEqual(
            state.completedText(
                now: correctedFinal.addingTimeInterval(GeminiLiveSession.completionSettleSeconds),
                settleAfter: GeminiLiveSession.completionSettleSeconds
            ),
            "ممكن نشغل المشروع في WorkTree"
        )
    }

    func testArabicEnglishSelectionExpandsToTwoLanguageCodes() {
        XCTAssertEqual(
            GeminiLocaleCatalog.languageCodes(for: GeminiLocaleCatalog.arabicEnglish),
            ["ar-EG", "en-US"]
        )
        XCTAssertTrue(GeminiLocaleCatalog.selectableLocales.contains(GeminiLocaleCatalog.arabicEnglish))
        var settings = GeminiProviderSettings()
        settings.language = GeminiLocaleCatalog.arabicEnglish
        XCTAssertEqual(settings.validate(), .ok)
    }

    func testParsesServerTurnComplete() throws {
        let response = try GeminiLiveSession.parseServerMessage(Data(#"{"serverContent":{"turnComplete":true}}"#.utf8))
        XCTAssertTrue(response.turnComplete)
    }

    func testTimeoutCancelsTransportWithoutStartingNetwork() async {
        let session = GeminiLiveSession(apiKey: "test", settings: GeminiProviderSettings(), language: "auto") { _ in }
        do {
            _ = try await session.finishAndWait(timeout: 0)
            XCTFail("Expected timeout")
        } catch {
            XCTAssertTrue(session.isCancelledForTesting)
        }
    }
}
