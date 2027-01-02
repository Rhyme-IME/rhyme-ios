import Foundation

/// 在多台设备之间双向同步万象的输入习惯。规则与 rhyme-webdav 的 `settings` 一致，修改时两边都要检查。
///
/// 每台设备只写自己目录中的一份设置，逐项带有修改时间，合并时取最新的一项。
public enum SettingsSync {
    /// 一项设置和它的修改时间。取值统一用文字表示，开关是 true 或 false。
    public struct Item: Codable, Equatable, Sendable {
        public var value: String
        /// Unix 毫秒。0 表示从未修改过的初始值，不上传，也不覆盖其他设备。小于 `editTime` 的是已上传的初始值。
        public var time: Int64

        public init(value: String, time: Int64) {
            self.value = value
            self.time = time
        }
    }

    public typealias Items = [String: Item]

    struct Document: Codable {
        static let currentVersion = 1
        var version = currentVersion
        var items: Items
    }

    /// 以下的时间不是真正的时间，而是初始值的序号，由首次同步的设备补上。序号大的优先，但都比任何一次真正的修改旧。
    static let editTime: Int64 = 1000

    /// 合并本机和其他设备的设置，返回合并结果和需要写入本机的部分。
    ///
    /// - Parameters:
    ///   - local: 本机现在的取值。与 `state` 不同说明用户改过。
    ///   - state: 上次同步后的结果。
    ///   - remote: 服务器上各设备的设置，以设备 ID 为键，包含本机上次上传的。
    ///   - device: 本机的设备 ID。
    ///   - primary: 首次同步时作为基准的设备，没有指定时为空。
    ///   - accepts: 本机能否使用其他设备的取值。
    static func merge(
        local: [String: String], state: Items, remote: [String: Items], device: String, primary: String?, now: Int64,
        accepts: (String, String) -> Bool
    ) -> (merged: Items, changes: [String: String]) {
        var merged = Items()
        var changes: [String: String] = [:]
        for (key, value) in local {
            var item = state[key] ?? Item(value: value, time: 0)
            if item.value != value {
                // 其他设备的时钟可能偏快，本机的新修改仍要排在已知的修改之后。
                item = Item(value: value, time: max(now, item.time + 1))
            } else if item.time == 0 {
                item.time = initialTime(key, remote: remote, device: device, primary: primary)
            }
            var source = device
            for (name, items) in remote {
                guard let other = items[key], accepts(key, other.value),
                      isNewer(other, than: item, isPrimary: name == primary, otherIsPrimary: source == primary)
                else { continue }
                (item, source) = (other, name)
            }
            merged[key] = item
            if item.value != value { changes[key] = item.value }
        }
        return (merged, changes)
    }

    /// 本机初始值的序号，0 表示不上传，采用服务器上已有的。
    ///
    /// 服务器上没有这一项时由本机补上。本机是基准并且第一次上传这一项时，排在其他设备的初始值之后，但不覆盖真正的修改。
    private static func initialTime(_ key: String, remote: [String: Items], device: String, primary: String?) -> Int64 {
        let latest = remote.values.compactMap { $0[key]?.time }.max() ?? 0
        let isFirstFromPrimary = device == primary && remote[device]?[key] == nil && latest < editTime
        return latest == 0 || isFirstFromPrimary ? min(latest + 1, editTime - 1) : 0
    }

    /// 时间相同时也有确定的结果，保证各设备得到同样的设置。
    ///
    /// 两台设备同时首次同步时，初始值的序号相同，以基准设备为准，其余情况比较取值。按 UTF-8 比较，与 Go 一致。
    private static func isNewer(_ item: Item, than other: Item, isPrimary: Bool, otherIsPrimary: Bool) -> Bool {
        if item.time != other.time { return item.time > other.time }
        if item.time <= 0 { return false }
        if item.time < editTime, isPrimary != otherIsPrimary { return isPrimary }
        return other.value.utf8.lexicographicallyPrecedes(item.value.utf8)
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
    /// `excluded` 中的项不上传，也不接收其他设备的修改，但保留同步状态，重新打开后其间的修改按本机的新修改处理。
    @MainActor
    @discardableResult
    public func syncSettings(
        stateURL: URL, excluded: () -> Set<String> = { [] }, local: () -> [String: String],
        accepts: (String, String) -> Bool, apply: ([String: String]) throws -> Void
    ) async throws -> SettingsSync.Items {
        let remote = try await remoteSettings()
        let primary = try await primaryDevice()
        let own = remote[deviceID] ?? [:]
        let excluded = excluded(), state = SettingsSync.load(from: stateURL)
        let (merged, changes) = SettingsSync.merge(
            local: local().filter { !excluded.contains($0.key) }, state: state, remote: remote, device: deviceID, primary: primary,
            now: Int64(Date.now.timeIntervalSince1970 * 1000), accepts: accepts
        )
        if !changes.isEmpty { try apply(changes) }
        let saved = merged.merging(state.filter { excluded.contains($0.key) }) { $1 }
        try JSONEncoder().encode(saved).write(to: stateURL, options: .atomic)
        let published = own.merging(merged.filter { $0.value.time > 0 }) { $1 }
        if published != own {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try await uploadOwn(encoder.encode(SettingsSync.Document(items: published)), name: Self.settingsFile)
        }
        return saved
    }

    /// 服务器上各设备的设置，以设备 ID 为键，包含本机上次上传的。
    private func remoteSettings() async throws -> [String: SettingsSync.Items] {
        var all: [String: SettingsSync.Items] = [:]
        for device in try await deviceNames() {
            guard let data = try await download(device: device, name: Self.settingsFile) else { continue }
            // 一台设备的文件损坏或版本较新，不影响其他设备。
            guard let document = try? JSONDecoder().decode(SettingsSync.Document.self, from: data),
                  document.version == SettingsSync.Document.currentVersion
            else { continue }
            all[device] = document.items
        }
        return all
    }
}
