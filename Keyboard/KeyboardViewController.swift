import UIKit

final class KeyboardViewController: UIInputViewController {
    private var session: InputSession?
    private var settings = KeyboardSettings()
    private var page = KeyboardPage.letters
    private var isEnglish = false
    private var isShifted = false
    private var hasMarkedText = false

    private let keysView = KeysView(style: .system)
    private let candidateBar = CandidateBar(style: .system)
    private let message = UILabel()
    private var height: NSLayoutConstraint?

    // MARK: 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        message.font = .systemFont(ofSize: 14)
        message.textColor = .secondaryLabel
        message.textAlignment = .center
        message.numberOfLines = 2
        [candidateBar, message, keysView].forEach(view.addSubview)

        keysView.onAction = { [weak self] in self?.perform($0) }
        keysView.onMoveCursor = { [weak self] in self?.textDocumentProxy.adjustTextPosition(byCharacterOffset: $0) }
        keysView.onPress = { _ in UIDevice.current.playInputClick() }
        candidateBar.onSelect = { [weak self] in self?.session?.select($0) }
        candidateBar.onToggle = { [weak self] in
            guard let self else { return }
            setCandidatesExpanded(!candidateBar.isExpanded)
        }
        candidateBar.onNeedMore = { [weak self] start in
            self?.session?.loadCandidates(from: start, limit: 50) { self?.candidateBar.append($0, from: start) }
        }

        // 宿主 App 退到后台时扩展会被挂起，但不会收到 viewWillDisappear。
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(stopSession), name: .NSExtensionHostDidEnterBackground, object: nil)
        center.addObserver(self, selector: #selector(startSession), name: .NSExtensionHostWillEnterForeground, object: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        startSession()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let metrics = metrics
        candidateBar.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: candidateBar.isExpanded ? metrics.totalHeight : metrics.candidateHeight)
        message.frame = CGRect(x: 12, y: 0, width: view.bounds.width - 24, height: metrics.candidateHeight)
        keysView.frame = CGRect(x: 0, y: metrics.candidateHeight, width: view.bounds.width, height: metrics.keysHeight)
        reloadKeys()
    }

    override func updateViewConstraints() {
        super.updateViewConstraints()
        if let height {
            height.constant = metrics.totalHeight
        } else {
            let constraint = view.heightAnchor.constraint(equalToConstant: metrics.totalHeight)
            // 系统会临时加自己的高度约束，优先级低一级可避免冲突。
            constraint.priority = UILayoutPriority(999)
            constraint.isActive = true
            height = constraint
        }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate { _ in self.view.setNeedsUpdateConstraints() }
    }

    /// 输入框变化后，回车键的文字和颜色可能不同。
    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        reloadKeys()
    }

    private var metrics: KeyboardMetrics {
        view.window?.windowScene?.effectiveGeometry.interfaceOrientation.isLandscape == true ? .landscape : .portrait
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
        session.start(schema: settings.layout.schema)
        if isEnglish { session.setASCIIMode(true) }
        reloadKeys()
    }

    @objc private func stopSession() {
        guard let session else { return }
        self.session = nil
        session.stop()
        clearMarkedText()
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

    private func perform(_ action: KeyAction) {
        switch action {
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
            reloadKeys()
        case .toggleLanguage:
            isEnglish.toggle()
            isShifted = false
            page = .letters
            session?.setASCIIMode(isEnglish)
            reloadKeys()
        }
    }

    private func reloadKeys() {
        guard view.bounds.width > 0 else { return }
        keysView.show(KeyboardLayout(
            layout: settings.layout, page: page, isEnglish: isEnglish, isShifted: isShifted,
            returnKey: returnKey, metrics: metrics, width: view.bounds.width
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

// 浅色取自 iOS 27.2 原生键盘的像素。待校准：深色和按下状态还没有采集到，目前是估计值。
private extension KeyStyle {
    static var system: KeyStyle {
        KeyStyle(
            cornerRadius: 8.5,
            symbolConfiguration: UIImage.SymbolConfiguration(pointSize: 19),
            foreground: .label,
            badgeForeground: .dynamic(light: UIColor(white: 0.8, alpha: 1), dark: UIColor(white: 1, alpha: 0.3)),
            prominentForeground: .white,
            background: .dynamic(light: .white, dark: UIColor(white: 1, alpha: 0.3)),
            pressedBackground: .dynamic(light: UIColor(white: 0.68, alpha: 0.5), dark: UIColor(white: 1, alpha: 0.12)),
            prominentBackground: .systemBlue
        )
    }
}

private extension CandidateBar.Style {
    static var system: CandidateBar.Style {
        CandidateBar.Style(
            font: .systemFont(ofSize: 19.5), foreground: .label,
            highlight: .dynamic(light: UIColor(white: 1, alpha: 0.75), dark: UIColor(white: 1, alpha: 0.2)),
            cornerRadius: 9, separator: UIColor(white: 0.5, alpha: 0.35),
            padding: 10, rowHeight: 45, buttonWidth: 45
        )
    }
}

private extension UIColor {
    static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }
}
