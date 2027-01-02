import Foundation

/// 主 App 写入、键盘扩展读取的设置。
///
/// 存成共享容器里的文件而不是 UserDefaults：侧载后组名可能被改写，
/// 文件路径统一由 `Storage` 决定，不必再处理一次组名。
struct KeyboardSettings: Codable, Equatable {
    enum Layout: String, Codable, CaseIterable {
        case full
        case nine

        var schema: String {
            switch self {
            case .full: "wanxiang"
            case .nine: "wanxiang_t9"
            }
        }
    }

    var layout = Layout.full
    /// 系统的“键盘反馈”开关不对扩展开放，所以单独设置。
    var haptics = true
    /// 震动强度，默认的第 3 档与加入这项设置之前相同。
    var hapticLevel = 3
    static let hapticLevels = 1...5
    var dismissOnAppSwitch = false

    var wanxiang = WanxiangOptions()
    /// 以插件的 id 为键，只保存在本机。
    var plugins: [String: PluginSettings] = [:]

    static func load(from storage: Storage) -> KeyboardSettings {
        guard let data = try? Data(contentsOf: url(storage)) else { return KeyboardSettings() }
        return decode(data)
    }

    /// 旧版本保存的文件缺少后来新增的字段，用默认值补齐，不丢弃整个文件。
    static func decode(_ data: Data) -> KeyboardSettings {
        func merged(_ base: Any, _ new: Any) -> Any {
            guard let base = base as? [String: Any], let new = new as? [String: Any] else { return new }
            return base.merging(new) { merged($0, $1) }
        }
        guard let defaults = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(KeyboardSettings())),
              let saved = try? JSONSerialization.jsonObject(with: data),
              let complete = try? JSONSerialization.data(withJSONObject: merged(defaults, saved))
        else { return KeyboardSettings() }
        return (try? JSONDecoder().decode(KeyboardSettings.self, from: complete)) ?? KeyboardSettings()
    }

    func save(to storage: Storage) throws {
        try JSONEncoder().encode(self).write(to: Self.url(storage), options: .atomic)
    }

    private static func url(_ storage: Storage) -> URL {
        storage.root.appending(component: "keyboard.json")
    }
}
