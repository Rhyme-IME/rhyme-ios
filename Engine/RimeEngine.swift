import CRime
import Foundation

struct RimeState: Equatable {
    var preedit = ""
    var isComposing = false
}

/// librime 的 Swift 封装。
///
/// librime 是进程级单例，所有调用必须在同一线程上串行执行。
/// 打开期间会锁住用户词库，键盘收起或 App 要同步前必须 `close()`：
/// 挂起时仍持有共享容器里的文件锁，进程会被系统终止。
final class RimeEngine {
    enum Failure: Error, LocalizedError {
        case cannotStart
        case busy
        case schemaUnavailable(String)
        case schemaNotLoaded(String)
        case deployFailed
        case syncFailed
        case restoreFailed(String)

        var errorDescription: String? {
            switch self {
            case .cannotStart: "输入引擎启动失败"
            case .busy: "词库正被其他进程使用"
            case .schemaUnavailable(let id): "输入方案不可用：\(id)"
            case .schemaNotLoaded(let id): "输入方案没有载入：\(id)"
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
    private lazy var plugins = Plugin.load(from: sharedDirectory.appending(component: "plugins"))
    private var session: RimeSessionId = 0
    /// 词库目录的进程锁。librime 打不开被占用的词库时会当成损坏，改名后新建空库，个人词频随之丢失，
    /// 所以必须先拿到这个锁才能让它打开词库。
    private var lock: Int32 = -1
    /// 拿不到锁时使用的临时目录，关闭时删除。
    private var temporaryDirectory: URL?
    /// 正在使用临时目录，也就是没有拿到词库的锁。
    var isTemporary: Bool { temporaryDirectory != nil }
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

    func open(schema: String, options: WanxiangOptions = WanxiangOptions(), plugins settings: [String: PluginSettings] = [:]) throws {
        // 方案不存在时 librime 仍会返回成功，并把它报告为当前方案，所以要先检查编译产物。
        guard isDeployed(schema) else {
            close()
            throw Failure.schemaUnavailable(schema)
        }
        let prism = fuzzyPrism(schema, options.fuzzy)
        // 生成索引要切换到维护模式，不能在打开时进行。
        if let prism, isOpen, !hasPrism(prism) { close() }
        if !isOpen {
            // librime 是进程级单例，另一个实例还开着时再次初始化会使它持有的会话失效。
            Self.owner?.close()
            // 另一个键盘进程或主 App 正在使用词库时，这次输入不带个人词频，也不学习，但仍能打字。
            if !acquireLock() {
                temporaryDirectory = FileManager.default.temporaryDirectory.appending(component: "rime-\(UUID().uuidString)")
            }
            do {
                if let prism, !hasPrism(prism) { try? buildPrism(prism, schema: schema, fuzzy: options.fuzzy) }
                try start(.input)
            } catch {
                releaseDirectory()
                throw error
            }
            Self.owner = self
            session = api.pointee.create_session()
            guard session != 0 else {
                Self.owner = nil
                finalize()
                throw Failure.cannotStart
            }
        }
        // 在内存里改方案配置，不必重新部署。librime 只缓存正在使用的配置，所以载入方案期间不能关闭它。
        var config = RimeConfig()
        guard api.pointee.schema_open(schema, &config) != 0 else {
            close()
            throw Failure.schemaUnavailable(schema)
        }
        defer { _ = api.pointee.config_close(&config) }
        // 方案文件读不出来时 librime 仍返回成功，得到的是空方案，所有按键都不处理。
        guard api.pointee.config_list_size(&config, "engine/processors") > 0 else {
            close()
            throw Failure.schemaNotLoaded(schema)
        }
        for (path, isOn) in options.flags { _ = api.pointee.config_set_bool(&config, path, isOn ? 1 : 0) }
        for (path, value) in options.strings { _ = api.pointee.config_set_string(&config, path, value) }
        plugins.apply(settings, schema: schema, to: &config, api: api)
        _ = api.pointee.config_set_string(&config, "translator/prism", prism.flatMap { hasPrism($0) ? $0 : nil } ?? schema)
        guard api.pointee.select_schema(session, schema) != 0 else {
            close()
            throw Failure.schemaUnavailable(schema)
        }
        let replaced = plugins.replacedSwitches(settings, schema: schema)
        for (name, isOn) in options.switches { api.pointee.set_option(session, name, isOn && !replaced.contains(name) ? 1 : 0) }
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
        finalize()
    }

    private func finalize() {
        api.pointee.finalize()
        releaseDirectory()
    }

    /// 切换 App 时，上一个键盘进程可能还差一点才关闭，所以稍等一会儿。
    private func acquireLock() -> Bool {
        guard lock < 0 else { return true }
        try? FileManager.default.createDirectory(at: userDirectory, withIntermediateDirectories: true)
        let file = Darwin.open(userDirectory.appending(component: ".rime-ios.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard file >= 0 else { return false }
        for attempt in 0..<10 {
            if flock(file, LOCK_EX | LOCK_NB) == 0 {
                lock = file
                return true
            }
            if attempt < 9 { usleep(50_000) }
        }
        Darwin.close(file)
        return false
    }

    private func releaseDirectory() {
        if lock >= 0 { Darwin.close(lock) }
        lock = -1
        if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) }
        temporaryDirectory = nil
    }

    /// 返回 false 表示引擎不处理该按键，应由键盘直接上屏。
    @discardableResult
    func process(key: Int32) -> Bool {
        isOpen && api.pointee.process_key(session, key, 0) != 0
    }

    /// 数字由键盘直接上屏，不经过引擎，所以要告诉万象光标前是不是数字。开关由 scripts/user_predict.patch 添加。
    func setFollowsNumber(_ isOn: Bool) {
        if isOpen { api.pointee.set_option(session, "user_predict_number", isOn ? 1 : 0) }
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
            result.isComposing = status.is_composing != 0 && !input.isEmpty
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
    func candidates(from start: Int = 0, limit: Int) -> [String] {
        guard isOpen, limit > 0 else { return [] }
        var iterator = RimeCandidateListIterator()
        guard api.pointee.candidate_list_from_index(session, &iterator, Int32(start)) != 0 else { return [] }
        defer { api.pointee.candidate_list_end(&iterator) }
        var items: [String] = []
        while items.count < limit, api.pointee.candidate_list_next(&iterator) != 0 {
            items.append(iterator.candidate.text.map { String(cString: $0) } ?? "")
        }
        return items
    }

    // MARK: 模糊音

    private static let fuzzyMark = "_fuzzy_"

    private var prismDirectory: URL { (temporaryDirectory ?? userDirectory).appending(component: "build") }

    private func hasPrism(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: prismDirectory.appending(component: "\(name).prism.bin").path)
    }

    /// 每种模糊音组合对应一份拼音索引。名称包含内置索引的校验值，升级万象后会重新生成。
    private func fuzzyPrism(_ schema: String, _ fuzzy: Set<WanxiangOptions.Fuzzy>) -> String? {
        guard !fuzzy.isEmpty,
              let file = try? FileHandle(forReadingFrom: sharedDirectory.appending(components: "build", "\(schema).prism.bin"))
        else { return nil }
        defer { try? file.close() }
        // librime 在 32 字节的格式名之后依次存放词典和方案的校验值，各 4 字节。
        guard let header = try? file.read(upToCount: 40), header.count == 40 else { return nil }
        let checksum = header.suffix(8).map { String(format: "%02x", $0) }.joined()
        return schema + Self.fuzzyMark + checksum + "_" + fuzzy.map(\.rawValue).sorted().joined(separator: "-")
    }

    /// 生成失败时沿用内置索引，仍能打字。
    private func buildPrism(_ name: String, schema: String, fuzzy: Set<WanxiangOptions.Fuzzy>) throws {
        try start(.maintenance)
        defer { api.pointee.finalize() }
        guard var rules = spellingRules(schema) else { return }
        // 9 键的规则最后会把字母转成数字，模糊音必须插在转换之前。
        let position = rules.firstIndex { $0.hasPrefix("derive/^(.*)$/\\U") } ?? rules.endIndex
        rules.insert(contentsOf: WanxiangOptions.Fuzzy.allCases.filter(fuzzy.contains).flatMap(\.rules), at: position)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let algebra = String(decoding: try encoder.encode(rules), as: UTF8.self)

        let files = FileManager.default
        let source = prismDirectory.deletingLastPathComponent().appending(component: "\(name).schema.yaml")
        for old in (try? files.contentsOfDirectory(at: prismDirectory, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent.hasPrefix(schema + Self.fuzzyMark) { try? files.removeItem(at: old) }
        try """
        schema: {schema_id: \(name), version: "1"}
        speller: {algebra: \(algebra)}
        translator: {dictionary: wanxiang, prism: \(name)}

        """.write(to: source, atomically: true, encoding: .utf8)
        _ = api.pointee.deploy_schema(source.path)
        try? files.removeItem(at: source)
        try? files.removeItem(at: prismDirectory.appending(component: "\(name).schema.yaml"))
    }

    private func spellingRules(_ schema: String) -> [String]? {
        var config = RimeConfig()
        guard api.pointee.schema_open(schema, &config) != 0 else { return nil }
        defer { _ = api.pointee.config_close(&config) }
        var iterator = RimeConfigIterator()
        guard api.pointee.config_begin_list(&iterator, &config, "speller/algebra") != 0 else { return nil }
        defer { api.pointee.config_end(&iterator) }
        var rules: [String] = []
        while api.pointee.config_next(&iterator) != 0 {
            guard let rule = api.pointee.config_get_cstring(&config, iterator.path) else { return nil }
            rules.append(String(cString: rule))
        }
        return rules.isEmpty ? nil : rules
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
        guard acquireLock() else { throw Failure.busy }
        defer { releaseDirectory() }
        try start(.maintenance)
        defer { api.pointee.finalize() }
        try body()
    }

    private func start(_ mode: Mode) throws {
        // 万象的提示、替换数据库建在 build 目录下，目录不存在时会打开失败。
        let directory = temporaryDirectory ?? userDirectory
        try FileManager.default.createDirectory(at: directory.appending(component: "build"), withIntermediateDirectories: true)
        let values = [sharedDirectory.path, directory.path, "Rime", "rime-ios", "1.0", "rime.ios", ""]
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
