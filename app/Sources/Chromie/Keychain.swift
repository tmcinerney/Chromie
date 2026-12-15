import Foundation
import Security
import os

/// API keys live in the login keychain, not in UserDefaults/plists.
/// Reads are cached in-memory so SwiftUI renders never block on `securityd` IPC.
enum Keychain {
    private static let service = "sh.trav.chromie"
    private static let cache = OSAllocatedUnfairLock(initialState: [String: String?]())

    static func string(for account: String) -> String? {
        if let hit = cache.withLock({ $0[account] }) {
            return hit
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let value: String?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data {
            value = String(data: data, encoding: .utf8)
        } else {
            value = nil
        }
        cache.withLock { $0[account] = value }
        return value
    }

    @discardableResult
    static func set(_ value: String, for account: String) -> Bool {
        if value.isEmpty {
            return remove(account)
        }
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            cache.withLock { $0[account] = value }
            return true
        }
        if updateStatus == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let ok = SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
            if ok { cache.withLock { $0[account] = value } }
            return ok
        }
        return false
    }
    @discardableResult
    static func remove(_ account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        cache.withLock { $0[account] = nil as String? }
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
