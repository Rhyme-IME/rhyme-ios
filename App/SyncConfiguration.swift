import Foundation
import Security

/// WebDAV 连接设置。保存在主 App 中，开启剪贴板同步后才通过 `ClipboardAccess` 提供给键盘。
struct SyncConfiguration: Codable, Equatable {
    enum Invalid: Error, LocalizedError {
        case server
        case directory

        var errorDescription: String? {
            switch self {
            case .server: "服务器地址无效，需要以 http:// 或 https:// 开头"
            case .directory: "同步目录不能为空，也不能包含 . 或 .."
            }
        }
    }

    var server = ""
    var username = ""
    var directory = "Rime/sync"
    /// 对应 Rime 的 installation_id，也是服务器上的目录名，每台设备必须不同。
    var deviceID = "iphone-" + UUID().uuidString.prefix(4).lowercased()

    func rootURL() throws -> URL {
        guard let url = URL(string: server.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host()?.isEmpty == false
        else { throw Invalid.server }
        return url
    }

    func remotePath() throws -> [String] {
        let parts = directory.split(separator: "/").map(String.init)
        guard !parts.isEmpty, !parts.contains(where: { $0 == "." || $0 == ".." }) else { throw Invalid.directory }
        return parts
    }

    var isPlainHTTP: Bool {
        server.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("http://")
    }

    private static let key = "sync-configuration"

    static func load() -> SyncConfiguration {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode(SyncConfiguration.self, from: data) {
            return saved
        }
        // 首次生成的设备 ID 要立即保存，否则每次启动都会变。
        let fresh = SyncConfiguration()
        fresh.save()
        return fresh
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}

/// WebDAV 密码只存钥匙串。
enum PasswordStore {
    struct Failure: Error, LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "密码无法写入钥匙串（错误 \(status)）" }
    }

    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "webdav",
        kSecAttrAccount: "default",
    ]

    static func load() -> String {
        var request = query
        request[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ value: String) throws {
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var item = query
        item[kSecValueData] = Data(value.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }
}
