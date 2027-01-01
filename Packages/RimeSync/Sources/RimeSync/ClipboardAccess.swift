import Foundation
import Security

/// 键盘同步剪贴板所需的连接信息，存放在主 App 与键盘共用的钥匙串分组中。
///
/// 只在开启剪贴板同步时存在，键盘也以它是否存在判断功能是否开启。
public struct ClipboardAccess: Codable, Equatable, Sendable {
    public struct Failure: Error, LocalizedError {
        let status: OSStatus
        public var errorDescription: String? { "无法把账号提供给键盘（钥匙串错误 \(status)）" }
    }

    /// 默认会话会把响应缓存到磁盘，剪贴板内容不应留在那里。
    private static let session = URLSession(configuration: .ephemeral)

    public var root: URL
    public var username: String
    public var password: String
    public var remotePath: [String]

    public init(root: URL, username: String, password: String, remotePath: [String]) {
        self.root = root
        self.username = username
        self.password = password
        self.remotePath = remotePath
    }

    /// - Parameter group: App Group 的实际名称，它同时是一个钥匙串分组。
    public static func load(group: String) -> ClipboardAccess? {
        var request = query(group)
        request[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(ClipboardAccess.self, from: data)
    }

    public func save(group: String) throws {
        Self.remove(group: group)
        var item = Self.query(group)
        item[kSecValueData] = try JSONEncoder().encode(self)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    public static func remove(group: String) {
        SecItemDelete(query(group) as CFDictionary)
    }

    private static func query(_ group: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "clipboard",
            kSecAttrAccount: "default",
            kSecAttrAccessGroup: group,
        ]
    }

    public func sync(
        clipboard: any Clipboard, stateURL: URL, log: @escaping @Sendable (ClipboardSync.Event) -> Void = { _ in }
    ) -> ClipboardSync {
        let client = WebDAVClient(root: root, username: username, password: password, session: Self.session, timeout: 10)
        return ClipboardSync(client: client, remotePath: remotePath, clipboard: clipboard, stateURL: stateURL, log: log)
    }
}
