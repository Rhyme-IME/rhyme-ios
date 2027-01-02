import Foundation
import Testing
@testable import RimeSync

/// 用例与 rhyme-webdav 的 `internal/settings/settings_test.go` 对应。
struct SettingsMergeTests {
    private func merge(_ local: [String: String], _ state: SettingsSync.Items, _ remote: SettingsSync.Items, now: Int64 = 100,
                       accepts: (String, String) -> Bool = { _, _ in true }) -> (merged: SettingsSync.Items, changes: [String: String]) {
        SettingsSync.merge(local: local, state: state, remote: [remote], now: now, accepts: accepts)
    }

    @Test func 首次同步采用电脑的设置() {
        let result = merge(["english": "true"], [:], ["english": .init(value: "false", time: 1)])
        #expect(result.changes == ["english": "false"])
        #expect(result.merged["english"]?.time == 1)
    }

    @Test func 没有其他设备时不产生修改时间() {
        #expect(merge(["english": "true"], [:], [:]).merged["english"]?.time == 0)
    }

    @Test func 本机的新修改优先且不受时钟影响() {
        let old = SettingsSync.Item(value: "true", time: 9000)
        let result = merge(["emoji": "false"], ["emoji": old], ["emoji": old])
        #expect(result.changes.isEmpty)
        #expect(result.merged["emoji"] == .init(value: "false", time: 9001))
    }

    @Test func 时间相同时结果一致() {
        let a = SettingsSync.Item(value: "false", time: 5), b = SettingsSync.Item(value: "true", time: 5)
        #expect(merge(["emoji": "false"], ["emoji": a], ["emoji": b]).merged["emoji"] == b)
        #expect(merge(["emoji": "true"], ["emoji": b], ["emoji": a]).merged["emoji"] == b)
    }

    @Test func 忽略不支持的取值和选项() {
        let remote: SettingsSync.Items = ["user_predict": .init(value: "post", time: 50), "page_size": .init(value: "5", time: 50)]
        let result = merge(["user_predict": "reorder"], [:], remote) { $1 != "post" }
        #expect(result.changes.isEmpty)
        #expect(result.merged["page_size"] == nil)
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["WEBDAV_URL"] != nil, "未设置 WEBDAV_URL"))
@MainActor
struct SettingsTransferTests {
    private final class Device {
        var values: [String: String]
        let mirror: SyncMirror
        let state: URL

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
            try await mirror.syncSettings(stateURL: state, local: { values }, accepts: { _, _ in true }) { values.merge($0) { $1 } }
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
}
