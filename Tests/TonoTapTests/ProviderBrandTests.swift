import XCTest

@testable import TonoTap

final class ProviderBrandTests: XCTestCase {
    /// Every cloud provider shows its real logo; a mark CoreSVG cannot read
    /// would silently fall back to the symbol tile.
    @MainActor
    func testEveryCloudProviderHasADecodableMark() {
        for descriptor in ProviderRegistry.shared.all where descriptor.id != "local-whisper" {
            let image = ProviderBrand.image(for: descriptor.id)
            XCTAssertNotNil(image, "No brand mark for \(descriptor.id)")
            XCTAssertGreaterThan(image?.size.width ?? 0, 0, "Empty mark for \(descriptor.id)")
        }
        XCTAssertNil(ProviderBrand.image(for: "local-whisper"))
    }
}
