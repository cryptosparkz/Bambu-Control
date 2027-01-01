import Foundation
import Security

/// The local build has an ad-hoc signature. Use the user's login Keychain
/// without an access group, iCloud sync or an Apple developer entitlement.
@MainActor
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
         kSecUseDataProtectionKeychain as String: false,
         kSecAttrSynchronizable as String: false]
    }

    // This is a file-based login Keychain. Authentication UI flags for the
    // data protection Keychain alone cannot suppress its access dialogs.
    // All calls stay on the same actor, without suspension or a UI fallback.
    static func readSilently(_ serial: String) throws -> String {
        try withoutPrompts { try read(serial) }
    }

    static func withoutPrompts<Value>(_ read: () throws -> Value) throws -> Value {
        try KeychainInteraction.silently(isAllowed: {
            var allowed: DarwinBoolean = false
            let status = SecKeychainGetUserInteractionAllowed(&allowed)
            guard status == errSecSuccess else { throw Failure(status: status) }
            return allowed.boolValue
        }, setAllowed: { allowed in
            let status = SecKeychainSetUserInteractionAllowed(allowed)
            guard status == errSecSuccess else { throw Failure(status: status) }
        }, read: read)
    }

    /// Only Settings → Printers → Connect may request access to a stored code.
    static func readForConnect(_ serial: String) throws -> String {
        try read(serial)
    }

    private static func read(_ serial: String) throws -> String {
        var query = item(serial)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { throw Failure(status: status) }
        guard let data = result as? Data, let code = String(data: data, encoding: .utf8),
              !code.isEmpty, code.utf8.count <= 128 else { throw Failure(status: errSecDecode) }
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
