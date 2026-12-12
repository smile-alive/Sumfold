import Foundation
import Security

/// Open Exchange Rates 的 App ID 在钥匙串里的通用密码项（docs/prd.md 5.7、6：存进钥匙串，不写进偏好文件）。
///
/// 用登录钥匙串而不是 data protection keychain：后者要求带 keychain-access-groups 权限的签名，未签名的
/// `swift test` 进程拿不到。登录钥匙串项的访问控制信任创建它的 app 签名，所以 app 需要稳定的 Apple Development
/// 签名（Config/Signing.xcconfig），否则每次重编译后读取都会弹出钥匙串授权框。
public struct APIKeyStore: Sendable {
    public static let account = "openexchangerates-api-key"

    public let service: String

    /// - Parameter service: 通常是 app 的 bundle id；测试每次用不同的值，互不干扰。
    public init(service: String) {
        self.service = service
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: Self.account,
        ]
    }

    /// 没有存过 key 时返回 nil。
    public func read() throws(KeychainError) -> String? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        guard let data = item as? Data, let key = String(data: data, encoding: .utf8) else {
            throw KeychainError(status: errSecDecode)
        }
        return key
    }

    /// 已有项时覆盖。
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

    /// 没有存过 key 时什么也不做。
    public func delete() throws(KeychainError) {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}

/// 界面文字由 app 拼，包里不写用户看得到的文字。
public struct KeychainError: Error, Sendable, Hashable {
    public let status: OSStatus

    public init(status: OSStatus) {
        self.status = status
    }

    /// 系统按当前语言给出的说明；系统不认识这个状态码时为 nil。
    public var systemMessage: String? {
        SecCopyErrorMessageString(status, nil) as String?
    }
}
