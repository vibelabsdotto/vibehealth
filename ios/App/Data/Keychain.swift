import Foundation
import Security

/// Small secrets that stay on this iPhone.
enum Keychain {
    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "to.vibelabs.vibehealth",
         kSecAttrAccount as String: name]
    }

    static func read(_ name: String) -> String? {
        var request = query(name)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess else { return nil }
        return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func write(_ value: String, _ name: String) {
        remove(name)
        var item = query(name)
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func remove(_ name: String) { SecItemDelete(query(name) as CFDictionary) }
}
