import XCTest

@testable import TonoTap

final class SpeakerTurnsTests: XCTestCase {
    private func response(_ annotations: [[String: Any]]) -> [String: Any] {
        ["steps": [["type": "model_output", "content": [["type": "text", "text": "x", "annotations": annotations]]]]]
    }

    /// Word-level output (timestamps on): consecutive words of one speaker join into one turn.
    func testWordLevelAnnotationsMergeIntoTurns() {
        let json = response([
            ["type": "word_info", "text": "مرحبا", "speaker": "spk_1", "start_offset": "0s", "end_offset": "0.4s"],
            ["type": "word_info", "text": "بك", "speaker": "spk_1", "start_offset": "0.4s", "end_offset": "0.6s"],
            ["type": "word_info", "text": "أهلا", "speaker": "spk_2", "start_offset": "0.8s", "end_offset": "1.1s"],
            ["type": "word_info", "text": "تمام", "speaker": "spk_1", "start_offset": "1.3s", "end_offset": "1.6s"],
        ])
        let turns = GeminiTranscriber.parseSpeakerTurns(from: json)
        XCTAssertEqual(
            turns,
            [
                SpeakerTurn(speaker: "spk_1", text: "مرحبا بك"),
                SpeakerTurn(speaker: "spk_2", text: "أهلا"),
                SpeakerTurn(speaker: "spk_1", text: "تمام"),
            ])
    }

    /// Segment-level output (no timestamps): each annotation is a whole segment.
    func testSegmentLevelAnnotationsKeepTheirText() {
        let json = response([
            ["type": "word_info", "text": "First segment.", "speaker": "spk:0"],
            ["type": "word_info", "text": "Second segment.", "speaker": "spk:1"],
        ])
        XCTAssertEqual(GeminiTranscriber.parseSpeakerTurns(from: json)?.map(\.speaker), ["spk:0", "spk:1"])
    }

    func testNoSpeakerFieldMeansNoTurns() {
        let json = response([["type": "word_info", "text": "hi", "start_offset": "0s", "end_offset": "1s"]])
        XCTAssertNil(GeminiTranscriber.parseSpeakerTurns(from: json))
    }

    func testSpeakersAreNumberedByFirstAppearance() {
        let turns = [
            SpeakerTurn(speaker: "b", text: "1"), SpeakerTurn(speaker: "a", text: "2"),
            SpeakerTurn(speaker: "b", text: "3"),
        ]
        XCTAssertEqual(SpeakerTurns.orderedSpeakers(in: turns), ["b", "a"])
        let text = SpeakerTurns.labeledText(turns) { $0 == "b" ? "Sara" : "Omar" }
        XCTAssertEqual(text, "Sara: 1\n\nOmar: 2\n\nSara: 3")
    }

    /// History saved before this build has no speaker turns and must still load.
    func testOldAttemptDecodesWithoutSpeakerTurns() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","providerID":"groq","modelName":"m","languageCode":"ar","applyTextProcessing":false,"status":"success","createdAt":0}"#
        let attempt = try JSONDecoder().decode(TranscriptionAttempt.self, from: Data(json.utf8))
        XCTAssertNil(attempt.speakerTurns)
        let roundTrip = try JSONDecoder().decode(
            TranscriptionAttempt.self,
            from: JSONEncoder().encode(
                TranscriptionAttempt(
                    providerID: "google-gemini", modelName: "m", languageCode: "ar",
                    applyTextProcessing: false, rawText: "x", processedText: nil, authoritativeText: "x",
                    status: .success, failureReason: nil, durationMs: 1,
                    speakerTurns: [SpeakerTurn(speaker: "spk_1", text: "x")])))
        XCTAssertEqual(roundTrip.speakerTurns, [SpeakerTurn(speaker: "spk_1", text: "x")])
    }
}
