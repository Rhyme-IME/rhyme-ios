import UIKit

/// 显示一页按键并处理触控。
final class KeysView: UIView {
    private enum Timing {
        static let repeatDelay = 0.5
        static let repeatInterval = 0.1
    }

    private struct Tracking {
        var index: Int
        /// 按下时已经执行，抬起时不再执行。
        var fired: Bool
        let start: CGPoint
    }

    enum CursorEvent {
        case began(CGPoint, TimeInterval)
        case moved(CGPoint, TimeInterval)
        case ended(TimeInterval)
    }

    var onAction: (KeyAction) -> Void = { _ in }
    /// 长按空格后的手指位置，由外部换算成光标移动。
    var onCursor: (CursorEvent) -> Void = { _ in }
    /// 手指按下时触发，用于按键音和触感。
    var onPress: (KeyAction) -> Void = { _ in }
    var onCursorModeChange: (Bool) -> Void = { _ in }
    /// 组字期间移动光标会打断输入，由外部关闭。
    var canMoveCursor = true

    private let style: KeyStyle
    private var keys: [PlacedKey] = []
    private var views: [KeyView] = []
    private var tracking: [UITouch: Tracking] = [:]
    private var timer: Timer?
    private var lastTouchEnded: TimeInterval = 0
    private var cursor: UITouch? {
        didSet {
            guard (cursor == nil) != (oldValue == nil) else { return }
            views.forEach { $0.isBlank = cursor != nil }
            onCursorModeChange(cursor != nil)
            if let cursor {
                onCursor(.began(cursor.location(in: self), cursor.timestamp))
            } else {
                onCursor(.ended(ProcessInfo.processInfo.systemUptime))
            }
        }
    }
    private let callout: CalloutView

    init(style: KeyStyle) {
        self.style = style
        callout = CalloutView(style: style)
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        // 半透明时若先合成为一张图，键帽的滤镜取不到背后的底色，键帽会消失，直到淡入结束才出现。
        layer.allowsGroupOpacity = false
        callout.isHidden = true
        addSubview(callout)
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
            views.forEach { insertSubview($0, belowSubview: callout) }
        }
        self.keys = keys
        // 横屏的按键矮，原生的文字也按比例缩小。
        // 末行键帽可能被收短，所以看第一行的高度。
        let isShort = (keys.first?.frame.height ?? KeyStyle.referenceHeight) < 40
        for (view, placed) in zip(views, keys) {
            view.frame = placed.frame
            view.scale = isShort ? 0.88 : 1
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
        // Set 没有顺序，同一批到达的触摸要按时间先后处理。
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            // 快速打字时下一指常在上一指抬起前按下，先让上一个键生效，保证顺序。
            // 上一个键可能换页，所以要在它生效之后再查这一指按的是哪个键。
            finishPending()
            if let index = nearestKey(to: touch.location(in: self)) { press(touch, index) }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let point = touch.location(in: self)
            if cursor == touch {
                // 一次回调里可能合并了多次采样，逐个处理才能算准速度。
                for sample in event?.coalescedTouches(for: touch) ?? [touch] {
                    onCursor(.moved(sample.location(in: self), sample.timestamp))
                }
                continue
            }
            guard var state = tracking[touch], !state.fired, isInput(state.index),
                  let index = nearestKey(to: point), index != state.index, isInput(index) else { continue }
            views[state.index].isPressed = false
            views[index].isPressed = true
            showCallout(index)
            state.index = index
            tracking[touch] = state
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            lastTouchEnded = touch.timestamp
            let movedCursor = cursor == touch
            guard let state = release(touch), !state.fired, !movedCursor else { continue }
            // 功能键滑出后抬起视为取消。
            let inside = nearestKey(to: touch.location(in: self)) == state.index
            if isInput(state.index) || inside { onAction(keys[state.index].key.action) }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        // 快速打字时系统可能把触摸判成手势而取消。手指确实按下过，字符键照常生效，否则会漏字母。
        for touch in touches {
            guard let state = release(touch), !state.fired, window != nil, isInput(state.index) else { continue }
            onAction(keys[state.index].key.action)
        }
    }

    private func press(_ touch: UITouch, _ index: Int) {
        let action = keys[index].key.action
        views[index].isPressed = true
        showCallout(index)
        let firesOnPress = action == .backspace || action == .shift
        tracking[touch] = Tracking(index: index, fired: firesOnPress, start: touch.location(in: self))
        onPress(action)

        switch action {
        case .backspace:
            schedule(after: Timing.repeatDelay) { [weak self] in self?.startRepeating(action) }
        case .space:
            schedule(after: TrackpadGesture.holdDelay(idle: touch.timestamp - lastTouchEnded)) { [weak self] in
                guard let self, canMoveCursor, let start = tracking[touch]?.start else { return }
                let point = touch.location(in: self)
                guard hypot(point.x - start.x, point.y - start.y) <= TrackpadGesture.holdSlop else { return }
                cursor = touch
            }
        default:
            break
        }
        // 放在最后：执行动作可能换页，换页会清空触控状态。
        if firesOnPress { onAction(action) }
    }

    private func finishPending() {
        // 执行动作可能换页并清空触控状态，所以每次重新取。
        while let (touch, state) = tracking.first(where: { !$0.value.fired }) {
            let action = keys[state.index].key.action
            release(touch)
            onAction(action)
        }
    }

    @discardableResult
    private func release(_ touch: UITouch) -> Tracking? {
        guard let state = tracking.removeValue(forKey: touch) else { return nil }
        views[state.index].isPressed = false
        callout.isHidden = true
        if cursor == touch { cursor = nil }
        let action = keys[state.index].key.action
        if action == .backspace || action == .space { stopTimer() }
        return state
    }

    private func cancelAll() {
        tracking.keys.forEach { release($0) }
        cursor = nil
        stopTimer()
    }

    private func showCallout(_ index: Int) {
        guard let text = keys[index].key.calloutText else {
            callout.isHidden = true
            return
        }
        callout.show(text, above: keys[index].frame, in: bounds.width, top: -frame.minY)
        callout.isHidden = false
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
        keys.indices.min { distance(point, keys[$0].touchFrame) < distance(point, keys[$1].touchFrame) }
    }

    private func distance(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return dx * dx + dy * dy
    }
}

/// 按下字符键时显示在按键上方的放大字符。
private final class CalloutView: UIView {
    private let style: KeyStyle
    private let label = UILabel()

    init(style: KeyStyle) {
        self.style = style
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = style.calloutBackground
        layer.cornerRadius = 13.5
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.12
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 2)
        label.textAlignment = .center
        label.textColor = style.foreground
        label.font = KeyStyle.font(ofSize: 37.75)
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.4
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// - Parameter top: 可绘制区域的上边界。键盘扩展画不到自己的视图之外，
    ///   第一行的气泡会比原生矮一截，底边保持不变。
    func show(_ text: String, above key: CGRect, in width: CGFloat, top: CGFloat) {
        let size = CGSize(width: key.width + 24, height: 66.33)
        let x = min(max(key.midX - size.width / 2, 0), width - size.width)
        let bottom = key.minY - 2.33
        let y = max(bottom - size.height, top)
        frame = CGRect(x: x, y: y, width: size.width, height: bottom - y)
        label.text = text
        let baseline = bounds.height - 19.67
        label.frame = CGRect(x: 2, y: baseline - label.font.ascender, width: size.width - 4, height: label.font.lineHeight)
    }
}

/// 按指定基线绘制键帽文字。
///
/// UILabel 遇到中文后备字体时行高会变，基线随之偏移约 1pt，所以自己绘制。
private final class GlyphView: UIView {
    var text: NSAttributedString? { didSet { setNeedsDisplay() } }
    var kern: CGFloat = 0 { didSet { setNeedsDisplay() } }
    /// 文字水平中心和基线的位置。
    var origin = CGPoint.zero { didSet { if origin != oldValue { setNeedsDisplay() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard let text else { return }
        // 字距也会加在最后一个字之后，居中时要去掉。
        let width = text.size().width - kern
        // 不带 usesLineFragmentOrigin 时，矩形的原点就是基线起点。
        text.draw(with: CGRect(x: origin.x - width / 2, y: origin.y, width: 0, height: 0), options: [], context: nil)
    }
}

private final class KeyView: UIView {
    var onActivate: () -> Void = {}
    var isPressed = false { didSet { if isPressed != oldValue { updateBackground() } } }
    var isBlank = false {
        didSet {
            guard isBlank != oldValue else { return }
            [label, icon, badge].forEach { $0.isHidden = isBlank }
            updateBackground()
        }
    }
    var scale: CGFloat = 1 { didSet { if scale != oldValue { updateContent() } } }
    var key: Key? { didSet { if key != oldValue { updateContent() } } }

    private let style: KeyStyle
    /// 滤镜会作用于整个子树，所以底色要与文字分开。
    private let fill = KeyFillView()
    private let label = GlyphView()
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
        fill.layer.cornerRadius = style.cornerRadius
        addSubview(fill)
        icon.contentMode = .center
        icon.preferredSymbolConfiguration = style.symbolConfiguration
        addSubview(label)
        badge.font = .systemFont(ofSize: 13.5)
        badge.textColor = style.badgeForeground
        addSubview(icon)
        addSubview(badge)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 基线是相对参考键高量得的，键帽高度不同时保持与中心的距离。
        let reference = key?.isNine == true ? KeyStyle.nineReferenceHeight : KeyStyle.referenceHeight
        fill.frame = bounds
        label.frame = bounds
        label.origin = CGPoint(x: bounds.midX + metrics.dx, y: bounds.midY + (metrics.baseline - reference / 2) * scale)
        let size = badge.intrinsicContentSize
        badge.frame = CGRect(x: bounds.maxX - 5 - size.width, y: bounds.maxY - 7 - badge.font.ascender, width: size.width, height: size.height)
        icon.frame = bounds
    }

    override func accessibilityActivate() -> Bool {
        onActivate()
        return true
    }

    private func updateContent() {
        guard let key else { return }
        let color = key.role == .prominent ? style.prominentForeground : style.foreground
        icon.tintColor = color
        switch key.face {
        case .text(let text):
            metrics = style.textMetrics(key, text)
            label.text = NSAttributedString(string: metrics.glyph ?? text, attributes: [
                .kern: metrics.kern, .font: metrics.font(scale: scale), .foregroundColor: color,
            ])
            label.kern = metrics.kern
            icon.image = nil
            accessibilityLabel = key.spokenName ?? text
        case .symbol(let name):
            label.text = nil
            // 原生 9 键的图标比 26 键大。
            icon.preferredSymbolConfiguration = key.isNine ? .init(pointSize: 22, weight: .light) : style.symbolConfiguration
            icon.image = UIImage(systemName: name)
            accessibilityLabel = key.spokenName
        }
        badge.text = key.badge
        setNeedsLayout()
        updateBackground()
    }

    private func updateBackground() {
        guard let key else { return }
        fill.backgroundColor = isBlank ? style.cursorBackground : style.background(key, pressed: isPressed)
        fill.isPlain = !isBlank && !isPressed && key.role != .prominent
        // 原生按住删除键时图标变为实心。
        if key.action == .backspace, case .symbol(let name) = key.face {
            icon.image = UIImage(systemName: isPressed ? name + ".fill" : name)
        }
    }
}
