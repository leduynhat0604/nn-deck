import Foundation
import Security

public protocol SecretStore: AnyObject {
    func read(_ account: String) -> Data?
    func write(_ data: Data, _ account: String) throws
    func delete(_ account: String)
}

public struct KeychainError: LocalizedError {
    public let status: OSStatus
    public var errorDescription: String? {
        "Không lưu được khoá vào Keychain: \(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")"
    }
}

public final class KeychainStore: SecretStore {
    private let service: String
    public init(service: String) { self.service = service }

    private func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }
    public func read(_ account: String) -> Data? {
        var q = query(account)
        q[kSecReturnData] = true
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    public func write(_ data: Data, _ account: String) throws {
        delete(account)
        var q = query(account)
        q[kSecValueData] = data
        #if os(iOS)
        q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #endif
        let s = SecItemAdd(q as CFDictionary, nil)
        guard s == errSecSuccess else { throw KeychainError(status: s) }
    }
    public func delete(_ account: String) { SecItemDelete(query(account) as CFDictionary) }
}

public final class MemorySecretStore: SecretStore {
    private var d: [String: Data] = [:]
    public init() {}
    public func read(_ a: String) -> Data? { d[a] }
    public func write(_ data: Data, _ a: String) { d[a] = data }
    public func delete(_ a: String) { d[a] = nil }
}
