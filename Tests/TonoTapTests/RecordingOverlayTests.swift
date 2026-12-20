import SwiftUI
import XCTest

@testable import TonoTap

final class RecordingOverlayTests: XCTestCase {
    func testTranscriptDirectionUsesFirstStrongArabicCharacter() {
        XCTAssertEqual(
            OverlayTranscriptLayout.direction(for: "ممكن نشغّل Docker محليًا"),
            .rightToLeft
        )
    }

    func testTranscriptDirectionUsesFirstStrongEnglishCharacter() {
        XCTAssertEqual(
            OverlayTranscriptLayout.direction(for: "Docker يعمل داخل المشروع"),
            .leftToRight
        )
    }

    @MainActor
    func testWaveformStateIsBoundedAndResettable() {
        let model = RecordingWaveformViewModel()

        for index in 0..<30 {
            model.updateAudioLevel(2, at: Double(index))
        }

        XCTAssertLessThanOrEqual(model.audioLevel, 1)
        XCTAssertEqual(model.levelHistory.count, 12)

        model.updateAudioLevel(.nan, at: 31)
        XCTAssertEqual(model.levelHistory.count, 12)

        model.reset()
        XCTAssertEqual(model.audioLevel, 0)
        XCTAssertTrue(model.levelHistory.isEmpty)
    }
}
