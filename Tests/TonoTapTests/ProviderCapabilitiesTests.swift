import XCTest

@testable import TonoTap

@MainActor
final class ProviderCapabilitiesTests: XCTestCase {

    func test_googleSpeechRejects61s() {
        let descriptor = ProviderRegistry.shared.descriptor(for: "google")
        let result = descriptor.validate(requestSeconds: 61, options: [:])
        switch result {
        case .incompatible(let reason):
            XCTAssertTrue(reason.contains("60"), "Reason must contain max 60, got: \(reason)")
            XCTAssertTrue(reason.contains("61"), "Reason must contain file duration 61, got: \(reason)")
        case .ok:
            XCTFail("google with 61s should be incompatible")
        }
        XCTAssertFalse(descriptor.capabilities.isDurationCompatible(61))
        XCTAssertTrue(descriptor.capabilities.isDurationCompatible(60))
        XCTAssertEqual(descriptor.capabilities.maxDurationSeconds, 60)
    }

    func test_geminiAcceptsLongDuration() {
        let descriptor = ProviderRegistry.shared.descriptor(for: "google-gemini")
        let result = descriptor.validate(requestSeconds: 600, options: [:])
        switch result {
        case .ok:
            break
        case .incompatible(let reason):
            XCTFail("google-gemini with 600s should be ok, got incompatible: \(reason)")
        }
        XCTAssertTrue(descriptor.capabilities.isDurationCompatible(600))
        XCTAssertNil(descriptor.capabilities.maxDurationSeconds)
    }

    func test_offlineProviderRequiresNetworkFalse() {
        let descriptor = ProviderRegistry.shared.descriptor(for: "local-whisper")
        XCTAssertFalse(descriptor.capabilities.requiresNetwork)
        XCTAssertEqual(descriptor.capabilities.requiresNetwork, false)
        XCTAssertFalse(descriptor.capabilities.requiresNetwork)
        let groq = ProviderRegistry.shared.descriptor(for: "groq")
        XCTAssertTrue(groq.capabilities.requiresNetwork)
    }

    func test_noSilentChunking() {
        let descriptor = ProviderRegistry.shared.descriptor(for: "google")
        let result = descriptor.validate(requestSeconds: 120, options: [:])
        guard case .incompatible(let reason) = result else {
            XCTFail("Expected incompatible for 120s google")
            return
        }
        let lower = reason.lowercased()
        XCTAssertFalse(lower.contains("chunk"), "Validation message must not suggest chunking, got: \(reason)")
        XCTAssertFalse(lower.contains("split"), "Validation message must not suggest splitting, got: \(reason)")
        XCTAssertTrue(lower.contains("disabled") || lower.contains("supports up to"), "Message should explain provider is disabled with explanation, got: \(reason)")
        XCTAssertFalse(reason.isEmpty)
    }

    func test_allProvidersHaveCapabilities() {
        let all = ProviderRegistry.shared.all
        XCTAssertGreaterThanOrEqual(all.count, 8, "Should have at least 8 providers including google-gemini")
        for descriptor in all {
            XCTAssertFalse(descriptor.displayName.isEmpty, "\(descriptor.id) displayName empty")
            XCTAssertFalse(descriptor.capabilities.supportedLanguages.isEmpty, "\(descriptor.id) supportedLanguages empty")
            XCTAssertFalse(descriptor.capabilities.availableModels.isEmpty, "\(descriptor.id) availableModels empty")
            XCTAssertEqual(descriptor.availableModels, descriptor.capabilities.availableModels, "\(descriptor.id) availableModels mismatch between descriptor and capabilities")
            XCTAssertEqual(descriptor.capabilities.requiresNetwork, descriptor.id != "local-whisper", "\(descriptor.id) requiresNetwork mismatch")
        }
        let ids = Set(all.map(\.id))
        XCTAssertTrue(ids.contains("google"))
        XCTAssertTrue(ids.contains("google-gemini"))
        XCTAssertTrue(ids.contains("local-whisper"))
        XCTAssertTrue(ids.contains("groq"))
        XCTAssertTrue(ids.contains("elevenlabs"))
        XCTAssertTrue(ids.contains("openai"))
        XCTAssertTrue(ids.contains("cohere"))
        XCTAssertTrue(ids.contains("inworld"))
    }

    func test_googleSpeechAccepts60s() {
        let descriptor = ProviderRegistry.shared.descriptor(for: "google")
        let result = descriptor.validate(requestSeconds: 60, options: [:])
        guard case .ok = result else {
            XCTFail("google with exactly 60s should be ok")
            return
        }
    }

    func test_capabilitiesNotDuplicatedOnTranscriptionProvider() {
        let provider = GroqTranscriber(apiKey: "test")
        XCTAssertTrue(provider.requiresNetwork)
        XCTAssertFalse(provider.providerID.isEmpty)
    }

    func test_conservativeNilLimitsForUnboundedProviders() {
        for id in ["groq", "elevenlabs", "openai", "cohere", "openrouter", "azure-openai", "azure-speech", "inworld", "local-whisper", "google-gemini"] {
            let d = ProviderRegistry.shared.descriptor(for: id)
            XCTAssertNil(d.capabilities.maxDurationSeconds, "\(id) should have nil maxDurationSeconds (conservative, no documented finite limit)")
            XCTAssertTrue(d.capabilities.isDurationCompatible(3600), "\(id) should accept long durations")
        }
    }
}
