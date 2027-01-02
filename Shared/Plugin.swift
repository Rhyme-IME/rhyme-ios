import CRime
import Foundation

/// 随程序内置的插件。清单 `plugin.json` 由插件仓库提供，iOS、Mac 和 Windows 读取同一份。
///
/// 目录结构：`plugins/<id>/plugin.json` 和 `plugins/<id>/lua/*.lua`。
struct Plugin: Decodable, Identifiable, Equatable {
    struct Option: Decodable, Identifiable, Equatable {
        enum Kind: String, Decodable { case flag, number, words }

        var key: String
        var kind: Kind
        var title: String
        var detail: String?
        var placeholder: String?
        var `default`: String
        var min: Int?
        var max: Int?

        var id: String { key }
        var range: ClosedRange<Int> { (min ?? 0)...Swift.max(min ?? 0, max ?? 100) }
    }

    /// 也是方案中的配置段名称。
    var id: String
    var name: String
    var version: String
    var summary: String
    /// 只在这个方案中注册。
    var schema: String
    var filter: String
    /// 启用后要关闭的万象开关，避免重复出词。
    var replaces: [String]
    var options: [Option]

    /// 读不出的插件直接跳过，不影响输入。
    static func load(from directory: URL) -> [Plugin] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return folders.sorted { $0.path < $1.path }.compactMap { folder in
            (try? Data(contentsOf: folder.appending(component: "plugin.json"))).flatMap { try? JSONDecoder().decode(Plugin.self, from: $0) }
        }
    }
}

/// 一个插件的设置。没有改过的选项不保存，沿用清单中的默认值。
struct PluginSettings: Codable, Equatable {
    var isEnabled = false
    var values: [String: String] = [:]

    func value(_ option: Plugin.Option) -> String { values[option.key] ?? option.default }
}

extension [Plugin] {
    /// 在内存里把插件写进方案配置，要在载入方案之前调用。
    ///
    /// librime 会缓存正在使用的配置，反复载入时上次的修改还在，所以先检查有没有注册过；关闭时只写开关，不移除注册。
    func apply(_ settings: [String: PluginSettings], schema: String, to config: inout RimeConfig, api: UnsafeMutablePointer<RimeApi>) {
        for plugin in self where plugin.schema == schema {
            let setting = settings[plugin.id] ?? PluginSettings()
            let isRegistered = (0..<api.pointee.config_list_size(&config, "engine/filters")).contains {
                api.pointee.config_get_cstring(&config, "engine/filters/@\($0)").map { String(cString: $0) } == plugin.filter
            }
            guard setting.isEnabled || isRegistered else { continue }
            // 最后一个过滤器是去重，插件必须排在它前面。
            if !isRegistered { _ = api.pointee.config_set_string(&config, "engine/filters/@before last", plugin.filter) }
            _ = api.pointee.config_set_bool(&config, "\(plugin.id)/enabled", setting.isEnabled ? 1 : 0)
            for option in plugin.options { _ = api.pointee.config_set_string(&config, "\(plugin.id)/\(option.key)", setting.value(option)) }
        }
    }

    /// 已启用的插件要求关闭的万象开关。
    func replacedSwitches(_ settings: [String: PluginSettings], schema: String) -> Set<String> {
        Set(filter { $0.schema == schema && settings[$0.id]?.isEnabled == true }.flatMap(\.replaces))
    }
}
