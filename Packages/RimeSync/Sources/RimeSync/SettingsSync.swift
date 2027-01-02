import Foundation

/// 在多台设备之间双向同步万象的输入习惯。规则与 rhyme-webdav 的 `internal/settings` 一致，修改时两边都要检查。
///
/// 每台设备只写自己目录中的一份设置，逐项带有修改时间，合并时取最新的一项。
public enum SettingsSync {
    /// 一项设置和它的修改时间。取值统一用文字表示，开关是 true 或 false。
    public struct Item: Codable, Equatable, Sendable {
        public var value: String
        /// Unix 毫秒。0 表示从未修改过的初始值，不上传，也不覆盖其他设备。
        public var time: Int64

        public init(value: String, time: Int64) {
            self.value = value
            self.time = time
        }

        /// 时间相同时比较取值，保证各设备得到同样的结果。按 UTF-8 比较，与 Go 一致。
        func isNewer(than other: Item) -> Bool {
            time > other.time || time == other.time && time > 0 && other.value.utf8.lexicographicallyPrecedes(value.utf8)
        }
    }

    public typealias Items = [String: Item]

    struct Document: Codable {
        static let currentVersion = 1
        var version = currentVersion
        var items: Items
    }

    /// 合并本机和其他设备的设置，返回合并结果和需要写入本机的部分。
    ///
    /// - Parameters:
    ///   - local: 本机现在的取值。与 `state` 不同说明用户改过。
    ///   - state: 上次同步后的结果。
    ///   - accepts: 本机能否使用其他设备的取值。
    static func merge(
        local: [String: String], state: Items, remote: [Items], now: Int64,
        accepts: (String, String) -> Bool
    ) -> (merged: Items, changes: [String: String]) {
        var merged = Items()
        var changes: [String: String] = [:]
        for (key, value) in local {
            var item = state[key] ?? Item(value: value, time: 0)
            if item.value != value {
                // 其他设备的时钟可能偏快，本机的新修改仍要排在已知的修改之后。
                item = Item(value: value, time: max(now, item.time + 1))
            }
            for items in remote {
                if let other = items[key], other.isNewer(than: item), accepts(key, other.value) { item = other }
            }
            merged[key] = item
            if item.value != value { changes[key] = item.value }
        }
        return (merged, changes)
    }

    public static func load(from url: URL) -> Items {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode(Items.self, from: data)) ?? [:]
    }
}

extension SyncMirror {
    private static let settingsFile = "wanxiang-settings.json"

    /// 与其他设备同步设置，返回合并结果。
    ///
    /// 联网期间用户可能又改了设置，所以下载完才读取 `local`。
    /// `apply` 把其他设备的修改写入本机，没有修改时不调用；写入失败时不保存状态，下次重试。
    @MainActor
    @discardableResult
    public func syncSettings(
        stateURL: URL, local: () -> [String: String],
        accepts: (String, String) -> Bool, apply: ([String: String]) throws -> Void
    ) async throws -> SettingsSync.Items {
        let (remote, own) = try await remoteSettings()
        let (merged, changes) = SettingsSync.merge(
            local: local(), state: SettingsSync.load(from: stateURL), remote: remote,
            now: Int64(Date.now.timeIntervalSince1970 * 1000), accepts: accepts
        )
        if !changes.isEmpty { try apply(changes) }
        try JSONEncoder().encode(merged).write(to: stateURL, options: .atomic)
        let published = own.merging(merged.filter { $0.value.time > 0 }) { $1 }
        if published != own {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try await uploadOwn(encoder.encode(SettingsSync.Document(items: published)), name: Self.settingsFile)
        }
        return merged
    }

    private func remoteSettings() async throws -> (all: [SettingsSync.Items], own: SettingsSync.Items) {
        var all: [SettingsSync.Items] = []
        var own = SettingsSync.Items()
        for device in try await deviceNames() {
            guard let data = try await download(device: device, name: Self.settingsFile) else { continue }
            // 一台设备的文件损坏或版本较新，不影响其他设备。
            guard let document = try? JSONDecoder().decode(SettingsSync.Document.self, from: data),
                  document.version == SettingsSync.Document.currentVersion
            else { continue }
            all.append(document.items)
            if isOwn(device) { own = document.items }
        }
        return (all, own)
    }
}
