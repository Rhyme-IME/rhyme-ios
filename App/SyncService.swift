import Foundation
import Observation
import RimeSync
import UIKit

@MainActor
@Observable
final class SyncService {
    enum Status: Equatable {
        case idle
        case running(String)
        case finished(Date, downloaded: Int, uploaded: Int)
        case failed(String)
    }

    private(set) var status = Status.idle
    var configuration: SyncConfiguration
    var password: String

    var isRunning: Bool {
        if case .running = status { true } else { false }
    }

    var isConfigured: Bool { !configuration.server.isEmpty }

    @ObservationIgnored private let storage: Storage
    /// 上次使用的连接。目标变化后，原有的同步状态不再有效。
    @ObservationIgnored private var saved: SyncConfiguration
    /// librime 是单例，合并操作固定在一个串行队列上执行。
    @ObservationIgnored private let queue = DispatchQueue(label: "rime.maintenance", qos: .userInitiated)

    init(storage: Storage) {
        self.storage = storage
        let configuration = SyncConfiguration.load()
        self.configuration = configuration
        saved = configuration
        password = PasswordStore.load()
    }

    func saveConfiguration() throws {
        if configuration != saved {
            try? FileManager.default.removeItem(at: storage.syncManifest)
        }
        configuration.save()
        saved = configuration
        try PasswordStore.save(password)
    }

    func sync() async {
        guard !isRunning else { return }
        status = .running("正在连接")
        // 合并期间持有共享容器里的文件锁，切到后台时要争取时间做完，否则进程会被系统终止。
        let task = UIApplication.shared.beginBackgroundTask(withName: "sync")
        defer { UIApplication.shared.endBackgroundTask(task) }

        do {
            try saveConfiguration()
            let mirror = try SyncMirror(
                client: WebDAVClient(root: configuration.rootURL(), username: configuration.username, password: password),
                remotePath: configuration.remotePath(),
                directory: storage.sync,
                deviceID: configuration.deviceID,
                manifestURL: storage.syncManifest
            )
            status = .running("正在下载其他设备的词库")
            let downloaded = try await mirror.pull()
            status = .running("正在合并词库")
            try await mergeAfterReleasingKeyboard()
            status = .running("正在上传本机词库")
            let uploaded = try await mirror.push()
            status = .finished(.now, downloaded: downloaded.count, uploaded: uploaded.count)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    /// 用户可能正用 Rime 键盘填写设置，此时词库被键盘扩展锁住。
    /// 先收起键盘，再给扩展留出关闭引擎的时间。
    private func mergeAfterReleasingKeyboard() async throws {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        for _ in 0..<4 {
            do {
                return try await merge()
            } catch RimeEngine.Failure.busy {
                try await Task.sleep(for: .milliseconds(500))
            }
        }
        try await merge()
    }

    private func merge() async throws {
        let storage = storage
        let deviceID = configuration.deviceID
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                continuation.resume(with: Result {
                    try Self.writeInstallation(storage: storage, deviceID: deviceID)
                    let engine = RimeEngine(sharedDirectory: storage.sharedSupport, userDirectory: storage.user)
                    try engine.syncUserDictionaries(in: storage.sync)
                })
            }
        }
    }

    /// 重装或更新 App 后容器路径会变化，所以每次同步前都重写。
    nonisolated private static func writeInstallation(storage: Storage, deviceID: String) throws {
        func quoted(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        try FileManager.default.createDirectory(at: storage.user, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: storage.sync, withIntermediateDirectories: true)
        try """
        installation_id: \(quoted(deviceID))
        sync_dir: \(quoted(storage.sync.path))
        backup_config_files: false

        """.write(to: storage.user.appending(component: "installation.yaml"), atomically: true, encoding: .utf8)
    }
}
