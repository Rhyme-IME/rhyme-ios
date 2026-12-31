import OSLog
import UIKit

final class KeyboardViewController: UIInputViewController {
    private var session: InputSession?
    private var settings = KeyboardSettings()
    private var page = KeyboardPage.letters
    private var isEnglish = false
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
    /// 切换键盘时系统会重建控制器，所以保存在进程内。
    private static var hostPadding = HostPadding()
    private static weak var current: KeyboardViewController?
    private var isCurrent: Bool { Self.current === self }
    private var isVisible = false
    private lazy var haptics = UIImpactFeedbackGenerator(style: .light, view: view)

    // MARK: 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        message.font = .systemFont(ofSize: 14)
        message.textColor = .secondaryLabel
        message.textAlignment = .center
        message.numberOfLines = 2
        // 视图里没有自动布局的子视图时，系统会忽略高度约束，把键盘撑到约 460pt。
        // 所以用一个贴满四边的容器承载内容，容器内部仍手动布局。
        content.translatesAutoresizingMaskIntoConstraints = false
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
        keysView.onMoveCursor = { [weak self] in self?.textDocumentProxy.adjustTextPosition(byCharacterOffset: $0) }
        keysView.onCursorModeChange = { [weak self] in
            self?.candidateBar.isHidden = $0
            self?.pinyinBar.isHidden = $0
        }
        keysView.onPress = { [weak self] _ in
            UIDevice.current.playInputClick()
            guard let self, settings.haptics, hasFullAccess else { return }
            haptics.impactOccurred()
            haptics.prepare()
        }
        candidateBar.onSelect = { [weak self] in self?.session?.select($0) }
        candidateBar.onToggle = { [weak self] in
            guard let self else { return }
            setCandidatesExpanded(!candidateBar.isExpanded)
        }
        candidateBar.onNeedMore = { [weak self] start in
            self?.session?.loadCandidates(from: start, limit: 50) { self?.candidateBar.append($0, from: start) }
        }

        let center = NotificationCenter.default
        #if DEBUG
        for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardDidChangeFrameNotification] {
            center.addObserver(self, selector: #selector(reportFrame(_:)), name: name, object: nil)
        }
        #endif
        center.addObserver(self, selector: #selector(stopSession), name: .NSExtensionHostDidEnterBackground, object: nil)
        center.addObserver(self, selector: #selector(returnToForeground), name: .NSExtensionHostWillEnterForeground, object: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        Self.current = self
        isVisible = true
        Self.hostPadding.appear(height: view.bounds.height)
        log("appear")
        #if DEBUG
        Diagnostics.reportNotifications("出现")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, isVisible, isCurrent else { return }
            Diagnostics.dump(self, padding: Self.hostPadding.value)
        }
        #endif
        updateHeight()
        startSession()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isVisible = false
        // 收起键盘时，视图脱离窗口后还会再收到一次；切换键盘和退到后台时不会。
        if isCurrent {
            if view.window == nil { Self.hostPadding.dismiss() } else { Self.hostPadding.disappear() }
        }
        log("disappear")
        #if DEBUG
        Diagnostics.reportNotifications("消失")
        #endif
        stopSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if isVisible && isCurrent {
            Self.hostPadding.layout(size: view.bounds.size, own: metrics.totalHeight, document: documentIdentifier)
        }
        log("layout")
        updateHeight()
        let metrics = metrics
        // 横屏时原生键盘不占满屏幕，左右在安全区之外再各留 13pt。
        let side = metrics.isLandscape && view.safeAreaInsets.left > 0 ? view.safeAreaInsets.left + 13 : 0
        let width = view.bounds.width - side * 2
        candidateBar.rowHeight = metrics.candidateHeight
        candidateBar.headerHeight = metrics.candidateHeaderHeight
        let top = metrics.pinyinRowHeight
        pinyinBar.isHidden = top == 0
        pinyinBar.frame = CGRect(x: side, y: 0, width: width, height: top)
        candidateBar.frame = CGRect(x: side, y: top, width: width, height: candidateBar.isExpanded ? metrics.totalHeight - top : metrics.candidateHeaderHeight)
        message.frame = CGRect(x: 12, y: top, width: view.bounds.width - 24, height: metrics.candidateHeaderHeight)
        keysView.frame = CGRect(x: side, y: top + metrics.candidateHeaderHeight, width: width, height: metrics.keysHeight)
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

    /// 键盘高度由系统和扩展共同决定，出错时只能从日志里看到变化过程。
    private func log(_ event: String) {
        #if DEBUG
        let accessible = UIAccessibility.convertToScreenCoordinates(view.bounds, in: view).minY
        Logger(subsystem: "dev.sor85.rime", category: "layout").notice("""
            \(event, privacy: .public) 高 \(self.view.bounds.height) 目标 \(self.metrics.totalHeight) 留白 \(Self.hostPadding.value) \
            安全区 \(self.view.safeAreaInsets.top) 文档 \(self.documentIdentifier?.uuidString.prefix(8) ?? "无", privacy: .public) \
            无障碍顶 \(accessible)
            """)
        #endif
    }

    #if DEBUG
    @objc private func reportFrame(_ note: Notification) {
        guard isCurrent, let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        Logger(subsystem: "dev.sor85.rime", category: "layout").notice("系统键盘顶 \(frame.minY) 高 \(frame.height)")
    }
    #endif

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate { _ in self.updateHeight() }
    }

    /// 输入框变化后，回车键的文字和颜色可能不同。
    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        reloadKeys()
    }

    private var metrics: KeyboardMetrics {
        if view.window?.windowScene?.effectiveGeometry.interfaceOrientation.isLandscape == true { return .landscape }
        var metrics: KeyboardMetrics = settings.layout == .nine && !isEnglish && page != .symbols ? .ninePortrait : .portrait
        metrics.hostPadding = Self.hostPadding.value
        // 有主屏幕按钮的机型，键盘下方没有系统的地球键区域，末行要与屏幕底边留出距离。
        if needsInputModeSwitchKey { metrics.insets.bottom = 3 }
        return metrics
    }

    /// 没有宿主时这个属性实际为空，直接读取会崩溃。
    private var documentIdentifier: UUID? {
        guard let proxy = textDocumentProxy as? NSObject, proxy.responds(to: #selector(getter: UITextDocumentProxy.documentIdentifier)) else { return nil }
        return proxy.value(forKey: "documentIdentifier") as? UUID
    }

    // MARK: 引擎

    @objc private func startSession() {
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
        self.session = session
        if settings.haptics { haptics.prepare() }
        session.start(schema: settings.layout.schema)
        if isEnglish { session.setASCIIMode(true) }
        relayout()
    }

    @objc private func returnToForeground() {
        // iOS 27 返回前台时会重建控制器，通知到达时新旧控制器都不可见，所以留白不能等到可见时才记录。
        Self.hostPadding.returnToForeground()
        log("foreground")
        // 不可见的控制器可能是切换键盘后还没有释放的旧控制器，不能再占用引擎。
        guard isVisible else { return }
        startSession()
    }

    @objc private func stopSession() {
        guard let session else { return }
        self.session = nil
        session.stop()
        clearMarkedText()
        isComposing = false
        pinyin = []
        pinyinBar.show([])
        candidateBar.show([])
        setCandidatesExpanded(false)
    }

    private func setCandidatesExpanded(_ expanded: Bool) {
        candidateBar.isExpanded = expanded
        keysView.isHidden = expanded
        view.setNeedsLayout()
    }

    private func apply(_ update: InputSession.Update) {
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
        candidateBar.show(update.candidates)
        if update.candidates.isEmpty { setCandidatesExpanded(false) }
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
            if page == .letters, !isEnglish, let character = text.first {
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
        case .toggleLanguage:
            isEnglish.toggle()
            isShifted = false
            page = .letters
            session?.setASCIIMode(isEnglish)
            relayout()
        }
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
            layout: settings.layout, page: page, isEnglish: isEnglish, isShifted: isShifted,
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
