import UIKit

/// 候选栏。收起时横向滚动，展开后占满键盘并纵向滚动。
final class CandidateBar: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    struct Style {
        var font: UIFont
        var foreground: UIColor
        var highlight: UIColor
        var cornerRadius: CGFloat
        var separator: UIColor
        /// 候选文字左右各留的空白。
        var padding: CGFloat
        var rowHeight: CGFloat
        /// 右侧展开按钮的宽度。
        var buttonWidth: CGFloat
    }

    var isExpanded = false {
        didSet {
            guard isExpanded != oldValue else { return }
            layout.scrollDirection = isExpanded ? .vertical : .horizontal
            collection.setContentOffset(.zero, animated: false)
            updateButton()
            setNeedsLayout()
        }
    }
    var onToggle: () -> Void = {}

    var onSelect: (Int) -> Void = { _ in }
    /// 滚动接近末尾时请求更多候选，参数是已有数量。
    var onNeedMore: (Int) -> Void = { _ in }

    private let style: Style
    private let layout = UICollectionViewFlowLayout()
    private let collection: UICollectionView
    private let button = UIButton(type: .system)
    private let separator = UIView()
    private var items: [RimeCandidateItem] = []
    /// 已经请求过的起点，避免滚动时重复请求。
    private var requested = 0

    init(style: Style) {
        self.style = style
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: .zero)
        collection.backgroundColor = .clear
        collection.showsHorizontalScrollIndicator = false
        collection.dataSource = self
        collection.delegate = self
        collection.register(Cell.self, forCellWithReuseIdentifier: "candidate")
        separator.backgroundColor = style.separator
        button.tintColor = style.foreground
        button.addAction(UIAction { [weak self] _ in self?.onToggle() }, for: .touchUpInside)
        [collection, separator, button].forEach(addSubview)
        updateButton()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width - style.buttonWidth
        button.frame = CGRect(x: width, y: 4, width: style.buttonWidth, height: style.rowHeight)
        separator.frame = CGRect(x: width - 1.33, y: 10.33, width: 1, height: 34.33)
        let frame = CGRect(x: 1, y: 0, width: width - 1, height: bounds.height)
        guard collection.frame != frame else { return }
        collection.frame = frame
        layout.invalidateLayout()
    }

    private func updateButton() {
        let symbol = UIImage.SymbolConfiguration(pointSize: 18)
        button.setImage(UIImage(systemName: isExpanded ? "chevron.up" : "chevron.down", withConfiguration: symbol), for: .normal)
        button.accessibilityLabel = isExpanded ? "收起候选" : "更多候选"
        button.isHidden = items.isEmpty
        separator.isHidden = items.isEmpty || isExpanded
    }

    func show(_ items: [RimeCandidateItem]) {
        self.items = items
        requested = 0
        updateButton()
        collection.reloadData()
        collection.setContentOffset(.zero, animated: false)
    }

    /// 起点与现有数量不符说明候选已经换过一批，丢弃这次结果。
    func append(_ more: [RimeCandidateItem], from start: Int) {
        guard start == items.count, start == requested, !more.isEmpty else { return }
        items += more
        collection.insertItems(at: (start..<items.count).map { IndexPath(item: $0, section: 0) })
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "candidate", for: indexPath) as! Cell
        // 首个候选就是按空格会上屏的那个，需要标出来。
        cell.show(items[indexPath.item].text, style: style, isFirst: indexPath.item == 0)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let text = items[indexPath.item].text as NSString
        let width = text.size(withAttributes: [.font: style.font]).width.rounded(.up) + style.padding * 2
        return CGSize(width: min(width, collectionView.bounds.width), height: style.rowHeight)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        onSelect(indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard indexPath.item >= items.count - 8, requested != items.count else { return }
        requested = items.count
        onNeedMore(items.count)
    }

    private final class Cell: UICollectionViewCell {
        private let label = UILabel()
        private let background = UIView()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isAccessibilityElement = true
            accessibilityTraits = .button
            label.textAlignment = .center
            background.layer.cornerCurve = .continuous
            contentView.addSubview(background)
            contentView.addSubview(label)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            // 原生的文字和高亮都比单元格中心低 4pt。
            label.frame = contentView.bounds.offsetBy(dx: 0, dy: 4)
            background.frame = CGRect(x: 6, y: 8, width: contentView.bounds.width - 12, height: contentView.bounds.height - 8)
        }

        func show(_ text: String, style: Style, isFirst: Bool) {
            label.text = text
            label.font = style.font
            label.textColor = style.foreground
            background.backgroundColor = isFirst ? style.highlight : .clear
            background.layer.cornerRadius = style.cornerRadius
            accessibilityLabel = text
        }
    }
}
