import Foundation
import Testing
@testable import RimeSync

private let serverURL = ProcessInfo.processInfo.environment["WEBDAV_URL"].flatMap(URL.init(string:))

private final class FakeClipboard: Clipboard, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 7
    private var readCount = 0
    private var content: String?

    var changeCount: Int { lock.withLock { count } }
    var reads: Int { lock.withLock { readCount } }
    var text: String? { lock.withLock { content } }

    func copy(_ text: String?) {
        lock.withLock {
            content = text
            count += 1
        }
    }

    /// 系统重启后内容还在，计数从头开始。
    func restart() { lock.withLock { count = 1 } }

    func read() -> String? {
        lock.withLock {
            readCount += 1
            return content
        }
    }

    func write(_ text: String) { copy(text) }

    /// 等到内容变成 `expected`，返回用时。
    func wait(for expected: String) async -> Duration? {
        let began = ContinuousClock.now
        while began.duration(to: .now) < .seconds(10) {
            if text == expected { return began.duration(to: .now) }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return nil
    }
}

private struct Device {
    let clipboard = FakeClipboard()
    let sync: ClipboardSync
    let state = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)

    init(remote: [String], root: URL = serverURL!) throws {
        sync = ClipboardAccess(root: root, username: "test", password: testPassword, remotePath: remote)
            .sync(clipboard: clipboard, stateURL: state)
        try sync.begin()
    }
}

@Suite(.enabled(if: serverURL != nil, "未设置 WEBDAV_URL"))
struct ClipboardSyncTests {
    let remote = ["剪贴板 \(UUID().uuidString)", "sync"]

    @Test func 两台设备互传() async throws {
        let phone = try Device(remote: remote), pc = try Device(remote: remote)
        #expect(try await phone.sync.run() == .unchanged)
        phone.clipboard.copy("你好\n第二行 👍🏽")
        #expect(try await phone.sync.run() == .uploaded)
        #expect(try await pc.sync.run() == .downloaded)
        #expect(pc.clipboard.text == "你好\n第二行 👍🏽")
        // 写入其他设备的内容后，不能再当成本机新复制的内容传回去。
        #expect(try await pc.sync.run() == .unchanged)
        #expect(try await phone.sync.run() == .unchanged)
        pc.clipboard.copy("来自电脑")
        #expect(try await pc.sync.run() == .uploaded)
        #expect(try await phone.sync.run() == .downloaded)
        #expect(phone.clipboard.text == "来自电脑")
        let saved = try String(contentsOf: phone.state, encoding: .utf8)
        #expect(!saved.contains("来自电脑"))
    }

    @Test func 开启之前复制的内容不上传() async throws {
        let phone = try Device(remote: remote), pc = try Device(remote: remote)
        phone.clipboard.copy("旧内容")
        try phone.sync.begin()
        #expect(try await phone.sync.run() == .unchanged)
        #expect(phone.clipboard.reads == 0)
        #expect(try await pc.sync.run() == .unchanged)
    }

    @Test func 两边都有新内容时保留本机的() async throws {
        let phone = try Device(remote: remote), pc = try Device(remote: remote)
        pc.clipboard.copy("电脑")
        try await pc.sync.run()
        phone.clipboard.copy("手机")
        #expect(try await phone.sync.run() == .uploaded)
        #expect(phone.clipboard.text == "手机")
        #expect(try await pc.sync.run() == .downloaded)
        #expect(pc.clipboard.text == "手机")
    }

    @Test func 不能上传的内容也不被覆盖() async throws {
        let phone = try Device(remote: remote), pc = try Device(remote: remote)
        for content in [nil, "", String(repeating: "长", count: ClipboardSync.maxSize / 3 + 1)] {
            pc.clipboard.copy("电脑 \(UUID())")
            #expect(try await pc.sync.run() == .uploaded)
            phone.clipboard.copy(content)
            #expect(try await phone.sync.run() == .unchanged)
            #expect(try await phone.sync.run() == .unchanged)
            #expect(phone.clipboard.text == content)
            #expect(try await pc.sync.run() == .unchanged)
        }
        pc.clipboard.copy("之后的新内容")
        try await pc.sync.run()
        #expect(try await phone.sync.run() == .downloaded)
    }

    @Test func 重新复制相同内容也会上传() async throws {
        let phone = try Device(remote: remote), pc = try Device(remote: remote)
        phone.clipboard.copy("甲")
        try await phone.sync.run()
        pc.clipboard.copy("乙")
        try await pc.sync.run()
        phone.clipboard.copy("甲")
        #expect(try await phone.sync.run() == .uploaded)
        #expect(try await pc.sync.run() == .downloaded)
        #expect(pc.clipboard.text == "甲")
    }

    @Test func 重启后不把旧内容当成新复制的() async throws {
        let phone = try Device(remote: remote), pc = try Device(remote: remote)
        phone.clipboard.copy("旧")
        try await phone.sync.run()
        pc.clipboard.copy("新")
        try await pc.sync.run()
        phone.clipboard.restart()
        #expect(try await phone.sync.run() == .downloaded)
        #expect(phone.clipboard.text == "新")
    }

    @Test func 直接上传不读取本机剪贴板() async throws {
        let phone = try Device(remote: remote), pc = try Device(remote: remote)
        phone.clipboard.copy("手机上的内容")
        try await phone.sync.send("123456")
        #expect(phone.clipboard.reads == 0)
        #expect(try await pc.sync.run() == .downloaded)
        #expect(pc.clipboard.text == "123456")
    }

    @Test func 剪贴板文件不影响词库同步() async throws {
        let phone = try Device(remote: remote)
        phone.clipboard.copy("内容")
        try await phone.sync.run()
        let home = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        let mirror = try SyncMirror(
            client: WebDAVClient(root: serverURL!, username: "test", password: testPassword), remotePath: remote,
            directory: home, deviceID: "iphone", manifestURL: home.appending(component: "manifest.json")
        )
        #expect(try await mirror.pull().isEmpty)
    }

    @Test func 连接失败后会重新上传() async throws {
        let phone = try Device(remote: remote, root: URL(string: "http://127.0.0.1:1/")!)
        phone.clipboard.copy("没传上去")
        await #expect(throws: URLError.self) { try await phone.sync.run() }
        let online = ClipboardAccess(root: serverURL!, username: "test", password: testPassword, remotePath: remote)
            .sync(clipboard: phone.clipboard, stateURL: phone.state)
        #expect(try await online.run() == .uploaded)
    }

    @Test func 键盘弹出期间持续互传() async throws {
        let phone = try Device(remote: remote), pc = try Device(remote: remote)
        // 服务器支持等待时，把检查间隔设得很长，只有及时通知才能收到。
        let waits = ProcessInfo.processInfo.environment["WEBDAV_WAITS"] != nil
        let retry = waits ? Duration.seconds(3600) : .milliseconds(200)
        // 定时检查的用时取决于服务器忙不忙，只确认能收到。
        let limit = waits ? Duration.seconds(2) : .seconds(10)
        let tasks = [phone, pc].map { device in Task { await device.sync.watch(retry: retry) { _ in } } }
        try await Task.sleep(for: .milliseconds(300))
        for text in ["一", "二", "三"] {
            phone.clipboard.copy(text)
            let elapsed = await pc.clipboard.wait(for: text)
            print("送达用时", elapsed.map { "\($0)" } ?? "超时")
            #expect(try #require(elapsed) < limit)
            pc.clipboard.copy("回复" + text)
            #expect(try #require(await phone.clipboard.wait(for: "回复" + text)) < limit)
        }
        // 收起键盘后要能立即结束，不能等到请求超时。
        let began = ContinuousClock.now
        for task in tasks { task.cancel() }
        for task in tasks { await task.value }
        #expect(began.duration(to: .now) < .seconds(1))
        #expect(phone.clipboard.reads == 3)
    }

    @Test func 重试上传时不再读取剪贴板() async throws {
        let phone = try Device(remote: remote, root: URL(string: "http://127.0.0.1:1/")!)
        phone.clipboard.copy("没传上去")
        let task = Task { await phone.sync.watch(retry: .milliseconds(20)) { _ in } }
        try await Task.sleep(for: .milliseconds(500))
        task.cancel()
        await task.value
        #expect(phone.clipboard.reads == 1)
    }
}
