import Foundation
import Security

/// 使用 macOS Keychain 安全保存多模型 AI API Key，避免明文落盘。
enum KeychainStore {
    private static let service = "com.questiontools.app"
    private static let legacyApiKeyAccount = "ai_api_key"

    private static func accountName(forProfileId profileId: String) -> String {
        let trimmed = profileId.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "default" {
            return legacyApiKeyAccount
        }
        return "ai_api_key_\(trimmed)"
    }

    static func loadApiKey(forProfileId profileId: String = "default") -> String {
        let primaryAccount = accountName(forProfileId: profileId)
        let found = loadValue(forAccount: primaryAccount)
        if !found.isEmpty {
            return found
        }
        if primaryAccount != legacyApiKeyAccount && profileId == "default" {
            return loadValue(forAccount: legacyApiKeyAccount)
        }
        return ""
    }

    @discardableResult
    static func saveApiKey(_ key: String, forProfileId profileId: String = "default") -> Bool {
        let account = accountName(forProfileId: profileId)
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return deleteApiKey(forProfileId: profileId)
        }

        guard let data = trimmed.data(using: .utf8) else { return false }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }

        return false
    }

    @discardableResult
    static func deleteApiKey(forProfileId profileId: String = "default") -> Bool {
        let account = accountName(forProfileId: profileId)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    private static func loadValue(forAccount account: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8)
        else {
            return ""
        }
        return value
    }
}
