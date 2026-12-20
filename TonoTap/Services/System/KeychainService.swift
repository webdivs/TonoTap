import Foundation
import Security

enum KeychainService {
    private static let service = "com.webdivs.TonoTap"

    // MARK: - Per-provider API

    /// True under XCTest (any build configuration) and in the debug-only
    /// read-only and no-Keychain modes. Reads then find nothing and writes do
    /// nothing, so tests and visual checks never touch the real Keychain.
    private static var isDisabled: Bool {
        if AppPaths.isRunningTests { return true }
        #if DEBUG
            if DebugFlags.noKeychain { return true }
        #endif
        return false
    }

    static func getAPIKey(for account: String) -> String? {
        if isDisabled { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data,
            let str = String(data: data, encoding: .utf8)
        else { return nil }
        let key = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }

    @discardableResult
    static func setAPIKey(_ key: String, for account: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isDisabled, !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return false }

        let searchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if SecItemUpdate(searchQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess {
            return true
        }
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
        ]
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    static func deleteAPIKey(for account: String) -> Bool {
        if isDisabled { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    // MARK: - Legacy wrappers (Groq key is stored under "api_key")

    static func getAPIKey() -> String? { getAPIKey(for: "api_key") }
    @discardableResult static func setAPIKey(_ key: String) -> Bool { setAPIKey(key, for: "api_key") }
    @discardableResult static func deleteAPIKey() -> Bool { deleteAPIKey(for: "api_key") }
}
