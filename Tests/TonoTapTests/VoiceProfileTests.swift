import XCTest

@testable import TonoTap

final class VoiceProfileTests: XCTestCase {
    func testDecodesCamelCaseVoiceProfile() throws {
        let data = Data(
            """
            {
              "age": [{ "label": "adult", "confidence": 0.8 }],
              "accent": [{ "label": "en-US", "confidence": 0.7 }],
              "emotion": [{ "label": "calm", "confidence": 0.9 }],
              "vocalStyle": [{ "label": "normal", "confidence": 0.95 }],
              "pitch": [{ "label": "medium", "confidence": 0.85 }]
            }
            """.utf8)

        let profile = try JSONDecoder().decode(VoiceProfile.self, from: data)

        XCTAssertEqual(profile.age.first?.label, "adult")
        XCTAssertEqual(profile.accent.first?.label, "en-US")
        XCTAssertEqual(profile.emotion.first?.label, "calm")
        XCTAssertEqual(profile.vocalStyle.first?.label, "normal")
        XCTAssertEqual(profile.pitch.first?.label, "medium")
        XCTAssertFalse(profile.isEmpty)
    }

    func testDecodesSnakeCaseVocalStyle() throws {
        let data = Data(
            """
            {
              "vocal_style": [{ "label": "whispering", "confidence": 0.97 }]
            }
            """.utf8)

        let profile = try JSONDecoder().decode(VoiceProfile.self, from: data)

        XCTAssertEqual(profile.vocalStyle.first?.label, "whispering")
    }

    func testDecodesSingleObjectLabels() throws {
        let data = Data(
            """
            {
              "age": { "label": "adult", "confidence": 0.8 },
              "pitch": { "label": "medium", "confidence": 0.85 }
            }
            """.utf8)

        let profile = try JSONDecoder().decode(VoiceProfile.self, from: data)

        XCTAssertEqual(profile.age.count, 1)
        XCTAssertEqual(profile.age.first?.label, "adult")
        XCTAssertEqual(profile.pitch.count, 1)
        XCTAssertEqual(profile.pitch.first?.label, "medium")
    }
}
