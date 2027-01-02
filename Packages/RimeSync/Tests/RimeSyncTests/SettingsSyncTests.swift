import Foundation
import Testing
@testable import RimeSync

/// 用例与 rhyme-webdav 的 `settings/settings_test.go` 对应。
struct SettingsMergeTests {
    /// 模拟一台设备：`local` 是用户看到的设置，`state` 是上次同步的结果，同时也是服务器上的内容。
    private final class Peer {
        let id: String
        var local: [String: String]
        var state: SettingsSync.Items = [:]
        var accepts: (String, String) -> Bool = { _, _ in true }
        var published: SettingsSync.Items { state.filter { $0.value.time > 0 } }

        init(_ id: String, _ local: [String: String]) {
            self.id = id
            self.local = local
        }

        func sync(_ now: Int64, _ primary: String?, _ others: Peer...) {
            let remote = Dictionary(uniqueKeysWithValues: (others + [self]).map { ($0.id, $0.published) }).filter { !$0.value.isEmpty }
            let (merged, changes) = SettingsSync.merge(local: local, state: state, remote: remote, device: id, primary: primary, now: now, accepts: accepts)
            local.merge(changes) { $1 }
            state = merged
        }
    }

    /// 没有网页的普通 WebDAV 服务不记录基准设备，结果相同。
    @Test(arguments: [nil, "mac"]) func 默认以第一个上传的设备为准(primary: String?) {
        let phone = Peer("phone", ["english": "false"]), mac = Peer("mac", ["english": "true"])
        mac.sync(5000, primary, phone)
        #expect(mac.published["english"] == .init(value: "true", time: 1))
        phone.sync(5100, primary, mac)
        #expect(phone.local["english"] == "true")
        mac.sync(5200, primary, phone)
        #expect(mac.local["english"] == "true")
    }

    @Test func 所选设备首次同步时优先于其他初始值() {
        let phone = Peer("phone", ["english": "false", "emoji": "false"]), mac = Peer("mac", ["english": "true", "emoji": "true"])
        mac.sync(5000, "phone", phone)
        mac.state["emoji"] = .init(value: "true", time: 5000)
        phone.sync(6000, "phone", mac)
        #expect(phone.local == ["english": "false", "emoji": "true"], "保留自己的初始值，但不覆盖真正的修改")
        mac.sync(7000, "phone", phone)
        #expect(mac.local["english"] == "false")
    }

    @Test func 切换基准设备不影响已经同步过的设备() {
        let phone = Peer("phone", ["english": "false"]), mac = Peer("mac", ["english": "true"])
        phone.sync(5000, "phone", mac)
        mac.sync(5100, "phone", phone)
        mac.local["english"] = "true"
        mac.sync(5200, "phone", phone)
        mac.sync(5300, "phone", phone)
        #expect(mac.local["english"] == "true")
        phone.sync(5400, "phone", mac)
        #expect(phone.local["english"] == "true")
    }

    @Test(arguments: [("phone", "false"), ("mac", "true"), (nil, "true")] as [(String?, String)])
    func 同时首次同步时结果一致(primary: String?, expected: String) {
        let phone = Peer("phone", ["english": "false"]), mac = Peer("mac", ["english": "true"])
        // 两台设备都在对方上传之前读取了服务器。
        phone.sync(5000, primary)
        mac.sync(5000, primary)
        for _ in 0..<2 {
            phone.sync(5100, primary, mac)
            mac.sync(5100, primary, phone)
        }
        #expect(phone.local["english"] == expected)
        #expect(mac.local["english"] == expected)
    }

    @Test func 本机的新修改优先且不受时钟影响() {
        let fast = Peer("fast", ["emoji": "true"]), phone = Peer("phone", ["emoji": "false"])
        fast.state["emoji"] = .init(value: "true", time: 19000)
        phone.sync(10000, nil, fast)
        #expect(phone.local["emoji"] == "true")
        phone.local["emoji"] = "false"
        phone.sync(10100, nil, fast)
        #expect(phone.state["emoji"] == .init(value: "false", time: 19001))
    }

    @Test func 真正的修改时间相同时不看基准设备() {
        let phone = Peer("phone", ["emoji": "false"]), mac = Peer("mac", ["emoji": "true"])
        phone.state["emoji"] = .init(value: "false", time: 5000)
        mac.state["emoji"] = .init(value: "true", time: 5000)
        phone.sync(6000, "phone", mac)
        mac.sync(6000, "phone", phone)
        #expect(phone.local["emoji"] == "true" && mac.local["emoji"] == "true")
    }

    @Test func 忽略不支持的取值和选项() {
        let mac = Peer("mac", ["user_predict": "post", "page_size": "5"]), phone = Peer("phone", ["user_predict": "reorder"])
        mac.state = mac.local.mapValues { .init(value: $0, time: 5000) }
        phone.accepts = { $1 != "post" }
        phone.sync(6000, nil, mac)
        #expect(phone.local == ["user_predict": "reorder"])
        #expect(phone.published.isEmpty)
        #expect(phone.state["page_size"] == nil)
    }

    @Test func 状态丢失后以服务器为准() {
        let phone = Peer("phone", ["emoji": "false"])
        let own: SettingsSync.Items = ["emoji": .init(value: "true", time: 1)]
        let result = SettingsSync.merge(local: phone.local, state: [:], remote: ["phone": own], device: "phone", primary: "phone", now: 5000) { _, _ in true }
        #expect(result.changes == ["emoji": "true"])
        #expect(result.merged == own)
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["WEBDAV_URL"] != nil, "未设置 WEBDAV_URL"))
@MainActor
struct SettingsTransferTests {
    private final class Device {
        var values: [String: String]
        let mirror: SyncMirror
        let state: URL
        var excluded: Set<String> = []

        init(_ id: String, remote: [String], _ values: [String: String]) throws {
            self.values = values
            let home = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            state = home.appending(component: "settings.json")
            let root = URL(string: ProcessInfo.processInfo.environment["WEBDAV_URL"]!)!
            mirror = try SyncMirror(client: WebDAVClient(root: root, username: "test", password: testPassword), remotePath: remote,
                                    directory: home, deviceID: id, manifestURL: home.appending(component: "manifest.json"))
        }

        @MainActor func sync() async throws {
            try await mirror.syncSettings(stateURL: state, excluded: { excluded }, local: { values }, accepts: { _, _ in true }) { values.merge($0) { $1 } }
        }
    }

    @Test func 两台设备双向同步() async throws {
        let remote = ["设置 \(UUID().uuidString)", "sync"]
        let phone = try Device("iphone", remote: remote, ["emoji": "false"])
        let pad = try Device("ipad", remote: remote, ["emoji": "false"])
        try await phone.sync()
        phone.values["emoji"] = "true"
        try await phone.sync()
        try await pad.sync()
        #expect(pad.values["emoji"] == "true")
        pad.values["emoji"] = "false"
        try await pad.sync()
        try await phone.sync()
        #expect(phone.values["emoji"] == "false")
        #expect(try await phone.mirror.pull().isEmpty)
    }

    @Test func 关闭的项不同步且保留状态() async throws {
        let remote = ["设置 \(UUID().uuidString)", "sync"]
        let phone = try Device("iphone", remote: remote, ["emoji": "false", "english": "true"])
        let pad = try Device("ipad", remote: remote, ["emoji": "false", "english": "true"])
        try await phone.sync()
        try await pad.sync()
        pad.excluded = ["emoji"]
        phone.values = ["emoji": "true", "english": "false"]
        try await phone.sync()
        try await pad.sync()
        #expect(pad.values == ["emoji": "false", "english": "false"], "不接收关闭的项")
        // 本机没有改过，重新打开后取得其他设备的修改。
        pad.excluded = []
        try await pad.sync()
        #expect(pad.values["emoji"] == "true")
        pad.excluded = ["emoji"]
        pad.values["emoji"] = "false"
        try await pad.sync()
        try await phone.sync()
        #expect(phone.values["emoji"] == "true", "不上传关闭的项")
        pad.excluded = []
        try await pad.sync()
        try await phone.sync()
        #expect(phone.values["emoji"] == "false", "其间的修改按新修改处理")
    }

    @Test func 首次同步采用服务器指定的设备() async throws {
        let remote = ["设置 \(UUID().uuidString)", "sync"]
        let pad = try Device("ipad", remote: remote, ["emoji": "true"])
        let phone = try Device("iphone", remote: remote, ["emoji": "false"])
        try await pad.sync()
        // rhyme-webdav 会自动记录第一个上传的设备，其他服务器没有记录。
        #expect([nil, "ipad"].contains(try await pad.mirror.primaryDevice()))
        let client = WebDAVClient(root: URL(string: ProcessInfo.processInfo.environment["WEBDAV_URL"]!)!, username: "test", password: testPassword)
        try await client.upload(Data("iphone\n".utf8), to: remote + ["wanxiang-primary.txt"])
        try await phone.sync()
        #expect(phone.values["emoji"] == "false")
        try await pad.sync()
        #expect(pad.values["emoji"] == "false")
    }
}
