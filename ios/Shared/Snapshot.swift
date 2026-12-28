import Foundation
import Security

/// The few numbers the widget shows. Lives in a keychain group shared by app and widget.
nonisolated struct Snapshot: Codable, Sendable, Equatable {
    var day: Date
    var score: Int?
    /// Sleep performance in percent.
    var sleep: Double?
    var minutesAsleep: Double?
    var strain: Double?
    var isSample: Bool
    /// The line of the day as on the horizon, from 0 to 1. `nil` where nothing was measured.
    var line: [Double?]?
    /// Whether the line shows stress and not the recovery of the last days.
    var isStress: Bool?

    private static var query: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "to.vibelabs.vibehealth.snapshot",
        kSecAttrAccount as String: "today",
    ] }

    static func read() -> Snapshot? {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    func write() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        let update = [kSecValueData as String: data]
        if SecItemUpdate(Self.query as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var item = Self.query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(item as CFDictionary, nil)
        }
    }

    static func remove() { SecItemDelete(query as CFDictionary) }
}
