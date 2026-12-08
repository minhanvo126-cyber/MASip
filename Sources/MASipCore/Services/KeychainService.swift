import Foundation
import Security

public protocol SecretStore: Sendable {
    func savePassword(_ password: String, forAccountId id: UUID) throws
    func loadPassword(forAccountId id: UUID) throws -> String?
    func deletePassword(forAccountId id: UUID) throws
}

public enum KeychainError: Error, LocalizedError, Equatable, Sendable {
    case encodingFailed
    case decodingFailed
    case unexpectedStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return CoreL10n.t("Unable to encode password to UTF-8.", vi: "Không thể mã hóa mật khẩu sang UTF-8.")
        case .decodingFailed:
            return CoreL10n.t("Unable to decode password from Keychain.", vi: "Không thể giải mã mật khẩu từ Keychain.")
        case .unexpectedStatus(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return CoreL10n.t("Keychain error (\(status)): \(message)", vi: "Lỗi Keychain (\(status)): \(message)")
            }
            return CoreL10n.t("Keychain error with status code \(status).", vi: "Lỗi Keychain với mã trạng thái \(status).")
        }
    }
}

public final class KeychainService: SecretStore {
    public static let defaultService = "com.ma.masip.sip-credentials"

    private let service: String

    public init(service: String = KeychainService.defaultService) {
        self.service = service
    }

    public func savePassword(_ password: String, forAccountId id: UUID) throws {
        guard let data = password.data(using: .utf8) else {
            throw KeychainError.encodingFailed
        }

        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: id.uuidString
        ]

        let attributesToUpdate: [CFString: Any] = [
            kSecValueData: data
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus != errSecItemNotFound {
            throw KeychainError.unexpectedStatus(updateStatus)
        }

        var addQuery = query
        addQuery[kSecValueData] = data
        addQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unexpectedStatus(addStatus)
        }
    }

    public func loadPassword(forAccountId id: UUID) throws -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: id.uuidString,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }

        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }

        guard let data = item as? Data,
              let password = String(data: data, encoding: .utf8) else {
            throw KeychainError.decodingFailed
        }

        return password
    }

    public func deletePassword(forAccountId id: UUID) throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: id.uuidString
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}

public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [UUID: String]

    public init(initial: [UUID: String] = [:]) {
        self.storage = initial
    }

    public func savePassword(_ password: String, forAccountId id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[id] = password
    }

    public func loadPassword(forAccountId id: UUID) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[id]
    }

    public func deletePassword(forAccountId id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: id)
    }
}
