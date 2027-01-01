import Foundation
import Testing
@testable import RimeSync

/// 需要真实的 WebDAV 服务，由 scripts/test-sync.sh 启动并通过环境变量传入地址。
private let serverURL = ProcessInfo.processInfo.environment["WEBDAV_URL"].flatMap(URL.init(string:))

private func client(password: String = testPassword) -> WebDAVClient {
    WebDAVClient(root: serverURL!, username: "test", password: password)
}

let testPassword = ProcessInfo.processInfo.environment["WEBDAV_PASSWORD"] ?? "test"

/// 一台模拟设备，拥有独立的本地同步目录和状态文件。
private struct Device {
    let id: String
    let directory: URL
    let mirror: SyncMirror

    init(_ id: String, remote: [String]) throws {
        self.id = id
        let home = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        directory = home.appending(component: "sync")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        mirror = try SyncMirror(
            client: client(), remotePath: remote, directory: directory, deviceID: id,
            manifestURL: home.appending(component: "manifest.json")
        )
    }

    func write(_ text: String, _ name: String, device: String? = nil) throws {
        let url = directory.appending(components: device ?? id, name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func read(_ device: String, _ name: String) -> String? {
        try? String(contentsOf: directory.appending(components: device, name), encoding: .utf8)
    }
}

@Suite(.enabled(if: serverURL != nil, "未设置 WEBDAV_URL"))
struct SyncMirrorTests {
    /// 每个用例使用独立目录，包含中文和空格，覆盖地址编码。
    let remote = ["同步 \(UUID().uuidString)", "sync"]

    @Test func 远端目录不存在时拉取为空() async throws {
        #expect(try await Device("iphone", remote: remote).mirror.pull().isEmpty)
    }

    @Test func 两台设备互相取得词库() async throws {
        let pc = try Device("windows", remote: remote)
        let phone = try Device("iPhone 小明", remote: remote)
        try pc.write("pc 词库", "wanxiang.userdb.txt")
        try phone.write("手机词库", "wanxiang.userdb.txt")
        #expect(try await pc.mirror.push() == ["wanxiang.userdb.txt"])
        #expect(try await phone.mirror.push() == ["wanxiang.userdb.txt"])
        try await pc.mirror.pull()
        try await phone.mirror.pull()
        #expect(phone.read("windows", "wanxiang.userdb.txt") == "pc 词库")
        #expect(pc.read("iPhone 小明", "wanxiang.userdb.txt") == "手机词库")
    }

    @Test func 没有变化时不重复传输() async throws {
        let pc = try Device("windows", remote: remote)
        let phone = try Device("iphone", remote: remote)
        try pc.write("一", "wanxiang.userdb.txt")
        try await pc.mirror.push()
        #expect(try await pc.mirror.push().isEmpty)
        #expect(try await pc.mirror.pull().isEmpty)
        #expect(try await phone.mirror.pull().count == 1)
        #expect(try await phone.mirror.pull().isEmpty)

        try pc.write("内容变长了", "wanxiang.userdb.txt")
        #expect(try await pc.mirror.push() == ["wanxiang.userdb.txt"])
        #expect(try await phone.mirror.pull().count == 1)
        #expect(phone.read("windows", "wanxiang.userdb.txt") == "内容变长了")
    }

    @Test func 只搬运词库快照且不改动其他设备() async throws {
        let pc = try Device("windows", remote: remote)
        let phone = try Device("iphone", remote: remote)
        try pc.write("原始", "wanxiang.userdb.txt")
        try await pc.mirror.push()
        try await client().upload(Data("patch:".utf8), to: remote + ["windows", "default.custom.yaml"])

        #expect(try await phone.mirror.pull().map(\.lastPathComponent) == ["wanxiang.userdb.txt"])
        try phone.write("被改过", "wanxiang.userdb.txt", device: "windows")
        try phone.write("本机", "wanxiang.userdb.txt")
        try phone.write("patch:", "default.custom.yaml")
        #expect(try await phone.mirror.push() == ["wanxiang.userdb.txt"])

        let original = try await client().download(remote + ["windows", "wanxiang.userdb.txt"])
        #expect(String(decoding: original, as: UTF8.self) == "原始")
    }

    @Test func 重装后找回本机词库() async throws {
        let old = try Device("iphone", remote: remote)
        try old.write("旧词库", "wanxiang.userdb.txt")
        try await old.mirror.push()
        let reinstalled = try Device("iphone", remote: remote)
        try await reinstalled.mirror.pull()
        #expect(reinstalled.read("iphone", "wanxiang.userdb.txt") == "旧词库")
    }

    @Test func 修改本机名称() async throws {
        let phone = try Device("iphone", remote: remote)
        #expect(try await phone.mirror.name() == "")
        // 还没有同步过时也能设置，这时设备目录还不存在。
        #expect(try await phone.mirror.setName(" 小明的 iPhone ") == "小明的 iPhone")
        #expect(try await phone.mirror.name() == "小明的 iPhone")
        let file = try await client().download(remote + ["iphone", "device-name.txt"])
        #expect(String(decoding: file, as: UTF8.self) == "小明的 iPhone")

        // 名称文件不是词库，其他设备不下载。
        try phone.write("词库", "wanxiang.userdb.txt")
        try await phone.mirror.push()
        #expect(try await Device("windows", remote: remote).mirror.pull().map(\.lastPathComponent) == ["wanxiang.userdb.txt"])
        #expect(try await phone.mirror.name() == "小明的 iPhone")

        for invalid in [String(repeating: "长", count: 41), "两\n行"] {
            await #expect(throws: SyncMirror.Failure.invalidName) { try await phone.mirror.setName(invalid) }
        }
        #expect(try await phone.mirror.name() == "小明的 iPhone")
        try await phone.mirror.setName("")
        #expect(try await phone.mirror.name() == "")
    }

    @Test func 密码错误时报告认证失败() async throws {
        await #expect(throws: WebDAVError.unauthorized) {
            try await client(password: "wrong").list([])
        }
    }
}

struct OfflineTests {
    @Test(arguments: ["", "..", ".hidden", "a/b", "a\\b"])
    func 拒绝不安全的设备名(_ id: String) {
        let root = URL(string: "http://example.invalid/")!
        #expect(throws: SyncMirror.Failure.invalidDeviceID(id)) {
            try SyncMirror(
                client: WebDAVClient(root: root, username: "", password: ""), remotePath: [],
                directory: root, deviceID: id, manifestURL: root
            )
        }
    }

    @Test func 解析完整地址和无ETag的响应() throws {
        let xml = """
        <?xml version="1.0"?><D:multistatus xmlns:D="DAV:">
        <D:response><D:href>https://dav.example.com/dav/sync/</D:href><D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat></D:response>
        <D:response><D:href>https://dav.example.com/dav/sync/%E7%94%B5%E8%84%91/</D:href><D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat></D:response>
        <D:response><D:href>/dav/sync/a.userdb.txt</D:href><D:propstat><D:prop><D:resourcetype/><D:getlastmodified>Mon</D:getlastmodified><D:getcontentlength>5</D:getcontentlength></D:prop></D:propstat></D:response>
        </D:multistatus>
        """
        let items = try MultistatusParser.parse(Data(xml.utf8), base: URL(string: "https://dav.example.com/dav/sync/")!)
        #expect(items.map(\.name) == ["电脑", "a.userdb.txt"])
        #expect(items.map(\.isDirectory) == [true, false])
        #expect(items[1].version == "Mon|5")
    }

    /// Apache 在文件写入后约 1 秒内返回弱 ETag，之后变成强 ETag，内容没有变化。
    @Test func 弱ETag转为强ETag不算变化() throws {
        let versions = try [#"W/"b-1""#, #""b-1""#].map { etag in
            let xml = """
            <?xml version="1.0"?><D:multistatus xmlns:D="DAV:"><D:response><D:href>/sync/a.userdb.txt</D:href>\
            <D:propstat><D:prop><D:getetag>\(etag)</D:getetag></D:prop></D:propstat></D:response></D:multistatus>
            """
            return try MultistatusParser.parse(Data(xml.utf8), base: URL(string: "https://a.com/sync/")!)[0].version
        }
        #expect(versions[0] == versions[1])
    }

    @Test func 网页响应不会被当成空目录() {
        #expect(throws: WebDAVError.invalidResponse) {
            try MultistatusParser.parse(Data("<html></html>".utf8), base: URL(string: "https://a.com/")!)
        }
    }
}
