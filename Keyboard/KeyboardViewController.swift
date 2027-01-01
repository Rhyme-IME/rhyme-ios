import OSLog
import RimeSync
import UIKit

final class KeyboardViewController: UIInputViewController {
    private var session: InputSession?
    private var settings = KeyboardSettings()
    private var page = KeyboardPage.letters
    private var isShifted = false
    private var hasMarkedText = false
    private var isComposing = false
    private var pinyin: [String] = []
    /// 标点键刚上屏的标点，紧接着再点时替换它。
    private var lastPunctuation: Int?

    private let keysView = KeysView(style: .system)
    private let candidateBar = CandidateBar(style: .system)
    private let pinyinBar = PinyinBar(foreground: CandidateBar.Style.system.foreground, line: CandidateBar.Style.system.gridLine)
    private let message = UILabel()
    private let content = UIView()
    private var height: NSLayoutConstraint?
    private var isVisible = false
    private var trackpad: TrackpadGesture?
    /// 本进程里还没释放的控制器，用来判断前后台通知属于哪一个。
    private static let controllers = NSHashTable<KeyboardViewController>.weakObjects()
    /// 关闭震动时为空。每次弹出键盘时按设置重新创建。
    private var haptics: KeyHaptics?

    // MARK: 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        Self.controllers.add(self)
        message.font = .systemFont(ofSize: 14)
        message.textColor = .secondaryLabel
        message.textAlignment = .center
        message.numberOfLines = 2
        // 视图里没有自动布局的子视图时，系统会忽略高度约束，把键盘撑到约 460pt。
        // 所以用一个贴满四边的容器承载内容，容器内部仍手动布局。
        content.translatesAutoresizingMaskIntoConstraints = false
        content.backgroundColor = .touchable
        content.accessibilityIdentifier = "rime.keyboard.content"
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.topAnchor),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        [pinyinBar, candidateBar, message, keysView].forEach(content.addSubview)
        pinyinBar.onSelect = { [weak self] in self?.session?.choosePinyin($0) }

        keysView.onAction = { [weak self] in self?.perform($0) }
        keysView.onCursor = { [weak self] in self?.moveCursor($0) }
        keysView.onCursorModeChange = { [weak self] active in
            self?.candidateBar.isHidden = active
            self?.pinyinBar.isHidden = active
            if active { self?.playHaptic() }
        }
        keysView.onPress = { [weak self] _ in
            UIDevice.current.playInputClick()
            self?.playHaptic()
        }
        candidateBar.onSelect = { [weak self] in
            self?.lastPunctuation = nil
            self?.session?.select($0)
        }
        candidateBar.onToggle = { [weak self] in
            guard let self else { return }
            setCandidatesExpanded(!candidateBar.isExpanded, animated: true)
        }
        candidateBar.onNeedMore = { [weak self] start in
            self?.session?.loadCandidates(from: start, limit: 50) { self?.candidateBar.append($0, from: start) }
        }

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(hostDidEnterBackground(_:)), name: .NSExtensionHostDidEnterBackground, object: nil)
        center.addObserver(self, selector: #selector(hostWillEnterForeground), name: .NSExtensionHostWillEnterForeground, object: nil)
    }

    private func playHaptic() {
        guard hasFullAccess else { return }
        haptics?.play()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isVisible = true
        log("appear")
        updateHeight()
        startSession()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 系统在窗口上装有屏幕边缘手势，会推迟甚至吞掉靠边按键的触摸。
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
        observeAppSwitch()
    }

    // 只观察窗口已有的底边手势，不在按键上新增会争抢触摸的识别器。
    private let bottomPans = NSHashTable<UIScreenEdgePanGestureRecognizer>.weakObjects()
    private var requestedDismissal = false

    private func observeAppSwitch() {
        stopObservingAppSwitch()
        requestedDismissal = false
        guard settings.dismissOnAppSwitch, let window = view.window else { return }
        for case let pan as UIScreenEdgePanGestureRecognizer in window.gestureRecognizers ?? [] where pan.edges.contains(.bottom) {
            bottomPans.add(pan)
            pan.addTarget(self, action: #selector(bottomPanBegan(_:)))
        }
        // 底部系统区域不一定把手势交给扩展。仅处理当前宿主，避免收起另一个 App 的键盘。
        guard let context = extensionContext else { return }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(hostResigning(_:)), name: .NSExtensionHostWillResignActive, object: context)
        center.addObserver(self, selector: #selector(hostActive(_:)), name: .NSExtensionHostDidBecomeActive, object: context)
    }

    @objc private func hostResigning(_ notification: Notification) { requestDismissal() }
    @objc private func hostActive(_ notification: Notification) { requestedDismissal = false }

    private func stopObservingAppSwitch() {
        NotificationCenter.default.removeObserver(self, name: .NSExtensionHostWillResignActive, object: nil)
        NotificationCenter.default.removeObserver(self, name: .NSExtensionHostDidBecomeActive, object: nil)
        for pan in bottomPans.allObjects { pan.removeTarget(self, action: #selector(bottomPanBegan(_:))) }
        bottomPans.removeAllObjects()
    }

    @objc private func bottomPanBegan(_ pan: UIScreenEdgePanGestureRecognizer) {
        guard pan.state == .began, pan.velocity(in: view).y < 0 else { return }
        requestDismissal()
    }

    private func requestDismissal() {
        guard settings.dismissOnAppSwitch, isVisible, viewIfLoaded?.window != nil, !requestedDismissal else { return }
        requestedDismissal = true
        dismissKeyboard()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopObservingAppSwitch()
        isVisible = false
        log("disappear")
        stopSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateHeight()
        let metrics = metrics
        // 横屏时原生键盘不占满屏幕，左右在安全区之外再各留 13pt。
        let side = metrics.isLandscape && view.safeAreaInsets.left > 0 ? view.safeAreaInsets.left + 13 : 0
        let width = view.bounds.width - side * 2
        candidateBar.rowHeight = metrics.candidateHeight
        let top = metrics.pinyinHeight
        pinyinBar.isHidden = top == 0
        pinyinBar.frame = CGRect(x: side, y: 0, width: width, height: top)
        candidateBar.frame = CGRect(x: side, y: top, width: width, height: metrics.totalHeight - top)
        message.frame = CGRect(x: 12, y: top, width: view.bounds.width - 24, height: metrics.candidateHeight)
        keysView.frame = CGRect(x: side, y: top + metrics.candidateHeight, width: width, height: metrics.keysHeight)
        reloadKeys()
    }

    private func updateHeight() {
        if let height {
            if height.constant != metrics.totalHeight { height.constant = metrics.totalHeight }
            return
        }
        (view as? UIInputView)?.allowsSelfSizing = true
        let constraint = content.heightAnchor.constraint(equalToConstant: metrics.totalHeight)
        // 系统会临时加自己的高度约束，优先级低一级可避免冲突。
        constraint.priority = UILayoutPriority(999)
        constraint.isActive = true
        height = constraint
    }

    /// 各版本系统发送这些事件的顺序和次数不同，切换 App 出错时要靠日志还原。
    private func log(_ event: String) {
        #if DEBUG
        Logger(subsystem: "dev.sor85.rime", category: "lifecycle").notice("\(event, privacy: .public)")
        #endif
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate { _ in self.updateHeight() }
    }

    /// 输入框变化后，回车键的文字和颜色可能不同。
    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        reloadKeys()
        refreshCursor()
    }

    override func selectionDidChange(_ textInput: (any UITextInput)?) {
        super.selectionDidChange(textInput)
        refreshCursor()
    }

    private var metrics: KeyboardMetrics {
        if view.window?.windowScene?.effectiveGeometry.interfaceOrientation.isLandscape == true { return .landscape }
        var metrics: KeyboardMetrics = settings.layout == .nine && page != .symbols ? .ninePortrait : .portrait
        // 有主屏幕按钮的机型，键盘下方没有系统的地球键区域，末行要与屏幕底边留出距离。
        if needsInputModeSwitchKey { metrics.insets.bottom = 3 }
        return metrics
    }

    // MARK: 引擎

    private func startSession() {
        guard session == nil else { return }
        var storage = Storage.current()
        settings = .load(from: storage)
        if !hasFullAccess {
            // 没有完全访问权限时共享容器只读，改用扩展自己的目录，仍可正常打字。
            let own = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            storage = Storage(sharedSupport: storage.sharedSupport, root: own, isShared: false)
        }
        message.text = nil
        let session = InputSession(storage: storage)
        session.onUpdate = { [weak self, weak session] update in
            guard let self, let session, session === self.session else { return }
            apply(update)
        }
        session.onFailure = { [weak self] in self?.message.text = $0.localizedDescription }
        // 两种记录的格式相同。记录只在本机，不参与同步。
        let log = EventLog(url: storage.keyboardLog)
        session.onEvent = { log.add($0, isFailure: $1) }
        self.session = session
        haptics = settings.haptics ? KeyHaptics(level: settings.hapticLevel, view: view) : nil
        haptics?.prepare()
        log.trim()
        session.start(settings)
        relayout()
        if hasFullAccess { syncClipboard(storage) }
    }

    private var clipboardTask: Task<Void, Never>?
    /// 所有控制器中最近一次的任务。同一时间只能有一个任务读写同步状态。
    private static var lastClipboardTask: Task<Void, Never>?

    /// 键盘弹出期间持续同步剪贴板，收起时由 `stopSession` 取消。
    /// 读取剪贴板时系统可能询问用户，其间会阻塞，所以不能放在主线程。
    private func syncClipboard(_ storage: Storage) {
        guard let group = storage.group else { return }
        let previous = Self.lastClipboardTask
        previous?.cancel()
        let task = Task.detached(priority: .utility) {
            await previous?.value
            guard !Task.isCancelled, let access = ClipboardAccess.load(group: group) else { return }
            let log = EventLog(url: storage.clipboardLog)
            log.trim()
            log.add("键盘弹出，开始同步")
            await access.sync(clipboard: SystemClipboard(), stateURL: storage.clipboardState, log: { log.add($0) }).watch { error in
                ClipboardReport(date: .now, failure: error?.localizedDescription).save(to: storage)
            }
            log.add("键盘收起，停止同步")
        }
        clipboardTask = task
        Self.lastClipboardTask = task
    }

    /// 多个 App 的键盘可能共用一个扩展进程，会互相收到对方的前后台通知。
    /// 认不出来源时按自己的处理：漏掉退到后台的通知，会在挂起时仍持有词库文件锁。
    private func isFromOtherHost(_ notification: Notification) -> Bool {
        guard let context = notification.object as? NSExtensionContext, context !== extensionContext else { return false }
        return Self.controllers.allObjects.contains { $0 !== self && $0.extensionContext === context }
    }

    @objc private func hostWillEnterForeground() {
        log("foreground")
        // 键盘没有收起就切走时，返回后不会再触发 viewWillAppear，要在这里恢复。
        // 不可见的控制器可能是切换键盘后还没有释放的旧控制器，不能再占用引擎。
        if isVisible { startSession() }
    }

    @objc private func hostDidEnterBackground(_ notification: Notification) {
        let isOther = isFromOtherHost(notification)
        log("background 其他 App：\(isOther)")
        if !isOther { stopSession() }
    }

    private func stopSession() {
        clipboardTask?.cancel()
        clipboardTask = nil
        guard let session else { return }
        self.session = nil
        session.stop()
        clearMarkedText()
        isComposing = false
        lastPunctuation = nil
        pinyin = []
        pinyinBar.show([])
        candidateBar.show([], highlightsFirst: false)
        setCandidatesExpanded(false, animated: false)
    }

    private func setCandidatesExpanded(_ expanded: Bool, animated: Bool) {
        guard expanded != candidateBar.isExpanded else { return }
        // 展开时候选盖在淡出的按键上。收起后按键气泡要盖住候选栏，并且立即可以点按。
        content.bringSubviewToFront(expanded ? candidateBar : keysView)
        candidateBar.setExpanded(expanded, animated: animated)
        guard animated else {
            keysView.layer.removeAllAnimations()
            keysView.alpha = expanded ? 0 : 1
            return
        }
        // 原生展开时按键与候选同步淡出，收起时等候选快收完才淡入。
        UIView.animate(
            withDuration: expanded ? CandidateBar.transitionDuration : 0.15, delay: expanded ? 0 : 0.15,
            options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]
        ) { self.keysView.alpha = expanded ? 0 : 1 }
    }

    private func apply(_ update: InputSession.Update) {
        if update.isReady { message.text = nil }
        // 有组字内容时，insertText 会直接替换它。
        if let commit = update.commit, !commit.isEmpty {
            textDocumentProxy.insertText(commit)
            hasMarkedText = false
        }
        if update.state.preedit.isEmpty { clearMarkedText() }
        switch update.fallback {
        case .none: break
        case .insert(let text): textDocumentProxy.insertText(text)
        case .deleteBackward: textDocumentProxy.deleteBackward()
        }
        if !update.state.preedit.isEmpty {
            let text = update.state.preedit
            textDocumentProxy.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0))
            hasMarkedText = true
        }
        keysView.canMoveCursor = !update.state.isComposing
        pinyin = update.pinyin
        pinyinBar.show(update.pinyin)
        if isComposing != update.state.isComposing {
            isComposing = update.state.isComposing
            reloadKeys()
        }
        candidateBar.show(update.candidates, highlightsFirst: update.state.isComposing)
        if !update.state.isComposing { setCandidatesExpanded(false, animated: true) }
    }

    private func clearMarkedText() {
        guard hasMarkedText else { return }
        textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
        textDocumentProxy.unmarkText()
        hasMarkedText = false
    }

    // MARK: 按键

    private static let punctuation = ["，", "。", "？", "！"]

    private func perform(_ action: KeyAction) {
        // 回到前台的通知可能没有送达。按键能按下就说明键盘正在使用，这时必须有会话。
        startSession()
        let previousPunctuation = lastPunctuation
        lastPunctuation = nil
        switch action {
        case .text(let text):
            session?.insert(text)
        case .punctuation:
            let index = previousPunctuation.map { ($0 + 1) % Self.punctuation.count } ?? 0
            if previousPunctuation != nil { textDocumentProxy.deleteBackward() }
            session?.insert(Self.punctuation[index])
            lastPunctuation = index
        case .choosePinyin:
            if let first = pinyin.first { session?.choosePinyin(first) }
        case .character(let text):
            // 数字和符号页直接上屏，否则组字时数字会被引擎当成选词或声调。
            if page == .letters, let character = text.first {
                session?.send(character)
            } else {
                session?.insert(text)
            }
            if isShifted {
                isShifted = false
                reloadKeys()
            }
        case .backspace:
            session?.send(InputSession.Key.backspace, fallback: .deleteBackward)
        case .space:
            session?.send(InputSession.Key.space, fallback: .insert(" "))
        case .enter:
            session?.send(InputSession.Key.enter, fallback: .insert("\n"))
        case .clear:
            session?.clear()
        case .shift:
            isShifted.toggle()
            reloadKeys()
        case .page(let page):
            self.page = page
            isShifted = false
            relayout()
        case .nextKeyboard:
            advanceToNextInputMode()
        }
        if page.returnsToLetters(after: action, layout: settings.layout) {
            page = .letters
            relayout()
        }
    }

    // MARK: 光标

    private func moveCursor(_ event: KeysView.CursorEvent) {
        switch event {
        case .began(let point, let time):
            lastPunctuation = nil
            let font = UIFont.preferredFont(forTextStyle: .body)
            var widths: [Character: CGFloat] = [:]
            trackpad = TrackpadGesture(
                at: point, time: time, keyboardWidth: view.bounds.width, lineHeight: font.lineHeight, context: context
            ) { character in
                if let width = widths[character] { return width }
                let width = character.isNewline ? 0 : (String(character) as NSString).size(withAttributes: [.font: font]).width
                widths[character] = width
                return width
            }
        case .moved(let point, let time):
            adjustCursor(trackpad?.move(to: point, time: time, context: context))
        case .ended(let time):
            let offset = trackpad?.end(time: time)
            trackpad = nil
            adjustCursor(offset)
        }
    }

    /// 宿主 App 移动光标后才会给出后面的文字。
    private func refreshCursor() {
        adjustCursor(trackpad?.refresh(time: ProcessInfo.processInfo.systemUptime, context: context))
    }

    private func adjustCursor(_ offset: Int?) {
        if let offset, offset != 0 { textDocumentProxy.adjustTextPosition(byCharacterOffset: offset) }
    }

    private func context() -> (before: String, after: String) {
        (textDocumentProxy.documentContextBeforeInput ?? "", textDocumentProxy.documentContextAfterInput ?? "")
    }

    /// 9 键与其他页面的高度不同，换页时要连同键盘高度一起更新。
    private func relayout() {
        updateHeight()
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    private func reloadKeys() {
        guard keysView.bounds.width > 0 else { return }
        keysView.show(KeyboardLayout(
            layout: settings.layout, page: page, isShifted: isShifted,
            isComposing: isComposing, returnKey: returnKey, metrics: metrics, width: keysView.bounds.width
        ).keys())
    }

    private var returnKey: Key {
        let title: String? = switch textDocumentProxy.returnKeyType ?? .default {
        case .go: "前往"
        case .search, .google, .yahoo: "搜索"
        case .send: "发送"
        case .next: "下一项"
        case .done: "完成"
        case .join: "加入"
        case .route: "路线"
        case .continue: "继续"
        case .emergencyCall: "紧急呼叫"
        default: nil
        }
        return Key(
            action: .enter, face: title.map(Key.Face.text) ?? .symbol("return"),
            role: title == nil ? .function : .prominent, spokenName: title ?? "换行"
        )
    }
}

/// 让 playInputClick 生效，是否发声仍由系统的“键盘反馈”设置决定。
extension UIInputView: @retroactive UIInputViewAudioFeedback {
    public var enableInputClicksWhenVisible: Bool { true }
}
