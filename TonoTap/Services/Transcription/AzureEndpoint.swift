import Foundation

/// Checks on the Azure endpoint a user types in. The API key and the audio are
/// sent to this host, so the UI warns when it is not an Azure service domain.
enum AzureEndpoint {
    /// Host suffixes of the Azure OpenAI, Azure AI Foundry and Azure Speech
    /// services (public cloud, US Government, China). The list is narrow on
    /// purpose: a broad suffix such as `.azure.com` also covers hostnames that
    /// any Azure customer can register (`*.cloudapp.azure.com`), and a gateway
    /// such as `*.azure-api.net` is run by its owner.
    private static let serviceSuffixes = [
        ".openai.azure.com", ".cognitiveservices.azure.com", ".services.ai.azure.com", ".api.cognitive.microsoft.com",
        ".openai.azure.us", ".cognitiveservices.azure.us", ".services.ai.azure.us", ".api.cognitive.microsoft.us",
        ".openai.azure.cn", ".cognitiveservices.azure.cn", ".api.cognitive.azure.cn",
    ]

    /// True when the endpoint is an `https` URL on one of the Azure service
    /// domains above, with no user name or password in front of the host.
    static func isMicrosoftHost(_ endpoint: String) -> Bool {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
            components.scheme?.lowercased() == "https",
            components.user == nil, components.password == nil,
            let host = components.host?.lowercased()
        else { return false }
        return serviceSuffixes.contains { host.hasSuffix($0) && host.count > $0.count }
    }

    /// True when the user typed something that is not an Azure service host.
    static func needsWarning(_ endpoint: String) -> Bool {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !isMicrosoftHost(trimmed)
    }
}
