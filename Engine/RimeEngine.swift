import CRime
import Foundation

struct RimeCandidateItem: Equatable {
    let text: String
    let comment: String
}

struct RimeState: Equatable {
    var schemaID = ""
    var preedit = ""
    var isComposing = false
    var isASCIIMode = false
}

/// librime 的 Swift 封装。
///
/// librime 是进程级单例，所有调用必须在同一线程上串行执行。
/// 打开期间会锁住用户词库，键盘收起或 App 要同步前必须 `close()`：
/// 挂起时仍持有共享容器里的文件锁，进程会被系统终止。
final class RimeEngine {
    enum Failure: Error, LocalizedError {
        case cannotStart
        case schemaUnavailable(String)
        case deployFailed
        case syncFailed
        case restoreFailed(String)

        var errorDescription: String? {
            switch self {
            case .cannotStart: "输入引擎启动失败"
            case .schemaUnavailable(let id): "输入方案不可用：\(id)"
            case .deployFailed: "部署输入方案失败"
            case .syncFailed: "合并用户词库失败"
            case .restoreFailed(let name): "导入词库失败：\(name)"
            }
        }
    }

    private enum Mode { case input, maintenance }

    private let api = rime_get_api()!
    private let sharedDirectory: URL
    private let userDirectory: URL
    private var session: RimeSessionId = 0
    /// setup 会初始化日志，每个进程只能执行一次。
    nonisolated(unsafe) private static var didSetup = false
    /// 当前占用 librime 的实例。只在调用引擎的串行队列上访问。
    nonisolated(unsafe) private static weak var owner: RimeEngine?

    /// 路径必须是绝对路径，万象的 Lua 脚本会直接拼接它们读取数据文件。
    init(sharedDirectory: URL, userDirectory: URL) {
        self.sharedDirectory = sharedDirectory
        self.userDirectory = userDirectory
    }

    deinit { close() }

    // MARK: 输入

    var isOpen: Bool { session != 0 }

    func open(schema: String) throws {
        // 方案不存在时 librime 仍会返回成功，并把它报告为当前方案，所以要先检查编译产物。
        guard isDeployed(schema) else {
            close()
            throw Failure.schemaUnavailable(schema)
        }
        if !isOpen {
            // librime 是进程级单例，另一个实例还开着时再次初始化会使它持有的会话失效。
            Self.owner?.close()
            try start(.input)
            Self.owner = self
            session = api.pointee.create_session()
            guard session != 0 else {
                api.pointee.finalize()
                throw Failure.cannotStart
            }
        }
        guard api.pointee.select_schema(session, schema) != 0 else {
            close()
            throw Failure.schemaUnavailable(schema)
        }
        // 万象会把表情、翻译等提示拼进组字串，而组字串要原样显示在输入框里。
        setOption("super_tips", false)
        // 上屏后根据个人习惯联想下一个词。这两个选项互斥，要先关掉“关闭预测”。
        setOption("user_predict_off", false)
        setOption("user_predict_post", true)
    }

    private func isDeployed(_ schema: String) -> Bool {
        [userDirectory, sharedDirectory].contains {
            FileManager.default.fileExists(atPath: $0.appending(components: "build", "\(schema).schema.yaml").path)
        }
    }

    func close() {
        guard isOpen else { return }
        _ = api.pointee.destroy_session(session)
        session = 0
        if Self.owner === self { Self.owner = nil }
        api.pointee.finalize()
    }

    /// 返回 false 表示引擎不处理该按键，应由键盘直接上屏。
    @discardableResult
    func process(key: Int32, modifiers: Int32 = 0) -> Bool {
        isOpen && api.pointee.process_key(session, key, modifiers) != 0
    }

    @discardableResult
    func select(_ index: Int) -> Bool {
        isOpen && api.pointee.select_candidate(session, index) != 0
    }

    func clear() {
        if isOpen { api.pointee.clear_composition(session) }
    }

    /// 尚未上屏的原始按键串。改写它不会影响已经选过字的部分。
    var input: String {
        get { isOpen ? api.pointee.get_input(session).map { String(cString: $0) } ?? "" : "" }
        set { if isOpen { _ = api.pointee.set_input(session, newValue) } }
    }

    /// 正在显示上屏后的联想词。librime 这时也报告为组字状态，但没有任何输入。
    var isPredicting: Bool { isOpen && input.isEmpty && !candidates(limit: 1).isEmpty }

    func setOption(_ name: String, _ value: Bool) {
        if isOpen { api.pointee.set_option(session, name, value ? 1 : 0) }
    }

    /// 取出待上屏文字，取出后引擎内即清空。
    func takeCommit() -> String? {
        guard isOpen else { return nil }
        var commit = RimeCommit()
        commit.data_size = Self.dataSize(RimeCommit.self)
        guard api.pointee.get_commit(session, &commit) != 0 else { return nil }
        defer { _ = api.pointee.free_commit(&commit) }
        return commit.text.map { String(cString: $0) }
    }

    var state: RimeState {
        var result = RimeState()
        guard isOpen else { return result }

        var status = RimeStatus()
        status.data_size = Self.dataSize(RimeStatus.self)
        if api.pointee.get_status(session, &status) != 0 {
            result.schemaID = status.schema_id.map { String(cString: $0) } ?? ""
            result.isComposing = status.is_composing != 0 && !input.isEmpty
            result.isASCIIMode = status.is_ascii_mode != 0
            _ = api.pointee.free_status(&status)
        }

        var context = RimeContext()
        context.data_size = Self.dataSize(RimeContext.self)
        if api.pointee.get_context(session, &context) != 0 {
            result.preedit = context.composition.preedit.map { String(cString: $0) } ?? ""
            _ = api.pointee.free_context(&context)
        }
        return result
    }

    /// 按需读取候选，不受方案每页个数限制。返回的下标可直接传给 `select`。
    func candidates(from start: Int = 0, limit: Int) -> [RimeCandidateItem] {
        guard isOpen, limit > 0 else { return [] }
        var iterator = RimeCandidateListIterator()
        guard api.pointee.candidate_list_from_index(session, &iterator, Int32(start)) != 0 else { return [] }
        defer { api.pointee.candidate_list_end(&iterator) }
        var items: [RimeCandidateItem] = []
        while items.count < limit, api.pointee.candidate_list_next(&iterator) != 0 {
            items.append(RimeCandidateItem(
                text: iterator.candidate.text.map { String(cString: $0) } ?? "",
                comment: iterator.candidate.comment.map { String(cString: $0) } ?? ""
            ))
        }
        return items
    }

    // MARK: 维护（只在主 App 中调用）

    func deploy() throws {
        try maintain {
            guard api.pointee.deploy() != 0 else { throw Failure.deployFailed }
        }
    }

    /// 把同步目录里各设备的快照合并进本机词库，再导出本机快照。
    func syncUserDictionaries(in syncDirectory: URL) throws {
        try maintain {
            guard api.pointee.run_task("installation_update") != 0 else { throw Failure.syncFailed }
            // librime 只同步本机已有的词库，新设备要先从快照导入。
            for snapshot in missingDictionaries(in: syncDirectory) {
                guard levers?.pointee.restore_user_dict(snapshot.path) ?? 0 != 0 else {
                    throw Failure.restoreFailed(snapshot.lastPathComponent)
                }
            }
            guard api.pointee.run_task("user_dict_sync") != 0 else { throw Failure.syncFailed }
        }
    }

    private func missingDictionaries(in syncDirectory: URL) -> [URL] {
        let files = FileManager.default
        let devices = (try? files.contentsOfDirectory(at: syncDirectory, includingPropertiesForKeys: nil)) ?? []
        return devices
            .flatMap { (try? files.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .filter { $0.lastPathComponent.hasSuffix(".userdb.txt") }
            .filter {
                let database = String($0.lastPathComponent.dropLast(".txt".count))
                return !files.fileExists(atPath: userDirectory.appending(component: database).path)
            }
            .sorted { $0.path < $1.path }
    }

    private var levers: UnsafeMutablePointer<RimeLeversApi>? {
        guard let module = api.pointee.find_module("levers"), let custom = module.pointee.get_api() else { return nil }
        return UnsafeMutableRawPointer(custom).assumingMemoryBound(to: RimeLeversApi.self)
    }

    private func maintain(_ body: () throws -> Void) throws {
        close()
        Self.owner?.close()
        try start(.maintenance)
        defer { api.pointee.finalize() }
        try body()
    }

    private func start(_ mode: Mode) throws {
        // 万象的提示、替换数据库建在 build 目录下，目录不存在时会打开失败。
        try FileManager.default.createDirectory(at: userDirectory.appending(component: "build"), withIntermediateDirectories: true)
        let values = [sharedDirectory.path, userDirectory.path, "Rime", "rime-ios", "1.0", "rime.ios", ""]
        let strings: [UnsafeMutablePointer<CChar>] = values.map { strdup($0)! }
        defer { strings.forEach { free($0) } }

        var traits = RimeTraits()
        traits.data_size = Self.dataSize(RimeTraits.self)
        traits.shared_data_dir = UnsafePointer(strings[0])
        traits.user_data_dir = UnsafePointer(strings[1])
        traits.distribution_name = UnsafePointer(strings[2])
        traits.distribution_code_name = UnsafePointer(strings[3])
        traits.distribution_version = UnsafePointer(strings[4])
        traits.app_name = UnsafePointer(strings[5])
        // 空目录表示只写标准错误，不在设备上留下含输入内容的日志。
        traits.log_dir = UnsafePointer(strings[6])
        traits.min_log_level = 2

        if !Self.didSetup {
            api.pointee.setup(&traits)
            Self.didSetup = true
        }
        switch mode {
        case .input: api.pointee.initialize(&traits)
        case .maintenance: api.pointee.deployer_initialize(&traits)
        }
    }

    /// 对应 C 宏 RIME_STRUCT_INIT。
    private static func dataSize<T>(_ type: T.Type) -> Int32 {
        Int32(MemoryLayout<T>.size - MemoryLayout<Int32>.size)
    }
}
