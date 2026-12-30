import Foundation
import Security

/// The local build has an ad-hoc signature. Use the user's login Keychain
/// without an access group, iCloud sync or an Apple developer entitlement.
enum Credentials {
    struct Failure: LocalizedError {
        let status: OSStatus
        var errorDescription: String? {
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "Error \(status)"
            return "Keychain couldn’t access this printer’s code. \(detail)"
        }
    }

    private static func item(_ serial: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.BambuControl.printer",
         kSecAttrAccount as String: serial,
         kSecAttrSynchronizable as String: false]
    }

    static func read(_ serial: String) throws -> String {
        var query = item(serial)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data,
              let code = String(data: data, encoding: .utf8), !code.isEmpty else {
            throw Failure(status: status)
        }
        return code
    }

    static func save(_ code: String, for serial: String) throws {
        let key = item(serial)
        let attributes: [String: Any] = [
            kSecValueData as String: Data(code.utf8),
            kSecAttrLabel as String: "Bambu Control • \(serial.suffix(4))"
        ]
        var status = SecItemUpdate(key as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(key.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    static func forget(_ serial: String) throws {
        let status = SecItemDelete(item(serial) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}
