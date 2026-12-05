import Foundation
import ScrobblerCore
import Security

/// Shares the Python agent's Keychain item, so the saved token carries over.
enum Keychain {
    static let service = "io.github.nge.listenbrainz-scrobbler"
    static let account = "listenbrainz"

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func load() throws -> String? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
            let token = String(data: data, encoding: .utf8)
        else {
            throw ScrobblerError("Cannot read the token from the Keychain (\(status))")
        }
        return token
    }

    static func save(_ token: String) throws {
        let data = Data(token.utf8)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw ScrobblerError("Cannot save the token to the Keychain (\(status))")
        }
    }
}
