import BackgroundTasks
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
    /// 本机的显示名称，为空时显示设备 ID。保存在服务器上，这里留一份供离线显示。
    private(set) var deviceName: String {
        didSet { UserDefaults.standard.set(deviceName, forKey: Self.deviceNameKey) }
    }
    private(set) var isRenaming = false
    private(set) var renameError: String?
    /// 剪贴板由键盘同步，主 App 只负责把账号提供给键盘或收回。
    var syncsClipboard: Bool {
        didSet {
            UserDefaults.standard.set(syncsClipboard, forKey: Self.clipboardKey)
            log.add(syncsClipboard ? "打开剪贴板同步" : "关闭剪贴板同步")
            // 键盘只在弹出时读取账号，收起后新的开关才会生效。
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            updateClipboardAccess()
        }
    }
    private(set) var clipboardError: String?
    private(set) var clipboardReport: ClipboardReport?

    var isRunning: Bool {
        if case .running = status { true } else { false }
    }

    var isConfigured: Bool { !configuration.server.isEmpty }

    /// 是否与电脑同步万象设置。关闭时保留同步状态，重新打开后仍能判断其间改过哪些选项。
    var syncsSettings: Bool {
        didSet {
            UserDefaults.standard.set(syncsSettings, forKey: Self.settingsKey)
            log.add(syncsSettings ? "打开万象设置同步" : "关闭万象设置同步")
            settingsError = nil
            if syncsSettings { Task { await syncSettings() } }
        }
    }
    /// 本机不同步的选项，默认全部同步。不包含的才会同步，所以以后新增的选项也默认同步。
    var excludedSettings: Set<String> {
        didSet { UserDefaults.standard.set(excludedSettings.sorted(), forKey: Self.excludedKey) }
    }
    /// 上次同步后的万象设置，用来标记已同步的选项。
    private(set) var syncedSettings: SettingsSync.Items
    private(set) var settingsError: String?
    /// 每次从其他设备更新设置后增加，界面据此重新读取。
    private(set) var settingsRevision = 0
    @ObservationIgnored private var isSyncingSettings = false

    /// 打开 App 时和在后台自动同步。关闭后只能手动同步。
    var syncsAutomatically: Bool {
        didSet { UserDefaults.standard.set(syncsAutomatically, forKey: Self.automaticKey) }
    }
    /// 上次成功同步的时间。后台同步时界面不在，所以要保存下来。
    private(set) var lastSync: Date? {
        didSet { UserDefaults.standard.set(lastSync, forKey: Self.lastSyncKey) }
    }
    @ObservationIgnored private var lastAttempt: Date?

    /// 与 project.yml 中的 BGTaskSchedulerPermittedIdentifiers 一致。
    nonisolated static let refreshTask = "dev.sor85.rime.sync"
    private static let automaticKey = "automatic-sync"
    private static let lastSyncKey = "last-sync"
    private static let deviceNameKey = "device-name"
    private static let clipboardKey = "clipboard-sync"
    private static let settingsKey = "settings-sync"
    private static let excludedKey = "settings-sync-excluded"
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
        syncedSettings = SettingsSync.load(from: storage.settingsState)
        deviceName = UserDefaults.standard.string(forKey: Self.deviceNameKey) ?? ""
        syncsClipboard = UserDefaults.standard.bool(forKey: Self.clipboardKey)
        syncsSettings = UserDefaults.standard.bool(forKey: Self.settingsKey)
        excludedSettings = Set(UserDefaults.standard.stringArray(forKey: Self.excludedKey) ?? [])
        syncsAutomatically = UserDefaults.standard.object(forKey: Self.automaticKey) as? Bool ?? true
        lastSync = UserDefaults.standard.object(forKey: Self.lastSyncKey) as? Date
        // 删除 App 后钥匙串仍会保留，重装时要清掉上次留给键盘的账号。
        updateClipboardAccess()
    }

    func saveConfiguration() throws {
        if configuration != saved {
            try? FileManager.default.removeItem(at: storage.syncManifest)
            try? FileManager.default.removeItem(at: storage.settingsState)
            syncedSettings = [:]
            // 名称属于原来的服务器目录，下次同步时重新读取。
            deviceName = ""
            lastSync = nil
            renameError = nil
        }
        configuration.save()
        saved = configuration
        updateClipboardAccess()
        try PasswordStore.save(password)
    }

    private var log: EventLog { EventLog(url: storage.syncLog) }

    func refreshClipboardReport() {
        clipboardReport = ClipboardReport.load(from: storage)
    }

    private func updateClipboardAccess() {
        clipboardError = nil
        guard let group = storage.group else {
            if syncsClipboard { clipboardError = "签名中没有 App Group，键盘无法读取服务器账号" }
            return
        }
        do {
            guard syncsClipboard, isConfigured else {
                EventLog(url: storage.clipboardLog).remove()
                return removeClipboardAccess(group)
            }
            let access = try ClipboardAccess(
                root: configuration.rootURL(), username: configuration.username,
                password: password, remotePath: configuration.remotePath()
            )
            let current = ClipboardAccess.load(group: group)
            guard access != current else { return }
            if access.root != current?.root || access.remotePath != current?.remotePath {
                removeClipboardAccess(group)
                try access.sync(clipboard: SystemClipboard(), stateURL: storage.clipboardState).begin()
            }
            try access.save(group: group)
        } catch {
            removeClipboardAccess(group)
            clipboardError = error.localizedDescription
        }
    }

    private func removeClipboardAccess(_ group: String) {
        ClipboardAccess.remove(group: group)
        try? FileManager.default.removeItem(at: storage.clipboardState)
        try? FileManager.default.removeItem(at: storage.clipboardReport)
        clipboardReport = nil
    }

    /// 短时间内反复切换 App 时不重复同步。
    func syncOnActivation() async {
        guard syncsAutomatically, isConfigured, lastAttempt.map({ Date.now.timeIntervalSince($0) > 600 }) ?? true else { return }
        await sync()
    }

    /// 实际运行时间由系统决定，这里只能指定最早时间。
    func scheduleRefresh() {
        guard syncsAutomatically, isConfigured else {
            return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTask)
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTask)
        request.earliestBeginDate = .now.addingTimeInterval(3600)
        try? BGTaskScheduler.shared.submit(request)
    }

    func refreshInBackground() async {
        // 每次请求只运行一次，要接着安排下一次。
        scheduleRefresh()
        guard syncsAutomatically, isConfigured else { return }
        await sync(inBackground: true)
    }

    func sync(inBackground: Bool = false) async {
        guard !isRunning, !isRenaming else { return }
        lastAttempt = .now
        status = .running("正在连接")
        // 合并期间持有共享容器里的文件锁，切到后台时要争取时间做完，否则进程会被系统终止。
        let task = UIApplication.shared.beginBackgroundTask(withName: "sync")
        defer { UIApplication.shared.endBackgroundTask(task) }

        let log = log
        log.trim()
        log.add(inBackground ? "开始后台同步" : "开始同步")
        let start = ContinuousClock.now
        func elapsed() -> String { (ContinuousClock.now - start).formatted(.units(allowed: [.seconds], width: .narrow, fractionalPart: .show(length: 1))) }
        do {
            try saveConfiguration()
            let mirror = try mirror()
            status = .running("正在下载其他设备的词库")
            let downloaded = try await mirror.pull()
            // 后台时间用完时任务会被取消，这时不能再打开引擎。
            try Task.checkCancellation()
            status = .running("正在合并词库")
            try await mergeAfterReleasingKeyboard()
            status = .running("正在上传本机词库")
            let uploaded = try await mirror.push()
            // 名称可能在网页中改过。读取失败不影响词库同步。
            if let name = try? await mirror.name() { deviceName = name }
            await syncSettings()
            lastSync = .now
            status = .finished(.now, downloaded: downloaded.count, uploaded: uploaded.count)
            log.add("同步完成：下载 \(downloaded.count) 个词库，上传 \(uploaded.count) 个词库，用时 \(elapsed())")
        } catch {
            // 后台失败多半是键盘正在使用词库或时间用完，下次会重试，只记入日志。
            status = inBackground ? .idle : .failed(error.localizedDescription)
            log.add("同步失败：\(error.localizedDescription)，用时 \(elapsed())", isFailure: true)
        }
    }

    /// 与电脑同步万象设置，不涉及词库，失败时不影响词库同步。
    func syncSettings() async {
        guard syncsSettings, isConfigured, !isSyncingSettings else { return }
        isSyncingSettings = true
        defer { isSyncingSettings = false }
        do {
            let connection = configuration
            let storage = storage
            let merged = try await mirror().syncSettings(
                stateURL: storage.settingsState,
                excluded: { excludedSettings },
                local: { KeyboardSettings.load(from: storage).wanxiang.syncValues },
                accepts: { key, value in
                    var options = WanxiangOptions()
                    return options.apply(value, for: key)
                },
                apply: { changes in
                    var settings = KeyboardSettings.load(from: storage)
                    for (key, value) in changes { settings.wanxiang.apply(value, for: key) }
                    try settings.save(to: storage)
                    settingsRevision += 1
                    EventLog(url: storage.syncLog).add("已更新 \(changes.count) 项万象设置：\(changes.keys.sorted().joined(separator: "、"))")
                }
            )
            // 同步期间可能更换了服务器，旧结果不再有效。
            guard connection == configuration else {
                try? FileManager.default.removeItem(at: storage.settingsState)
                return
            }
            syncedSettings = merged
            settingsError = nil
        } catch {
            settingsError = error.localizedDescription
            log.add("万象设置同步失败：\(error.localizedDescription)", isFailure: true)
        }
    }

    /// 修改本机的显示名称，不改变设备 ID 和服务器上的目录名。
    func rename(_ name: String) async {
        guard !isRunning, !isRenaming else { return }
        isRenaming = true
        renameError = nil
        defer { isRenaming = false }
        do {
            try saveConfiguration()
            deviceName = try await mirror().setName(name)
            log.add("修改本机名称")
        } catch {
            renameError = error.localizedDescription
            log.add("修改本机名称失败：\(error.localizedDescription)", isFailure: true)
        }
    }

    private func mirror() throws -> SyncMirror {
        try SyncMirror(
            client: WebDAVClient(root: configuration.rootURL(), username: configuration.username, password: password),
            remotePath: configuration.remotePath(),
            directory: storage.sync,
            deviceID: configuration.deviceID,
            manifestURL: storage.syncManifest
        )
    }

    /// 用户可能正用“韵”键盘填写设置，此时词库被键盘扩展锁住。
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
