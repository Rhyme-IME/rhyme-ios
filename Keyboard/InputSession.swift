import Foundation

/// 在后台串行队列上驱动 librime，把结果按顺序送回主线程。
///
/// 引擎启动约需 0.2 秒，放在主线程会拖慢键盘弹出；
/// 队列保证启动完成前敲下的按键不会丢失，也不会乱序。
final class InputSession {
    /// 引擎不处理某个按键时，由键盘直接执行的动作。
    enum Fallback: Equatable {
        case none
        case insert(String)
        case deleteBackward
    }

    struct Update {
        /// 引擎是否可用，恢复后用来收起错误提示。
        var isReady = false
        var commit: String?
        var fallback = Fallback.none
        var state = RimeState()
        var candidates: [String] = []
        /// 9 键当前可选的音节。
        var pinyin: [String] = []
    }

    /// X11 键值，librime 用它表示功能键。
    enum Key {
        static let backspace: Int32 = 0xff08
        static let enter: Int32 = 0xff0d
        static let space: Int32 = 0x20
    }

    /// 首屏候选数。展开候选面板后用 `loadCandidates` 继续读取。
    static let initialCandidates = 30

    var onUpdate: (Update) -> Void = { _ in }
    var onFailure: (Error) -> Void = { _ in }
    /// 引擎启动和故障的记录，在队列上调用。不能包含按键和输入内容。
    var onEvent: (_ text: String, _ isFailure: Bool) -> Void = { _, _ in }

    /// 新旧两个键盘控制器会短暂同时存在，必须共用一个队列，否则会并发调用 librime 而崩溃。
    private static let queue = DispatchQueue(label: "rime.input", qos: .userInteractive)
    private var queue: DispatchQueue { Self.queue }
    private let engine: RimeEngine
    /// 正在使用的设置，停止后为空。只在队列上访问。
    private var settings: KeyboardSettings?
    private var isNine: Bool { settings?.layout == .nine }
    private var commonWords = InputSession.commonWords

    init(storage: Storage) {
        engine = RimeEngine(sharedDirectory: storage.sharedSupport, userDirectory: storage.user)
    }

    /// 控制器可能没有调用 `stop` 就被释放，引擎仍要在队列上关闭。
    deinit {
        Self.queue.async { [engine] in engine.close() }
    }

    func start(_ settings: KeyboardSettings) {
        queue.async { [self] in
            self.settings = settings
            if settings.wanxiang.script != .simplified {
                commonWords = Self.commonWords.map { $0.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? $0 }
            }
            if open() { publish() }
        }
    }

    private func open() -> Bool {
        guard let settings else { return false }
        let start = ContinuousClock.now
        do {
            try engine.open(schema: settings.layout.schema, options: settings.wanxiang, plugins: settings.plugins)
            let time = (ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds], width: .narrow))
            onEvent("引擎已启动，用时 \(time)" + (engine.isTemporary ? "，词库被占用，暂不使用个人词频" : ""), engine.isTemporary)
            return true
        } catch {
            onEvent("引擎启动失败：\(error.localizedDescription)", true)
            DispatchQueue.main.async { self.onFailure(error) }
            return false
        }
    }

    /// 切换 App 时，另一个键盘控制器可能抢先打开引擎，本会话的引擎随之关闭。
    /// 用户正在哪个键盘上操作，引擎就归哪个，否则按键会被当成引擎不处理而直接上屏字母。
    ///
    /// - Returns: 引擎是否一直归本会话。返回 false 时，之前的输入和候选都已失效。
    @discardableResult
    private func reclaim() -> Bool {
        if engine.isOpen { return true }
        _ = open()
        return false
    }

    /// 同步等待引擎关闭：扩展随时可能被挂起，挂起时不能还持有词库文件锁。
    func stop() {
        queue.sync {
            settings = nil
            engine.close()
        }
    }

    func send(_ key: Int32, fallback: Fallback) {
        queue.async { [self] in
            reclaim()
            // 联想词只能点选。不先收起，空格和 9 键的数字会被万象当成选词，退格只会关掉联想。
            if engine.isPredicting { engine.clear() }
            if isNine, key == Key.backspace,
               let digits = NinePinyin.revertingLetters(input: engine.input, preedit: engine.state.preedit) {
                engine.input = digits
            }
            var handled = engine.process(key: key)
            if !handled, engine.isOpen, isLetter(key) {
                // 正常的引擎不会拒绝字母。拒绝说明它已经失效，重新打开后再试一次，不让字母直接上屏。
                // 引擎没有打开时，上面的 reclaim 刚试过，留到下次按键再试。
                onEvent("引擎没有处理字母键，重新启动", true)
                engine.close()
                handled = open() && engine.process(key: key)
                onEvent(handled ? "重新启动后恢复" : "重新启动后仍不能输入中文", !handled)
            }
            publish(fallback: handled ? .none : fallback)
        }
    }

    /// 9 键的拼音键是数字。
    private func isLetter(_ key: Int32) -> Bool {
        guard let scalar = UnicodeScalar(UInt32(bitPattern: key)) else { return false }
        return isNine ? ("2"..."9").contains(scalar) : ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar)
    }

    func send(_ character: Character) {
        guard let scalar = character.unicodeScalars.first, scalar.isASCII, character.unicodeScalars.count == 1 else {
            return insert(String(character))
        }
        send(Int32(scalar.value), fallback: .insert(String(character)))
    }

    /// 直接上屏一段文字。有未完成的输入时，先把首选候选上屏。
    func insert(_ text: String) {
        queue.async { [self] in
            if engine.state.isComposing { engine.select(0) }
            if settings?.wanxiang.prioritizesClassifiers == true {
                engine.setFollowsNumber(!text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber })
            }
            publish(fallback: .insert(text))
        }
    }

    func select(_ index: Int) {
        queue.async { [self] in
            // 引擎被抢走后，屏幕上的候选已经失效，只刷新，不按序号选词。
            guard reclaim() else { return publish() }
            if engine.state.isComposing || index < engine.candidates(limit: Self.initialCandidates).count {
                engine.select(index)
                publish()
            } else {
                let words = idleCandidates()
                guard words.indices.contains(index) else { return }
                engine.clear()
                publish(fallback: .insert(words[index]))
            }
        }
    }

    /// 没有输入时的候选：先是联想词，后面补常用字词，与原生键盘一样始终有内容。
    private func idleCandidates() -> [String] {
        let predicted = engine.candidates(limit: Self.initialCandidates)
        return predicted + commonWords.filter { !predicted.contains($0) }
    }

    private static let commonWords = [
        "我", "你", "不", "这", "有", "没", "怎么", "还", "在", "是", "好", "他", "那", "就", "都", "一",
        "也", "可以", "什么", "今天", "我们", "现在", "要", "去", "来", "想", "知道", "看", "说", "给",
        "没有", "谢谢", "明天", "因为", "如果", "但是", "然后", "已经", "可能", "应该",
    ]

    /// 9 键选定一个音节，只保留读音相符的候选。
    func choosePinyin(_ syllable: String) {
        queue.async { [self] in
            if let next = NinePinyin.applying(syllable, input: engine.input, preedit: engine.state.preedit) { engine.input = next }
            publish()
        }
    }

    func clear() {
        queue.async { [self] in
            engine.clear()
            publish()
        }
    }

    func loadCandidates(from start: Int, limit: Int, completion: @escaping ([String]) -> Void) {
        queue.async { [self] in
            let items = engine.state.isComposing ? engine.candidates(from: start, limit: limit) : []
            DispatchQueue.main.async { completion(items) }
        }
    }

    private func publish(fallback: Fallback = .none) {
        var update = Update(isReady: engine.isOpen, commit: engine.takeCommit(), fallback: fallback, state: engine.state)
        update.candidates = update.state.isComposing ? engine.candidates(limit: Self.initialCandidates) : idleCandidates()
        if isNine, update.state.isComposing {
            update.pinyin = NinePinyin.choices(input: engine.input, preedit: update.state.preedit)
        }
        DispatchQueue.main.async { self.onUpdate(update) }
    }
}
