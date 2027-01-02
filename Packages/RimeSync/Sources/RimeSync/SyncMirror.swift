import CryptoKit
import Foundation

/// 在本地 Rime 同步目录和 WebDAV 之间搬运词库快照。
///
/// 目录结构与 PC 端 Rime 一致：`<同步目录>/<installation_id>/<词典名>.userdb.txt`。
/// 词频合并由 librime 完成，完整流程是 `pull()` → librime 同步 → `push()`。
/// 只向本机设备目录写入，其他设备的目录只读。
public struct SyncMirror: Sendable {
    public enum Failure: Error, Equatable, LocalizedError {
        case invalidDeviceID(String)
        case invalidName

        public var errorDescription: String? {
            switch self {
            case .invalidDeviceID(let id): "设备 ID 不能用作目录名：\(id)"
            case .invalidName: "名称不能超过 \(SyncMirror.maxNameLength) 个字符，也不能换行"
            }
        }
    }

    /// 上次同步后的状态，用来跳过没有变化的文件。
    struct Manifest: Codable, Equatable {
        /// 相对路径 → 远端版本。
        var remote: [String: String] = [:]
        /// 本机文件名 → 上次上传内容的 SHA-256。
        var uploaded: [String: String] = [:]
    }

    private let client: WebDAVClient
    private let remotePath: [String]
    private let directory: URL
    let deviceID: String
    private let manifestURL: URL

    /// - Parameters:
    ///   - remotePath: WebDAV 根地址下的同步目录，对应 PC 端的 `sync_dir`。
    ///   - directory: 本地 Rime 的 `sync_dir`。
    ///   - manifestURL: 状态文件位置。更换服务器或账号时应删除。
    public init(client: WebDAVClient, remotePath: [String], directory: URL, deviceID: String, manifestURL: URL) throws {
        guard Self.isSafe(deviceID) else { throw Failure.invalidDeviceID(deviceID) }
        self.client = client
        self.remotePath = remotePath
        self.directory = directory
        self.deviceID = deviceID
        self.manifestURL = manifestURL
    }

    /// 下载有变化的词库快照，返回下载到本地的文件。
    ///
    /// 本机目录也会检查：重装 App 后可以找回旧词库；
    /// 若另一台设备误用了相同名称，其词条会先合并，不会被直接覆盖。
    @discardableResult
    public func pull() async throws -> [URL] {
        var manifest = loadManifest()
        var downloaded: [URL] = []
        let devices: [WebDAVItem]
        do {
            devices = try await client.list(remotePath)
        } catch WebDAVError.notFound {
            return []
        }
        for device in devices where device.isDirectory && Self.isSafe(device.name) {
            for file in try await client.list(remotePath + [device.name]) where Self.isSnapshot(file) {
                let key = "\(device.name)/\(file.name)"
                let local = directory.appending(components: device.name, file.name)
                if manifest.remote[key] == file.version, FileManager.default.fileExists(atPath: local.path) { continue }
                let data = try await client.download(remotePath + [device.name, file.name])
                try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: local, options: .atomic)
                manifest.remote[key] = file.version
                downloaded.append(local)
                // 逐个保存，中断后不必重新下载已完成的文件。
                try save(manifest)
            }
        }
        return downloaded
    }

    /// 上传本机有变化的词库快照，返回上传的文件名。
    @discardableResult
    public func push() async throws -> [String] {
        var manifest = loadManifest()
        let own = directory.appending(component: deviceID)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: own.path)) ?? [])
            .filter { $0.hasSuffix(Self.snapshotSuffix) }
            .sorted()
        guard !names.isEmpty else { return [] }

        try await makeOwnDirectory()
        let remoteNames = Set(try await client.list(remotePath + [deviceID]).map(\.name))

        var uploaded: [String] = []
        for name in names {
            let data = try Data(contentsOf: own.appending(component: name))
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            if manifest.uploaded[name] == digest, remoteNames.contains(name) { continue }
            try await client.upload(data, to: remotePath + [deviceID, name])
            manifest.uploaded[name] = digest
            uploaded.append(name)
        }
        // 记录上传后的远端版本，下次拉取时不再下载自己的文件。
        for file in try await client.list(remotePath + [deviceID]) where uploaded.contains(file.name) {
            manifest.remote["\(deviceID)/\(file.name)"] = file.version
        }
        try save(manifest)
        return uploaded
    }

    /// 本机的显示名称，没有设置时为空。rhyme-webdav 的网页和电脑端读写同一个文件。
    public func name() async throws -> String {
        do {
            let text = String(decoding: try await client.download(remotePath + [deviceID, Self.nameFile]), as: UTF8.self)
            // 文件可以由任意客户端写入，所以去掉控制字符并限制长度。
            let scalars = text.unicodeScalars.filter { $0.properties.generalCategory != .control }
            let name = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
            return String(String.UnicodeScalarView(name.unicodeScalars.prefix(Self.maxNameLength)))
        } catch WebDAVError.notFound {
            return ""
        }
    }

    /// 修改本机的显示名称并返回实际保存的内容，不影响目录名。留空表示恢复为设备 ID。
    @discardableResult
    public func setName(_ name: String) async throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.unicodeScalars.count <= Self.maxNameLength,
              !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else { throw Failure.invalidName }
        try await makeOwnDirectory()
        try await client.upload(Data(name.utf8), to: remotePath + [deviceID, Self.nameFile])
        return name
    }

    /// 首次同步设置时作为基准的设备 ID，由 rhyme-webdav 写入，这里只读取。没有指定，或使用其他服务器时为空。
    func primaryDevice() async throws -> String? {
        do {
            let name = String(decoding: try await client.download(remotePath + [Self.primaryFile]), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? nil : name
        } catch WebDAVError.notFound {
            return nil
        }
    }

    /// 服务器上所有设备的目录名，同步目录不存在时为空。
    func deviceNames() async throws -> [String] {
        do {
            return try await client.list(remotePath).filter { $0.isDirectory && Self.isSafe($0.name) }.map(\.name)
        } catch WebDAVError.notFound {
            return []
        }
    }

    func download(device: String, name: String) async throws -> Data? {
        do {
            return try await client.download(remotePath + [device, name])
        } catch WebDAVError.notFound {
            return nil
        }
    }

    func uploadOwn(_ data: Data, name: String) async throws {
        try await makeOwnDirectory()
        try await client.upload(data, to: remotePath + [deviceID, name])
    }

    private func makeOwnDirectory() async throws {
        let own = remotePath + [deviceID]
        for count in 1...own.count { try await client.makeDirectory(Array(own.prefix(count))) }
    }

    private static let nameFile = "device-name.txt"
    private static let primaryFile = "wanxiang-primary.txt"
    /// 与 rhyme-webdav 的限制一致，按 Unicode 码位计算。
    private static let maxNameLength = 40
    private static let snapshotSuffix = ".userdb.txt"

    private static func isSnapshot(_ item: WebDAVItem) -> Bool {
        !item.isDirectory && isSafe(item.name) && item.name.hasSuffix(snapshotSuffix)
    }

    /// 名称来自服务器或用户输入，拼接路径前必须排除路径穿越和隐藏文件。
    private static func isSafe(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains { $0 == "/" || $0 == "\\" || $0 == "\0" }
    }

    private func loadManifest() -> Manifest {
        guard let data = try? Data(contentsOf: manifestURL) else { return Manifest() }
        return (try? JSONDecoder().decode(Manifest.self, from: data)) ?? Manifest()
    }

    private func save(_ manifest: Manifest) throws {
        try JSONEncoder().encode(manifest).write(to: manifestURL, options: .atomic)
    }
}
