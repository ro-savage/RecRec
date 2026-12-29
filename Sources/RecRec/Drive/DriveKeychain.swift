import Foundation
import RecCore
import Security

/// The ad hoc Mac build uses the default login keychain without access-group entitlements.
enum DriveKeychain {
    private static var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.recrec.studio.google-drive",
         kSecAttrAccount as String: "connection"]
    }

    static func load() throws -> Data? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = value as? Data else {
            throw RecError("The Google Drive connection in Keychain is unreadable.")
        }
        return data
    }

    static func save(_ data: Data) throws {
        var entry = item
        entry[kSecAttrLabel as String] = "RecRec Google Drive"
        entry[kSecValueData as String] = data
        let status = SecItemAdd(entry as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update = [kSecValueData as String: data]
            try check(SecItemUpdate(item as CFDictionary, update as CFDictionary))
        } else {
            try check(status)
        }
    }

    static func clear() throws {
        let status = SecItemDelete(item as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private static func check(_ status: OSStatus) throws {
        guard status != errSecSuccess else { return }
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "Error \(status)"
        throw RecError("Could not access the Google Drive connection in Keychain. \(message)")
    }
}
