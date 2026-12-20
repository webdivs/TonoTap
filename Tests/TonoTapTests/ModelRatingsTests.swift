import XCTest

@testable import TonoTap

final class ModelRatingsTests: XCTestCase {
    /// A model added without a price/quality entry would show blanks in
    /// the Compare models list.
    @MainActor
    func testEveryModelInTheAppHasARating() {
        for descriptor in ProviderRegistry.shared.all {
            let models =
                descriptor.id == "google-gemini"
                ? [GeminiMicrophoneModel.recordedModelID] : descriptor.availableModels
            for model in models {
                XCTAssertNotNil(ModelRatings.rating(provider: descriptor.id, model: model), "\(descriptor.id) \(model)")
            }
        }
    }

    func testQualityIsInRange() {
        for (key, rating) in ModelRatings.table {
            XCTAssertTrue((0...5).contains(rating.quality), key)
            if let cost = rating.costPerHour { XCTAssertGreaterThanOrEqual(cost, 0, key) }
        }
    }

    func testCostText() {
        L10n.lang = "en"
        XCTAssertEqual(ModelRatings.costText(0.27), "$0.27 / hour · $0.0045 / min")
        XCTAssertEqual(ModelRatings.costText(0.012), "$0.012 / hour · $0.0002 / min")
        XCTAssertEqual(ModelRatings.costText(0), "Free")
        XCTAssertEqual(ModelRatings.costText(nil), "Price not published")
    }
}
