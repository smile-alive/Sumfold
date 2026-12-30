import Foundation
import Security

/// 未签名的 `swift test` 无法使用数据保护钥匙串，因此用登录钥匙串保存密钥。
/// 应用需保持签名稳定，避免重新构建后反复请求钥匙串授权。
public struct APIKeyStore: Sendable {
    private let account: String
    public let service: String

    /// 应用使用 bundle ID，测试各用独立的 service。
    public init(service: String, provider: RatesProvider) {
        self.service = service
        account = provider.keychainAccount
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// 未存储密钥时返回 nil。
    public func read() throws(KeychainError) -> String? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        guard let data = item as? Data, let key = String(validating: data, as: UTF8.self) else {
            throw KeychainError(status: errSecDecode)
        }
        return key
    }

    public func save(_ key: String) throws(KeychainError) {
        let data = Data(key.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw KeychainError(status: status) }
        var item = query
        item[kSecValueData as String] = data
        let addStatus = SecItemAdd(item as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
    }

    /// 删除不存在的条目也算成功。
    public func delete() throws(KeychainError) {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}

public struct KeychainError: Error, Sendable, Hashable {
    public let status: OSStatus

    public init(status: OSStatus) {
        self.status = status
    }

    public var systemMessage: String? {
        SecCopyErrorMessageString(status, nil) as String?
    }
}
