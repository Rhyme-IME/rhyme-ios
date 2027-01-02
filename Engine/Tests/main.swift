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
    return engine.candidates(limit: 20)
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
    let tail = pc.candidates(from: 10, limit: 3)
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

/// PC 端为万象标准版全拼，用户词库名 wanxiang。快照内容仿照 Windows 端导出的格式。
func testDesktop() throws {
    let sync = work.appending(component: "desktop-sync")
    let user = work.appending(component: "desktop-phone")
    let windows = sync.appending(component: "windows")
    try FileManager.default.createDirectory(at: windows, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
    try "installation_id: \"iphone\"\nsync_dir: \"\(sync.path)\"\n"
        .write(to: user.appending(component: "installation.yaml"), atomically: true, encoding: .utf8)
    // Windows 端写出的文件以 CRLF 换行；c 为负数表示在 PC 上删除过的词。
    let original = [
        "# Rime user dictionary", "#@/db_name\twanxiang", "#@/db_type\tuserdb",
        "#@/rime_version\t1.13.1", "#@/tick\t120", "#@/user_id\twindows",
        "hǎo zǐ xuān \t郝梓萱\tc=6 d=2.5 t=118", "nǐ hào \t你号\tc=-3 d=0.01 t=100", "",
    ].joined(separator: "\r\n")
    let snapshot = windows.appending(component: "wanxiang.userdb.txt")
    try Data(original.utf8).write(to: snapshot)

    let phone = RimeEngine(sharedDirectory: shared, userDirectory: user)
    try phone.syncUserDictionaries(in: sync)
    for (schema, keys) in [("wanxiang", "haozixuan"), ("wanxiang_t9", "426949826")] {
        try phone.open(schema: schema)
        let result = type(phone, keys)
        check("\(schema) 能打出 PC 端自造词", result.first == "郝梓萱", "\(result)")
    }

    // 在 9 键上逐字造词，26 键和 PC 端都应能使用。
    phone.clear()
    for key in "546682436".unicodeScalars { phone.process(key: Int32(key.value)) }
    for character in ["靳", "沐", "辰"] {
        guard let index = phone.candidates(limit: 3000).firstIndex(of: character) else { break }
        phone.select(index)
    }
    let made = phone.takeCommit()
    check("9 键逐字造词", made == "靳沐辰", made ?? "无")
    try phone.open(schema: "wanxiang")
    let shared26 = type(phone, "jinmuchen")
    check("26 键能打出 9 键造的词", shared26.first == "靳沐辰", "\(shared26)")
    phone.close()
    try phone.syncUserDictionaries(in: sync)

    let files = try FileManager.default.contentsOfDirectory(atPath: user.path).filter { $0.hasSuffix(".userdb") }
    check("9 键没有产生单独的用户词库", files.contains("wanxiang.userdb") && !files.contains { $0.contains("t9") }, "\(files)")
    let exported = try String(contentsOf: sync.appending(components: "iphone", "wanxiang.userdb.txt"), encoding: .utf8)
    check("快照词库名与 PC 端一致", exported.contains("#@/db_name\twanxiang\n"), exported)
    check("快照编码与 PC 端一致", exported.contains("hǎo zǐ xuān \t郝梓萱\tc=6 "), exported)
    check("9 键造的词写入 wanxiang 快照", exported.contains("\t靳沐辰\tc=1 "), exported)
    check("保留 PC 端的删除标记", exported.contains("nǐ hào \t你号\tc=-3 "), exported)
    check("没有残留换行符", !exported.contains("\r"))
    check("不改动 PC 端的快照", try Data(contentsOf: snapshot) == Data(original.utf8))
}

func testNinePinyin() throws {
    func choices(_ input: String, _ preedit: String) -> [String] { NinePinyin.choices(input: input, preedit: preedit) }
    check("可选音节", choices("64426", "ni hao") == ["mi", "ni", "o"], "\(choices("64426", "ni hao"))")
    check("选过音节后给出下一个", choices("ni426", "ni hao").prefix(2) == ["gan", "gao"], "\(choices("ni426", "ni hao"))")
    check("避免音节连读", NinePinyin.applying("an", input: "xi26", preedit: "xi an") == "xi'an")
    check("只处理未选字的部分", NinePinyin.applying("hao", input: "64426426", preedit: "你hao hao") == "64hao426")
    check("退格前还原字母", NinePinyin.revertingLetters(input: "64hao", preedit: "你hao") == "64426")

    let engine = RimeEngine(sharedDirectory: shared, userDirectory: work.appending(component: "nine"))
    try engine.open(schema: "wanxiang_t9")
    _ = type(engine, "64426")
    for (syllable, first) in [("mi", "米糕"), ("gan", "蜜柑")] {
        if let next = NinePinyin.applying(syllable, input: engine.input, preedit: engine.state.preedit) { engine.input = next }
        let result = engine.candidates(limit: 5)
        check("选 \(syllable) 后首选 \(first)", result.first == first, "\(engine.input) \(result)")
    }
    engine.close()
}

/// 切换键盘或从后台返回时，新旧两个键盘控制器会短暂同时存在，各自打开引擎。
func testHandover() throws {
    let user = work.appending(component: "handover")
    let old = RimeEngine(sharedDirectory: shared, userDirectory: user)
    let new = RimeEngine(sharedDirectory: shared, userDirectory: user)
    try old.open(schema: "wanxiang")
    _ = type(old, "ni")
    try new.open(schema: "wanxiang")
    check("新引擎接管后旧引擎自动关闭", !old.isOpen && new.isOpen)
    check("旧引擎不再处理按键", !old.process(key: 0x61) && old.candidates(limit: 1).isEmpty)
    old.close()
    let result = type(new, "nihao")
    check("旧引擎关闭不影响新引擎", result.first == "你好", "\(result)")
    new.close()
    try old.open(schema: "wanxiang_t9")
    check("可以重新打开", type(old, "64426").contains("你好"))
    old.close()
}

/// 上屏后联想下一个词，且不影响继续打字。
func testPrediction() throws {
    let engine = RimeEngine(sharedDirectory: shared, userDirectory: work.appending(component: "predict"))
    for (schema, words) in [("wanxiang", ["women", "yiqi"]), ("wanxiang_t9", ["96636", "9474"])] {
        try engine.open(schema: schema)
        for _ in 0..<2 {
            for keys in words {
                _ = type(engine, keys)
                engine.select(0)
                _ = engine.takeCommit()
            }
        }
        _ = type(engine, words[0])
        engine.select(0)
        _ = engine.takeCommit()
        check("\(schema) 上屏后有联想", engine.isPredicting && !engine.state.isComposing, "\(engine.state)")
        engine.clear()
        check("\(schema) 联想可以收起", !engine.isPredicting)
        check("\(schema) 收起后退格交给键盘", !engine.process(key: 0xff08))
        check("\(schema) 收起后空格交给键盘", !engine.process(key: 0x20))
    }
    // 引擎不能吞掉连续输入的按键。
    try engine.open(schema: "wanxiang")
    let long = "jintiantianqihenhaowomenyiqichuquwanba"
    _ = type(engine, long)
    check("连续输入不丢字母", engine.input == long, engine.input)
    engine.close()
}

/// 切换 App 后旧键盘可能抢走引擎，用户正在使用的键盘仍要能输入中文。
func testSessionHandover() {
    let storage = Storage(sharedSupport: shared, root: work.appending(component: "session"), isShared: true)
    let old = InputSession(storage: storage), new = InputSession(storage: storage)
    var last = InputSession.Update(), letters = ""
    new.onUpdate = {
        last = $0
        if case .insert(let text) = $0.fallback { letters += text }
    }
    // 重新打开引擎的耗时取决于机器，等到五个字母都处理完为止。
    func run() {
        last = .init()
        let deadline = Date().addingTimeInterval(20)
        while last.state.preedit != "ni hao", letters.count < 5, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }
    new.start(KeyboardSettings())
    old.start(KeyboardSettings())
    for key in "nihao" { new.send(key) }
    run()
    check("引擎被抢走后仍能输入中文", last.candidates.first == "你好" && letters.isEmpty, "\(last.candidates.first ?? "无") \(letters)")
    new.clear()
    old.start(KeyboardSettings())
    old.stop()
    for key in "nihao" { new.send(key) }
    run()
    check("旧键盘停止后仍能输入中文", last.candidates.first == "你好" && letters.isEmpty, "\(last.candidates.first ?? "无") \(letters)")
    new.stop()
}

/// 引擎显示已打开但方案是空的时，按键会全部变成字母。这时要报错，并在下次按键时自动恢复。
func testEmptySchema() throws {
    let user = work.appending(component: "empty")
    let engine = RimeEngine(sharedDirectory: shared, userDirectory: user)
    try engine.open(schema: "wanxiang")
    engine.close()
    // 用户目录中的方案优先于内置的，放一份空文件来模拟读不出方案。
    let broken = user.appending(components: "build", "wanxiang.schema.yaml")
    try Data().write(to: broken)
    do {
        try engine.open(schema: "wanxiang")
        check("空方案应报错", false)
    } catch { check("空方案应报错", !engine.isOpen, "\(error)") }

    let session = InputSession(storage: Storage(sharedSupport: shared, root: work.appending(component: "recover"), isShared: true))
    let build = work.appending(components: "recover", "Rime", "build")
    try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
    try Data().write(to: build.appending(component: "wanxiang.schema.yaml"))
    var last = InputSession.Update(), letters = "", failures = 0
    session.onUpdate = {
        last = $0
        if case .insert(let text) = $0.fallback { letters += text }
    }
    session.onFailure = { _ in failures += 1 }
    func wait(_ done: () -> Bool) {
        let deadline = Date().addingTimeInterval(20)
        while !done(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }
    session.start(KeyboardSettings())
    wait { failures > 0 }
    try FileManager.default.removeItem(at: build.appending(component: "wanxiang.schema.yaml"))
    for key in "nihao" { session.send(key) }
    wait { last.state.preedit == "ni hao" || letters.count == 5 }
    check("引擎启动失败后按键时自动恢复", last.candidates.first == "你好" && letters.isEmpty, "\(last.candidates.first ?? "无") \(letters)")
    session.stop()
}

/// 词库被其他进程占用时仍能打字，且不能动到原来的词库。
func testBusyDictionary() throws {
    let user = work.appending(component: "busy")
    let engine = RimeEngine(sharedDirectory: shared, userDirectory: user)
    try engine.open(schema: "wanxiang")
    for _ in 0..<3 {
        guard let index = type(engine, "shishi").firstIndex(of: "逝世") else { break }
        engine.select(index)
        _ = engine.takeCommit()
    }
    engine.close()
    // flock 按打开的文件计算，同一进程里另外打开一次等同于其他进程占用。
    let other = Darwin.open(user.appending(component: ".rime-ios.lock").path, O_RDWR)
    check("模拟其他进程占用词库", other >= 0 && flock(other, LOCK_EX | LOCK_NB) == 0)
    try engine.open(schema: "wanxiang")
    check("词库被占用时仍能打字", type(engine, "nihao").first == "你好")
    engine.close()
    do {
        try engine.syncUserDictionaries(in: work.appending(component: "busy-sync"))
        check("词库被占用时不同步", false)
    } catch { check("词库被占用时不同步", error is RimeEngine.Failure) }
    Darwin.close(other)
    try engine.open(schema: "wanxiang")
    check("占用结束后个人词频仍在", type(engine, "shishi").first == "逝世", "\(type(engine, "shishi").prefix(3))")
    engine.close()
    check("没有把词库当成损坏", !FileManager.default.fileExists(atPath: user.appending(component: "wanxiang.userdb.old").path))
}

/// 每个选项打开后都要有实际效果，恢复默认后也要能还原。
func testOptions() throws {
    let engine = RimeEngine(sharedDirectory: shared, userDirectory: work.appending(component: "options"))
    func run(_ schema: String, _ change: (inout WanxiangOptions) -> Void = { _ in }) throws {
        var options = WanxiangOptions()
        change(&options)
        try engine.open(schema: schema, options: options)
    }
    /// 打开选项前后的候选都要符合预期。
    func compare(_ name: String, _ schema: String, _ keys: String, limit: Int = 20, _ change: (inout WanxiangOptions) -> Void, _ passes: ([String]) -> Bool) throws {
        func words() -> [String] {
            engine.clear()
            for key in keys.unicodeScalars { engine.process(key: Int32(key.value)) }
            return engine.candidates(limit: limit)
        }
        try run(schema)
        let before = words()
        try run(schema, change)
        let after = words()
        try run(schema)
        let restored = words()
        engine.clear()
        check("\(schema) \(name)", !passes(before) && passes(after) && restored == before, "\(before.prefix(6)) → \(after.prefix(6)) → \(restored.prefix(6))")
    }
    for (schema, nine) in [("wanxiang", false), ("wanxiang_t9", true)] {
        try compare("繁体", schema, nine ? "329426" : "fazhan", { $0.script = .traditional }) { $0.contains("發展") }
        try compare("香港繁体", schema, nine ? "54868" : "litou", { $0.script = .hongKong }) { $0.contains("裏頭") }
        try compare("台湾繁体", schema, nine ? "54868" : "litou", { $0.script = .taiwan }) { $0.contains("裡頭") }
        try compare("表情候选", schema, nine ? "9349426" : "weixiao", { $0.emoji = true }) { $0.contains("😊") }
        try compare("模糊音", schema, nine ? "966486" : "zongguo", { $0.fuzzy = [.zZh] }) { $0.contains("中国") }
        try compare("全部模糊音", schema, nine ? "548624" : "liunai", { $0.fuzzy = Set(WanxiangOptions.Fuzzy.allCases) }) { $0.contains("牛奶") }
        try compare("退格重打交换首选", schema, (nine ? "744744" : "shishi") + "\u{ff08}" + (nine ? "4" : "i"), { $0.swapsOnRetype = true }) { $0.first == "事实" }
        try run(schema) { $0.showsTones = true }
        _ = type(engine, nine ? "64426" : "nihao")
        check("\(schema) 显示声调", engine.state.preedit == "nǐ hǎo", engine.state.preedit)
        if nine { check("显示声调时仍能选拼音", NinePinyin.choices(input: engine.input, preedit: engine.state.preedit) == ["mi", "ni", "o"]) }
    }
    try compare("隐藏生僻字", "wanxiang", "yi", limit: 1000, { $0.hidesRareCharacters = true }) { !$0.contains("弬") && $0.contains("一") }
    try compare("按键纠错", "wanxiang", "jintuan", { $0.corrects = true }) { $0.contains("今天") }
    try compare("关闭长词补全", "wanxiang", "zhonghuarenm", { $0.completes = false }) { !$0.contains("中华人民共和国") }
    try compare("关闭混合编码词库", "wanxiang", "txu", { $0.mixedWords = false }) { !$0.contains("T恤") }
    try compare("关闭混合编码补全", "wanxiang", "kalao", { $0.completesMixedWords = false }) { !$0.contains("卡拉OK") }
    try run("wanxiang") { $0.completesMixedWords = false }
    check("关闭补全后仍能输入混合编码", type(engine, "kalaok").contains("卡拉OK"), "\(type(engine, "kalaok"))")
    try compare("关闭英文单词", "wanxiang", "hello", { $0.englishWords = false }) { !$0.contains("hello") }
    try compare("英文翻译", "wanxiang", "apple", { $0.translatesEnglish = true }) { $0.contains("苹果") }
    try compare("关闭简码", "wanxiang_t9", "96", { $0.abbreviations = false }) { !$0.contains("我们") }
    for (spaces, expected) in [(true, " world"), (false, "world")] {
        try run("wanxiang") { $0.spacesEnglish = spaces }
        var commit: String?
        for word in ["hello", "world"] {
            engine.select(type(engine, word).firstIndex { $0.trimmingCharacters(in: .whitespaces) == word } ?? 0)
            commit = engine.takeCommit()
        }
        check("英文自动加空格：\(spaces)", commit == expected, commit ?? "无")
        engine.close()
    }
    // 从电脑同步来的取值要与在手机上打开选项效果相同。
    try compare("同步来的模糊音", "wanxiang", "zongguo", { $0.apply("true", for: "fuzzy/z_zh") }) { $0.contains("中国") }
    try compare("同步来的字形", "wanxiang", "fazhan", { $0.apply("s2t", for: "script") }) { $0.contains("發展") }
    var synced = WanxiangOptions()
    for (key, value) in WanxiangOptions().syncValues {
        let new = switch key {
        case "script": "s2tw"
        case "english_spacing", "user_predict": "off"
        case "max_context_length": "12"
        default: value == "true" ? "false" : "true"
        }
        check("同步 \(key)", synced.apply(new, for: key) && synced.syncValues[key] == new, synced.syncValues[key] ?? "无")
    }
    check("同步项页面列出全部选项", SyncItems.all.flatMap(\.keys).sorted() == WanxiangOptions().syncValues.keys.sorted())
    let unchanged = synced
    check("拒绝手机不支持的取值", !synced.apply("post", for: "user_predict") && !synced.apply("before", for: "english_spacing") && !synced.apply("5", for: "page_size")
        && ["0", "31", "08", "八"].allSatisfy { !synced.apply($0, for: "max_context_length") } && synced == unchanged)
    let prisms = try FileManager.default.contentsOfDirectory(atPath: work.appending(components: "options", "build").path)
    check("每种布局只保留一份模糊音索引", prisms.filter { $0.contains("_fuzzy_") }.count == 2, "\(prisms)")
}

/// 同音词按上一个词分别排序。两个上文各学一个词，才能与普通词频区分开。
func testContext() throws {
    for (schema, we, they, word) in [("wanxiang", "women", "tamen", "shishi"), ("wanxiang_t9", "96636", "82636", "744744")] {
        for script in [WanxiangOptions.Script.simplified, .traditional] {
            let traditional = script == .traditional
            let user = work.appending(component: "context-\(schema)-\(script.rawValue)")
            let engine = RimeEngine(sharedDirectory: shared, userDirectory: user)
            var options = WanxiangOptions()
            options.script = script
            func commit(_ keys: String, _ text: String) {
                guard let index = type(engine, keys).firstIndex(of: text) else { return }
                engine.select(index)
                _ = engine.takeCommit()
            }
            let us = traditional ? "我們" : "我们", them = traditional ? "他們" : "他们", first = traditional ? "實施" : "实施"
            func ranks() -> [String] {
                commit(we, us)
                let afterUs = type(engine, word).first ?? ""
                engine.clear()
                commit(they, them)
                return [afterUs, type(engine, word).first ?? ""]
            }
            try engine.open(schema: schema, options: options)
            for _ in 0..<3 { commit(we, us); commit(word, first); commit(they, them); commit(word, "逝世") }
            commit(we, us)
            check("\(schema) \(script.title) 联想", engine.isPredicting && engine.candidates(limit: 5).contains(first), "\(engine.candidates(limit: 5))")
            check("\(schema) \(script.title) 个人上下文调频", ranks() == [first, "逝世"], "\(ranks())")
            options.predictsNextWord = false
            try engine.open(schema: schema, options: options)
            commit(we, us)
            check("\(schema) \(script.title) 关闭联想", !engine.isPredicting)
            check("\(schema) \(script.title) 只开调频", ranks() == [first, "逝世"], "\(ranks())")
            // “我们”有两个字，超过上限就不作为上文。
            options.maxContextLength = 1
            try engine.open(schema: schema, options: options)
            check("\(schema) \(script.title) 上文超过最大长度", ranks() == ["逝世", "逝世"], "\(ranks())")
            options.maxContextLength = 2
            try engine.open(schema: schema, options: options)
            check("\(schema) \(script.title) 上文不超过最大长度", ranks() == [first, "逝世"], "\(ranks())")
            options.ranksByPersonalContext = false
            try engine.open(schema: schema, options: options)
            check("\(schema) \(script.title) 关闭调频", ranks() == ["逝世", "逝世"], "\(ranks())")

            // 关闭个人词库后，词频不起作用，也不再增加记录。
            options = WanxiangOptions()
            options.script = script
            options.usesPersonalDictionary = false
            try engine.open(schema: schema, options: options)
            let plain = type(engine, word).first
            for _ in 0..<3 { commit(we, us); commit(word, traditional ? "實時" : "实时") }
            options.usesPersonalDictionary = true
            try engine.open(schema: schema, options: options)
            let words = type(engine, word)
            check("\(schema) \(script.title) 关闭个人词库", ["试试", "試試"].contains(plain) && words.first == "逝世", "\(plain ?? "无") \(words.prefix(4))")
            engine.close()
        }
    }
}

/// 数字由键盘直接上屏，不经过引擎，所以从 `InputSession` 开始测。
func testClassifiers() throws {
    for (layout, keys) in [(KeyboardSettings.Layout.full, "jian"), (.nine, "5426")] {
        let session = InputSession(storage: Storage(sharedSupport: shared, root: work.appending(component: "classifiers-\(layout.rawValue)"), isShared: true))
        var last = InputSession.Update()
        session.onUpdate = { last = $0 }
        /// 依次直接上屏 `texts`，再输入拼音，返回“件”的位置。
        func rank(after texts: [String], backspace: Bool = false) -> Int {
            session.clear()
            for text in texts { session.insert(text) }
            if backspace { session.send(InputSession.Key.backspace, fallback: .deleteBackward) }
            for key in keys { session.send(key) }
            let deadline = Date().addingTimeInterval(20)
            repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) } while last.state.preedit != "jian" && Date() < deadline
            return last.candidates.firstIndex(of: "件") ?? .max
        }
        func start(_ isOn: Bool, _ change: (inout WanxiangOptions) -> Void = { _ in }) {
            var settings = KeyboardSettings()
            settings.layout = layout
            settings.wanxiang.prioritizesClassifiers = isOn
            change(&settings.wanxiang)
            session.start(settings)
        }
        // 9 键的同码词还有“角”，它也是量词，并且更常用。
        let first = layout == .nine ? ["角", "件"] : ["件"]
        func isFirst() -> Bool { Array(last.candidates.prefix(first.count)) == first }
        start(false)
        let plain = rank(after: ["。"])
        check("\(layout) 量词优先默认关闭", plain > 0 && rank(after: ["3"]) == plain, "\(plain) \(last.candidates.prefix(6))")
        start(true)
        _ = rank(after: ["1", "2"])
        check("\(layout) 数字后量词优先", isFirst(), "\(last.candidates.prefix(6))")
        check("\(layout) 没有数字时不调整", rank(after: ["3", "。"]) == plain, "\(last.candidates.prefix(6))")
        check("\(layout) 删除数字后不调整", rank(after: ["3"], backspace: true) == plain, "\(last.candidates.prefix(6))")
        start(true) { $0.predictsNextWord = false }
        _ = rank(after: ["3"])
        check("\(layout) 只开调频时量词优先", isFirst(), "\(last.candidates.prefix(6))")
        start(false)
        check("\(layout) 关闭后恢复", rank(after: ["3"]) == plain, "\(last.candidates.prefix(6))")
        session.stop()
    }
}

/// 智能英文插件。反复开关时不能重复注册，也不能影响万象自带的英文候选和 9 键。
func testPlugin() throws {
    check("读取插件清单", Plugin.load(from: shared.appending(component: "plugins")).map(\.id) == ["smart_english"])
    let engine = RimeEngine(sharedDirectory: shared, userDirectory: work.appending(component: "plugin"))
    var setting = PluginSettings(isEnabled: true)
    func words(_ keys: String, schema: String = "wanxiang", isEnabled: Bool = true) throws -> [String] {
        setting.isEnabled = isEnabled
        try engine.open(schema: schema, plugins: ["smart_english": setting])
        defer { engine.clear() }
        return type(engine, keys)
    }
    let plain = try words("windows", isEnabled: false)
    let women = try words("women", isEnabled: false), nine = try words("64426", schema: "wanxiang_t9", isEnabled: false)
    for round in 1...3 {
        let on = try words("windows")
        check("智能英文首选 \(round)", on.first == "Windows" && on.filter { $0 == "Windows" }.count == 1, "\(on.prefix(5))")
        check("智能英文保留拼音 \(round)", try words("women").first == "我们")
        let off = try words("windows", isEnabled: false)
        check("关闭插件后还原 \(round)", off == plain, "\(off.prefix(5)) \(plain.prefix(5))")
    }
    check("关闭后万象的英文候选仍在", try words("women", isEnabled: false) == women && words("hello", isEnabled: false).contains("hello"))
    setting.values = ["always_english": "api=API", "always_chinese": "windows"]
    check("插件选项生效", try words("api").first == "API" && words("windows").first != "Windows")
    check("9 键不受影响", try words("64426", schema: "wanxiang_t9") == nine)
    engine.close()
}

/// 旧版本保存的设置缺少新字段，已有的值要保留。
func testSettings() {
    let old = KeyboardSettings.decode(Data(#"{"layout":"nine","haptics":false}"#.utf8))
    check("读取旧版设置", old.layout == .nine && !old.haptics && old.wanxiang == WanxiangOptions(), "\(old)")
    check("旧版设置沿用原来的震动强度", old.hapticLevel == 3 && KeyboardSettings.hapticLevels.contains(old.hapticLevel))
    check("自动收起默认关闭", !KeyboardSettings().dismissOnAppSwitch && !old.dismissOnAppSwitch)
    var enabled = old
    enabled.dismissOnAppSwitch = true
    let saved = (try? JSONEncoder().encode(enabled)) ?? Data()
    check("保存并恢复自动收起开关", KeyboardSettings.decode(saved) == enabled)
    let partial = KeyboardSettings.decode(Data(#"{"layout":"nine","wanxiang":{"emoji":true}}"#.utf8))
    check("补齐缺少的万象选项", partial.layout == .nine && partial.wanxiang.emoji && partial.wanxiang.completes, "\(partial)")
    check("设置文件损坏时用默认值", KeyboardSettings.decode(Data("x".utf8)) == KeyboardSettings())
}

/// 模拟一个输入框，手指在空格上滑动时光标应连续移动，并能换行。
func testTrackpad() {
    check("停顿后长按空格与原生同时进入", TrackpadGesture.holdDelay(idle: 1) == 0.375)
    check("打字途中长按空格要按得更久", TrackpadGesture.holdDelay(idle: 0.1) == 0.5)
    func drag(_ text: String, from cursor: Int, by delta: CGVector) -> Int {
        let units = Array(text.utf16)
        var cursor = cursor
        func context() -> (before: String, after: String) {
            (String(decoding: units[..<cursor], as: UTF16.self), String(decoding: units[cursor...], as: UTF16.self))
        }
        func apply(_ offset: Int) { cursor = min(max(0, cursor + offset), units.count) }
        var gesture = TrackpadGesture(at: .zero, time: 0, keyboardWidth: 402, lineHeight: 20, context: context) {
            $0.isNewline ? 0 : $0.isASCII ? 9 : 17
        }
        // 每 0.05 秒移动 1pt，速度 20pt/s，不触发加速。
        let steps = Int(max(abs(delta.dx), abs(delta.dy)))
        for step in 1...steps {
            let share = CGFloat(step) / CGFloat(steps)
            apply(gesture.move(to: CGPoint(x: delta.dx * share, y: delta.dy * share), time: Double(step) * 0.05, context: context))
        }
        apply(gesture.end(time: Double(steps) * 0.05 + 1))
        return cursor
    }
    let line = "今天天气很好我们出去玩"
    check("慢速左滑按字宽移动", drag(line, from: 11, by: CGVector(dx: -51, dy: 0)) == 8, "\(drag(line, from: 11, by: CGVector(dx: -51, dy: 0)))")
    check("不足半个字宽时不移动", drag(line, from: 5, by: CGVector(dx: 7, dy: 0)) == 5)
    check("上滑到上一行同一列", drag(line + "\n" + line, from: 17, by: CGVector(dx: 0, dy: -20)) == 5, "\(drag(line + "\n" + line, from: 17, by: CGVector(dx: 0, dy: -20)))")
    let long = String(repeating: "字", count: 60)
    check("自动换行的中文也能上下移动", drag(long, from: 30, by: CGVector(dx: 0, dy: -20)) == 9, "\(drag(long, from: 30, by: CGVector(dx: 0, dy: -20)))")
    check("表情一步越过", drag("好👍🏽好", from: 1, by: CGVector(dx: 17, dy: 0)) == 5, "\(drag("好👍🏽好", from: 1, by: CGVector(dx: 17, dy: 0)))")
}

do {
    switch arguments[1] {
    case "prebuild": try prebuild()
    case "test":
        try test()
        try testDesktop()
        try testNinePinyin()
        try testHandover()
        try testPrediction()
        testSessionHandover()
        try testEmptySchema()
        try testBusyDictionary()
        testTrackpad()
        try testOptions()
        try testClassifiers()
        try testPlugin()
        try testContext()
        testSettings()
    default: fatalError("未知命令：\(arguments[1])")
    }
} catch {
    check("运行", false, "\(error)")
}
try? FileManager.default.removeItem(at: work)
print(failures == 0 ? "完成" : "\(failures) 项失败")
exit(failures == 0 ? 0 : 1)
