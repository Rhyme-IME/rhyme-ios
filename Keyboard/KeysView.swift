import UIKit

/// 显示一页按键并处理触控。
final class KeysView: UIView {
    private enum Timing {
        static let repeatDelay = 0.5
        static let repeatInterval = 0.1
        static let cursorDelay = 0.5
        /// 移动光标时，手指每滑过这段距离移动一个字符。
        static let cursorStep: CGFloat = 9
    }

    private struct Tracking {
        var index: Int
        /// 按下时已经执行，抬起时不再执行。
        var fired: Bool
    }

    var onAction: (KeyAction) -> Void = { _ in }
    var onMoveCursor: (Int) -> Void = { _ in }
    /// 手指按下时触发，用于按键音和触感。
    var onPress: (KeyAction) -> Void = { _ in }

    private let style: KeyStyle
    private var keys: [PlacedKey] = []
    private var views: [KeyView] = []
    private var tracking: [UITouch: Tracking] = [:]
    private var timer: Timer?
    private var cursor: (touch: UITouch, x: CGFloat)?

    init(style: KeyStyle) {
        self.style = style
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ keys: [PlacedKey]) {
        guard keys != self.keys else { return }
        // 按键数量不变时（例如切换大小写）复用视图，正在按住的手指继续有效。
        if keys.count != views.count {
            cancelAll()
            views.forEach { $0.removeFromSuperview() }
            views = keys.map { _ in KeyView(style: style) }
            views.forEach(addSubview)
        }
        self.keys = keys
        for (view, placed) in zip(views, keys) {
            view.frame = placed.frame
            view.key = placed.key
            view.onActivate = { [weak self] in self?.onAction(placed.key.action) }
        }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { cancelAll() }
    }

    // MARK: 触控

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard cursor == nil else { return }
        for touch in touches {
            guard let index = nearestKey(to: touch.location(in: self)) else { continue }
            // 快速打字时下一指常在上一指抬起前按下，先让上一个键生效，保证顺序。
            finishPending()
            press(touch, index)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let point = touch.location(in: self)
            if let cursor, cursor.touch == touch {
                let steps = Int((point.x - cursor.x) / Timing.cursorStep)
                if steps != 0 {
                    self.cursor?.x += CGFloat(steps) * Timing.cursorStep
                    onMoveCursor(steps)
                }
                continue
            }
            guard var state = tracking[touch], !state.fired, isInput(state.index),
                  let index = nearestKey(to: point), index != state.index, isInput(index) else { continue }
            views[state.index].isPressed = false
            views[index].isPressed = true
            state.index = index
            tracking[touch] = state
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let movedCursor = cursor?.touch == touch
            guard let state = release(touch), !state.fired, !movedCursor else { continue }
            // 功能键滑出后抬起视为取消。
            let inside = nearestKey(to: touch.location(in: self)) == state.index
            if isInput(state.index) || inside { onAction(keys[state.index].key.action) }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touches.forEach { release($0) }
    }

    private func press(_ touch: UITouch, _ index: Int) {
        let action = keys[index].key.action
        views[index].isPressed = true
        let firesOnPress = action == .backspace || action == .shift
        tracking[touch] = Tracking(index: index, fired: firesOnPress)
        onPress(action)

        switch action {
        case .backspace:
            schedule(after: Timing.repeatDelay) { [weak self] in self?.startRepeating(action) }
        case .space:
            schedule(after: Timing.cursorDelay) { [weak self] in
                guard let self, tracking[touch] != nil else { return }
                cursor = (touch, touch.location(in: self).x)
            }
        default:
            break
        }
        // 放在最后：执行动作可能换页，换页会清空触控状态。
        if firesOnPress { onAction(action) }
    }

    private func finishPending() {
        for (touch, state) in tracking where !state.fired {
            release(touch)
            onAction(keys[state.index].key.action)
        }
    }

    @discardableResult
    private func release(_ touch: UITouch) -> Tracking? {
        guard let state = tracking.removeValue(forKey: touch) else { return nil }
        views[state.index].isPressed = false
        if cursor?.touch == touch { cursor = nil }
        let action = keys[state.index].key.action
        if action == .backspace || action == .space { stopTimer() }
        return state
    }

    private func cancelAll() {
        tracking.keys.forEach { release($0) }
        cursor = nil
        stopTimer()
    }

    private func schedule(after delay: TimeInterval, _ body: @escaping () -> Void) {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in body() }
    }

    private func startRepeating(_ action: KeyAction) {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: Timing.repeatInterval, repeats: true) { [weak self] _ in
            self?.onPress(action)
            self?.onAction(action)
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func isInput(_ index: Int) -> Bool {
        if case .character = keys[index].key.action { true } else { false }
    }

    /// 按键之间的空隙归最近的键，避免点在缝隙里没有反应。
    private func nearestKey(to point: CGPoint) -> Int? {
        keys.indices.min { distance(point, keys[$0].frame) < distance(point, keys[$1].frame) }
    }

    private func distance(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return dx * dx + dy * dy
    }
}

private final class KeyView: UIView {
    var onActivate: () -> Void = {}
    var isPressed = false { didSet { if isPressed != oldValue { updateBackground() } } }
    var key: Key? { didSet { if key != oldValue { updateContent() } } }

    private let style: KeyStyle
    private let label = UILabel()
    private let icon = UIImageView()
    private let badge = UILabel()
    private var metrics = KeyStyle.TextMetrics(size: 22, baseline: 28)

    init(style: KeyStyle) {
        self.style = style
        super.init(frame: .zero)
        // 触控统一由 KeysView 处理。
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
        layer.cornerRadius = style.cornerRadius
        layer.cornerCurve = .continuous
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        icon.contentMode = .center
        icon.preferredSymbolConfiguration = style.symbolConfiguration
        addSubview(label)
        badge.font = .systemFont(ofSize: 13)
        badge.textColor = style.badgeForeground
        addSubview(icon)
        addSubview(badge)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 原生按基线对齐，直接居中会偏低约 2pt。
        let offset = (bounds.height - KeyStyle.referenceHeight) / 2
        label.frame = CGRect(x: 2 + metrics.dx, y: metrics.baseline + offset - label.font.ascender + 1.0 / 3, width: bounds.width - 4, height: label.font.lineHeight)
        let size = badge.intrinsicContentSize
        badge.frame = CGRect(x: bounds.maxX - 5 - size.width, y: bounds.maxY - 2.5 - size.height, width: size.width, height: size.height)
        icon.frame = bounds
    }

    override func accessibilityActivate() -> Bool {
        onActivate()
        return true
    }

    private func updateContent() {
        guard let key else { return }
        let color = key.role == .prominent ? style.prominentForeground : style.foreground
        label.textColor = color
        icon.tintColor = color
        switch key.face {
        case .text(let text):
            metrics = style.textMetrics(key, text)
            label.font = .systemFont(ofSize: metrics.size, weight: KeyStyle.fontWeight)
            label.text = metrics.glyph ?? text
            icon.image = nil
            accessibilityLabel = key.spokenName ?? text
        case .symbol(let name):
            label.text = nil
            icon.image = UIImage(systemName: name)
            accessibilityLabel = key.spokenName
        }
        badge.text = key.badge
        setNeedsLayout()
        updateBackground()
    }

    private func updateBackground() {
        guard let key else { return }
        backgroundColor = style.background(key, pressed: isPressed)
    }
}
