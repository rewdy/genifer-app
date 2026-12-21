import Foundation
import Security

/// Abstraction for credential storage so tests can substitute an in-memory store.
public protocol SecretStore: Sendable {
    func loadSecret() -> String?
    func saveSecret(_ value: String) throws
    func deleteSecret() throws
}

public extension SecretStore {
    var hasSecret: Bool {
        guard let value = loadSecret() else { return false }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Stores a provider credential in the standard macOS file-based Keychain
/// (compatible with unsigned and Developer-ID GitHub Release builds).
public struct KeychainStore: SecretStore, Sendable {
    public let service: String
    public let account: String

    public init(service: String = "com.genifer.app", account: String = "openrouter-api-key") {
        self.service = service
        self.account = account
    }

    public static func huggingFace(service: String = "com.genifer.app") -> KeychainStore {
        KeychainStore(service: service, account: "huggingface-read-token")
    }

    public func loadSecret() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func saveSecret(_ value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8) else {
            throw GenerationError(.invalidInput, "API key must be valid UTF-8.")
        }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let existingStatus = SecItemCopyMatching(baseQuery as CFDictionary, nil)
        let status: OSStatus
        if existingStatus == errSecSuccess {
            let attributes: [String: Any] = [kSecValueData as String: data]
            status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        } else {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            status = SecItemAdd(addQuery as CFDictionary, nil)
        }

        guard status == errSecSuccess else {
            throw GenerationError(.other, "Keychain save failed (status \(status)).")
        }
    }

    public func deleteSecret() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw GenerationError(.other, "Keychain delete failed (status \(status)).")
        }
    }
}
