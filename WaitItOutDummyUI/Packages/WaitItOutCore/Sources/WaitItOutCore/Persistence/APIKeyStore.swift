import Foundation
import Security
import Synchronization

/// Where the TomTom API key is kept. The key is never written to the preferences file, a log,
/// or the screen in full.
public protocol APIKeyStoring: Sendable {
    func readKey() -> String?
    func saveKey(_ key: String) throws
    func deleteKey() throws
}

public enum APIKeyStoreError: Error, Equatable, Sendable {
    case keychain(OSStatus)
}

/// A generic password item in the app's Keychain, readable only while the device is unlocked
/// and never synced or migrated to another device.
public struct KeychainAPIKeyStore: APIKeyStoring {
    private let service: String
    private let account: String

    public init(service: String = "com.example.waititout.tomtom", account: String = "tomtom-api-key") {
        self.service = service
        self.account = account
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func readKey() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8),
              !key.isEmpty else { return nil }
        return key
    }

    public func saveKey(_ key: String) throws {
        let data = Data(key.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = baseQuery
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw APIKeyStoreError.keychain(added) }
        } else if status != errSecSuccess {
            throw APIKeyStoreError.keychain(status)
        }
    }

    public func deleteKey() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw APIKeyStoreError.keychain(status) }
    }
}

/// For previews and tests.
public final class InMemoryAPIKeyStore: APIKeyStoring {
    private let key: Mutex<String?>

    public init(key: String? = nil) {
        self.key = Mutex(key)
    }

    public func readKey() -> String? { key.withLock { $0 } }
    public func saveKey(_ newKey: String) throws { key.withLock { $0 = newKey } }
    public func deleteKey() throws { key.withLock { $0 = nil } }
}
