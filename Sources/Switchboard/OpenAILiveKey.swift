import Foundation
import Security

enum OpenAILiveKey {
    private static let service = "com.switchboard.main.openai-live"

    private static var item: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "personal-openai-api-key",
        ]
    }

    static func load() throws -> String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = result as? Data, let key = String(data: data, encoding: .utf8),
            !key.isEmpty
        else { throw Failure.keychain }
        return key
    }

    static func save(_ key: String) throws {
        guard !key.isEmpty, key.utf8.count <= 512,
            key.utf8.allSatisfy({ $0 > 32 && $0 < 127 })
        else { throw Failure.invalid }
        let data = Data(key.utf8)
        let status = SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var entry = item
            entry[kSecValueData as String] = data
            entry[kSecAttrSynchronizable as String] = false
            try check(SecItemAdd(entry as CFDictionary, nil))
        } else {
            try check(status)
        }
    }

    static func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private static func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw Failure.keychain }
    }

    enum Failure: Error { case invalid, keychain }
}
