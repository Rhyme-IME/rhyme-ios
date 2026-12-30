import UIKit

/// 9 键候选栏上方的一行音节，点选后只保留对应读音的候选。
final class PinyinBar: UIScrollView {
    var onSelect: (String) -> Void = { _ in }

    private let foreground: UIColor
    private let line = UIView()
    private var buttons: [UIButton] = []
    private var items: [String] = []

    init(foreground: UIColor, line color: UIColor) {
        self.foreground = foreground
        super.init(frame: .zero)
        showsHorizontalScrollIndicator = false
        hideEdgeEffects()
        line.backgroundColor = color
        addSubview(line)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ items: [String]) {
        guard items != self.items else { return }
        self.items = items
        buttons.forEach { $0.removeFromSuperview() }
        buttons = items.map { item in
            let button = UIButton(type: .system)
            button.setTitle(item, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 17, weight: KeyStyle.fontWeight)
            button.tintColor = foreground
            button.accessibilityLabel = "拼音 \(item)"
            button.addAction(UIAction { [weak self] _ in self?.onSelect(item) }, for: .touchUpInside)
            addSubview(button)
            return button
        }
        contentOffset = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        var x: CGFloat = 0
        for button in buttons {
            // 原生每项至少 40pt 宽，较长的音节左右各留 12pt。按钮自带内边距，所以按文字宽度计算。
            let width = max(40, (button.titleLabel?.intrinsicContentSize.width ?? 0) + 24)
            button.frame = CGRect(x: x, y: 0, width: width, height: bounds.height)
            x += width
        }
        contentSize = CGSize(width: x, height: bounds.height)
        // 分隔线始终横贯整行，不随内容滚动。
        line.frame = CGRect(x: contentOffset.x, y: bounds.height - 1.0 / 3, width: bounds.width, height: 1.0 / 3)
    }
}

extension UIScrollView {
    /// iOS 27 会虚化贴着键盘边缘的滚动内容，候选字会因此看不清。
    func hideEdgeEffects() {
        [topEdgeEffect, bottomEdgeEffect, leftEdgeEffect, rightEdgeEffect].forEach { $0.isHidden = true }
    }
}
