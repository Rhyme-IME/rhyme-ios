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

    init() {}

    /// 旧版本保存的文件缺少后来新增的字段，缺失时用默认值，不丢弃整个文件。
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        layout = try container.decodeIfPresent(Layout.self, forKey: .layout) ?? .full
        haptics = try container.decodeIfPresent(Bool.self, forKey: .haptics) ?? true
    }

    static func load(from storage: Storage) -> KeyboardSettings {
        guard let data = try? Data(contentsOf: url(storage)) else { return KeyboardSettings() }
        return (try? JSONDecoder().decode(KeyboardSettings.self, from: data)) ?? KeyboardSettings()
    }

    func save(to storage: Storage) throws {
        try JSONEncoder().encode(self).write(to: Self.url(storage), options: .atomic)
    }

    private static func url(_ storage: Storage) -> URL {
        storage.root.appending(component: "keyboard.json")
    }
}
