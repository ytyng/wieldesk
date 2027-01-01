import Foundation
import Security
import WieldeskCore

/// Passwords in the login keychain, one per server. They are never written
/// anywhere else, and never logged.
enum PasswordStore {
    private static let service = "com.ytyng.wieldesk"

    private static func query(_ connection: Connection) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: connection.keychainAccount
        ]
    }

    /// The user name is kept with the password: it may have been typed into the
    /// prompt and not be part of the saved connection.
    static func credential(for connection: Connection) -> RemoteCredential? {
        var query = query(connection)
        query[kSecReturnAttributes] = true
        query[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let item = result as? [CFString: Any],
              let data = item[kSecValueData] as? Data else {
            if status != errSecItemNotFound { logger.error("reading the Keychain failed: \(status)") }
            return nil
        }
        let username = (item[kSecAttrGeneric] as? Data).map { String(decoding: $0, as: UTF8.self) } ?? ""
        // The connection was given another user since.
        guard connection.username.isEmpty || username.isEmpty || connection.username == username else { return nil }
        return RemoteCredential(username: username, password: String(decoding: data, as: UTF8.self))
    }

    /// - Returns: false if the Keychain refused.
    static func save(_ credential: RemoteCredential, for connection: Connection) -> Bool {
        let values: [CFString: Any] = [
            kSecAttrGeneric: Data(credential.username.utf8),
            kSecValueData: Data(credential.password.utf8),
            kSecAttrLabel: "Wieldesk: \(connection.address)"
        ]
        var status = SecItemUpdate(query(connection) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(connection).merging(values) { $1 } as CFDictionary, nil)
        }
        if status != errSecSuccess { logger.error("writing the Keychain failed: \(status)") }
        return status == errSecSuccess
    }

    static func delete(for connection: Connection) {
        let status = SecItemDelete(query(connection) as CFDictionary)
        if status != errSecSuccess, status != errSecItemNotFound {
            logger.error("deleting from the Keychain failed: \(status)")
        }
    }
}
