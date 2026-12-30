import Foundation

// 在 macOS 上用真实的万象方案验证引擎封装。
// 用法：engine-test prebuild <方案目录> | engine-test test <方案目录>

setvbuf(stdout, nil, _IONBF, 0)
let arguments = CommandLine.arguments
guard arguments.count == 3 else { fatalError("参数错误") }
let shared = URL(filePath: arguments[2]).standardizedFileURL
let work = FileManager.default.temporaryDirectory.appending(component: "rime-engine-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

var failures = 0
func check(_ name: String, _ passed: Bool, _ detail: @autoclosure () -> String = "") {
    print("\(passed ? "通过" : "失败")  \(name)\(passed ? "" : "：\(detail())")")
    if !passed { failures += 1 }
}

func type(_ engine: RimeEngine, _ keys: String) -> [String] {
    engine.clear()
    for key in keys.unicodeScalars { engine.process(key: Int32(key.value)) }
    return engine.candidates(limit: 20).map(\.text)
}

func prebuild() throws {
    let user = work.appending(component: "prebuild")
    try RimeEngine(sharedDirectory: shared, userDirectory: user).deploy()
    let output = shared.appending(component: "build")
    try? FileManager.default.removeItem(at: output)
    try FileManager.default.copyItem(at: user.appending(component: "build"), to: output)
}

func test() throws {
    let sync = work.appending(component: "sync")
    func device(_ id: String) throws -> RimeEngine {
        let user = work.appending(component: id)
        try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
        try "installation_id: \"\(id)\"\nsync_dir: \"\(sync.path)\"\n"
            .write(to: user.appending(component: "installation.yaml"), atomically: true, encoding: .utf8)
        return RimeEngine(sharedDirectory: shared, userDirectory: user)
    }

    // 全新用户目录不部署，直接使用预编译数据，这是键盘扩展首次启动的情况。
    let pc = try device("pc")
    try pc.open(schema: "wanxiang")
    var result = type(pc, "nihao")
    check("26 键首选", result.first == "你好", "\(result)")
    check("组字状态", pc.state.isComposing && pc.state.preedit.hasPrefix("ni hao"), "\(pc.state)")
    check("候选不受每页个数限制", result.count == 20, "\(result.count)")
    let tail = pc.candidates(from: 10, limit: 3).map(\.text)
    check("从中间读取候选", tail == Array(result[10..<13]), "\(tail)")

    // 选一个原本靠后的词，之后应当前移。
    let word = "拟好"
    if let index = result.firstIndex(of: word) { pc.select(index) }
    let commit = pc.takeCommit()
    check("选词上屏", commit == word, "\(commit ?? "空")")
    check("上屏内容只能取一次", pc.takeCommit() == nil)
    result = type(pc, "nihao")
    check("选过的词前移", result.first == word, "\(result)")

    try pc.open(schema: "wanxiang_t9")
    result = type(pc, "64426")
    check("9 键与 26 键共用用户词库", result.first == word, "\(result)")
    do {
        try pc.open(schema: "missing")
        check("不存在的方案应报错", false)
    } catch {
        check("不存在的方案应报错", !pc.isOpen)
    }

    // 组字串会直接显示在输入框里，不能混入万象的提示文字。
    // 九键方案默认打开提示，切回 26 键后仍会保留，所以两种方案都要在重开后检查。
    pc.close()
    let hint = try device("hint")
    try hint.open(schema: "wanxiang_t9")
    hint.close()
    for (schema, keys) in [("wanxiang", "nihao"), ("wanxiang_t9", "64426")] {
        try hint.open(schema: schema)
        let first = type(hint, keys).first
        check("\(schema) 组字串不含提示", first == "你好" && hint.state.preedit == "ni hao", hint.state.preedit)
    }
    hint.close()

    let phone = try device("phone")
    try phone.open(schema: "wanxiang")
    check("新设备没有个人词频", type(phone, "nihao").first == "你好")
    phone.close()

    // 新设备：本机完全没有词库，必须从快照导入。
    try pc.syncUserDictionaries(in: sync)
    let snapshot = sync.appending(components: "pc", "wanxiang.userdb.txt")
    let text = (try? String(contentsOf: snapshot, encoding: .utf8)) ?? ""
    check("导出词库快照", text.contains(word), text)
    check("不导出配置文件", !FileManager.default.fileExists(atPath: sync.appending(components: "pc", "installation.yaml").path))

    for id in ["phone", "fresh"] {
        let engine = id == "phone" ? phone : try device(id)
        try engine.syncUserDictionaries(in: sync)
        try engine.open(schema: "wanxiang")
        result = type(engine, "nihao")
        check("\(id) 同步后取得词频", result.first == word, "\(result)")
        engine.close()
    }
}

do {
    switch arguments[1] {
    case "prebuild": try prebuild()
    case "test": try test()
    default: fatalError("未知命令：\(arguments[1])")
    }
} catch {
    check("运行", false, "\(error)")
}
try? FileManager.default.removeItem(at: work)
print(failures == 0 ? "完成" : "\(failures) 项失败")
exit(failures == 0 ? 0 : 1)
