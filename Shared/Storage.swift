import Foundation

/// 主 App 与键盘扩展共用的目录。
///
/// 共享容器依赖 App Group。侧载工具重签名时可能改写组名，
/// 所以实际组名在运行时从签名信息读取，不能只用工程里声明的值。
struct Storage {
    static let declaredGroup = "group.dev.sor85.rime"

    /// 随 App 发布的只读方案数据。
    let sharedSupport: URL
    var plugins: URL { sharedSupport.appending(component: "plugins") }
    /// 可写数据的根目录。
    let root: URL
    /// 为 false 时没有可用的 App Group，键盘与主 App 的数据互不相通。
    let isShared: Bool
    /// App Group 的实际名称，它同时是主 App 与键盘共用的钥匙串分组。
    let group: String?

    /// librime 用户目录。
    var user: URL { root.appending(component: "Rime") }
    /// librime 的 sync_dir，与 WebDAV 目录一一对应。
    var sync: URL { root.appending(component: "Sync") }
    var syncManifest: URL { root.appending(component: "sync-manifest.json") }

    /// 上次同步万象设置的结果。
    var settingsState: URL { root.appending(component: "settings-state.json") }

    var clipboardState: URL { root.appending(component: "clipboard-state.json") }
    var clipboardReport: URL { root.appending(component: "clipboard-report.json") }
    var clipboardLog: URL { root.appending(component: "clipboard-log.jsonl") }

    var syncLog: URL { root.appending(component: "sync-log.jsonl") }
    var keyboardLog: URL { root.appending(component: "keyboard-log.jsonl") }

    init(sharedSupport: URL, root: URL, isShared: Bool, group: String? = nil) {
        self.sharedSupport = sharedSupport
        self.root = root
        self.isShared = isShared
        self.group = group
    }

    static func current(bundle: Bundle = .main) -> Storage {
        let files = FileManager.default
        let support = appBundleURL(for: bundle.bundleURL).appending(component: "SharedSupport")
        for group in candidateGroups(bundle: bundle) {
            if let container = files.containerURL(forSecurityApplicationGroupIdentifier: group) {
                return Storage(sharedSupport: support, root: container, isShared: true, group: group)
            }
        }
        let fallback = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Storage(sharedSupport: support, root: fallback, isShared: false)
    }

    /// 键盘扩展位于 `<App>.app/PlugIns/<扩展>.appex`，方案数据只在主 App 里存一份。
    static func appBundleURL(for bundle: URL) -> URL {
        guard bundle.pathExtension == "appex" else { return bundle }
        return bundle.deletingLastPathComponent().deletingLastPathComponent()
    }

    private static func candidateGroups(bundle: Bundle) -> [String] {
        // AltStore 和 SideStore 会把改写后的组名写进 Info.plist。
        let rewritten = bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        let profile = bundle.url(forResource: "embedded", withExtension: "mobileprovision")
        let signed = profile.flatMap { try? Data(contentsOf: $0) }.map(groups(inProfile:)) ?? []
        return prioritize(rewritten + signed + [declaredGroup])
    }

    /// 同一账号可能签有多个 App 的组，优先使用由本工程组名改写而来的那个，
    /// 避免主 App 和键盘选中不同的组。
    static func prioritize(_ groups: [String]) -> [String] {
        var seen = Set<String>()
        let unique = groups.filter { seen.insert($0).inserted }
        return unique.filter { $0.contains(declaredGroup) } + unique.filter { !$0.contains(declaredGroup) }.sorted()
    }

    /// 描述文件是 CMS 签名数据，其中嵌有一段明文 plist。
    static func groups(inProfile data: Data) -> [String] {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil
              ) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any]
        else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }
}
