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
        var commit: String?
        var fallback = Fallback.none
        var state = RimeState()
        var candidates: [RimeCandidateItem] = []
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

    /// 新旧两个键盘控制器会短暂同时存在，必须共用一个队列，否则会并发调用 librime 而崩溃。
    private static let queue = DispatchQueue(label: "rime.input", qos: .userInteractive)
    private var queue: DispatchQueue { Self.queue }
    private let engine: RimeEngine
    private var isNine = false

    init(storage: Storage) {
        engine = RimeEngine(sharedDirectory: storage.sharedSupport, userDirectory: storage.user)
    }

    /// 控制器可能没有调用 `stop` 就被释放，引擎仍要在队列上关闭。
    deinit {
        Self.queue.async { [engine] in engine.close() }
    }

    func start(schema: String) {
        queue.async { [self] in
            do {
                try engine.open(schema: schema)
                isNine = schema == KeyboardSettings.Layout.nine.schema
                publish()
            } catch {
                DispatchQueue.main.async { self.onFailure(error) }
            }
        }
    }

    /// 同步等待引擎关闭：扩展随时可能被挂起，挂起时不能还持有词库文件锁。
    func stop() {
        queue.sync { engine.close() }
    }

    func send(_ key: Int32, fallback: Fallback) {
        queue.async { [self] in
            if isNine, key == Key.backspace,
               let digits = NinePinyin.revertingLetters(input: engine.input, preedit: engine.state.preedit) {
                engine.input = digits
            }
            let handled = engine.process(key: key)
            publish(fallback: handled ? .none : fallback)
        }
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
            publish(fallback: .insert(text))
        }
    }

    func select(_ index: Int) {
        queue.async { [self] in
            engine.select(index)
            publish()
        }
    }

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

    func setASCIIMode(_ enabled: Bool) {
        queue.async { [self] in
            engine.clear()
            engine.setOption("ascii_mode", enabled)
            publish()
        }
    }

    func loadCandidates(from start: Int, limit: Int, completion: @escaping ([RimeCandidateItem]) -> Void) {
        queue.async { [self] in
            let items = engine.candidates(from: start, limit: limit)
            DispatchQueue.main.async { completion(items) }
        }
    }

    private func publish(fallback: Fallback = .none) {
        var update = Update(commit: engine.takeCommit(), fallback: fallback, state: engine.state)
        update.candidates = engine.candidates(limit: Self.initialCandidates)
        if isNine, update.state.isComposing {
            update.pinyin = NinePinyin.choices(input: engine.input, preedit: update.state.preedit)
        }
        DispatchQueue.main.async { self.onUpdate(update) }
    }
}
