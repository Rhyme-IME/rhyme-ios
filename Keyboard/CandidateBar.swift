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
        /// 展开后每行之间的横线。
        var gridLine: UIColor
        /// 右侧展开按钮的宽度。
        var buttonWidth: CGFloat
    }

    var isExpanded = false {
        didSet {
            guard isExpanded != oldValue else { return }
            collection.setCollectionViewLayout(isExpanded ? grid : row, animated: false)
            collection.setContentOffset(.zero, animated: false)
            updateButton()
            setNeedsLayout()
        }
    }
    /// 单行高度，横屏比竖屏矮。
    var rowHeight: CGFloat = 45 { didSet { if rowHeight != oldValue { setNeedsLayout() } } }
    /// 第一行的高度。系统在键盘上方多留空白时比 `rowHeight` 矮。
    var headerHeight: CGFloat = 45 { didSet { if headerHeight != oldValue { setNeedsLayout() } } }
    var onToggle: () -> Void = {}

    var onSelect: (Int) -> Void = { _ in }
    /// 滚动接近末尾时请求更多候选，参数是已有数量。
    var onNeedMore: (Int) -> Void = { _ in }

    private let style: Style
    private let row = UICollectionViewFlowLayout()
    private let grid = CandidateGridLayout()
    private let collection: UICollectionView
    private let button = UIButton(type: .system)
    private let separator = UIView()
    private var items: [RimeCandidateItem] = []
    /// 已经请求过的起点，避免滚动时重复请求。
    private var requested = 0

    init(style: Style) {
        self.style = style
        row.scrollDirection = .horizontal
        row.minimumLineSpacing = 0
        row.minimumInteritemSpacing = 0
        collection = UICollectionView(frame: .zero, collectionViewLayout: row)
        super.init(frame: .zero)
        grid.lineColor = style.gridLine
        grid.widthForItem = { [weak self] index in
            guard let self else { return 0 }
            return width(of: items[index].text)
        }
        collection.backgroundColor = .clear
        collection.showsHorizontalScrollIndicator = false
        collection.hideEdgeEffects()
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
        button.frame = CGRect(x: width, y: isCompact ? 0 : contentOffset, width: style.buttonWidth, height: headerHeight)
        separator.frame = isCompact
            ? CGRect(x: width - 1.33, y: 1, width: 1, height: headerHeight - 2)
            : CGRect(x: width - 1.33, y: 6.33 + contentOffset, width: 1, height: 34.33)
        let frame = CGRect(x: 1, y: 0, width: width - 1, height: bounds.height)
        guard collection.frame != frame || grid.rowHeight != rowHeight || grid.headerHeight != headerHeight else { return }
        collection.frame = frame
        grid.rowHeight = rowHeight
        grid.headerHeight = headerHeight
        collection.collectionViewLayout.invalidateLayout()
    }

    /// 原生竖屏的文字、高亮和按钮都比单元格中心低 4pt，横屏低 1pt。
    private var contentOffset: CGFloat { rowHeight < 45 ? 1 : 4 }
    private var isCompact: Bool { headerHeight < rowHeight }

    private func updateButton() {
        let symbol = UIImage.SymbolConfiguration(pointSize: 15)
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
        cell.show(items[indexPath.item].text, style: style, offset: contentOffset, isFirst: indexPath.item == 0)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        CGSize(width: min(width(of: items[indexPath.item].text), collectionView.bounds.width), height: headerHeight)
    }

    private func width(of text: String) -> CGFloat {
        // 原生单字候选宽 41pt，更长的候选按文字宽度计算。
        max(41, (text as NSString).size(withAttributes: [.font: style.font]).width.rounded(.up) + style.padding * 2)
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
        private var offset: CGFloat = 0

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
            // 变矮的第一行没有余量，高亮占满整行，文字居中。
            let isCompact = contentView.bounds.height < 40
            label.frame = contentView.bounds.offsetBy(dx: 0, dy: isCompact ? 0 : offset)
            background.frame = label.frame.insetBy(dx: 6, dy: isCompact ? 0 : 4)
        }

        func show(_ text: String, style: Style, offset: CGFloat, isFirst: Bool) {
            self.offset = offset
            setNeedsLayout()
            label.text = text
            label.font = style.font
            label.textColor = style.foreground
            background.backgroundColor = isFirst ? style.highlight : .clear
            background.layer.cornerRadius = style.cornerRadius
            accessibilityLabel = text
        }
    }
}

/// 展开后的候选网格：每行等分为若干列，较长的候选占多列，行间有横线。
private final class CandidateGridLayout: UICollectionViewLayout {
    var rowHeight: CGFloat = 45
    var headerHeight: CGFloat = 45
    var lineColor = UIColor.clear
    var widthForItem: (Int) -> CGFloat = { _ in 0 }

    private static let line = "line"
    private var items: [UICollectionViewLayoutAttributes] = []
    private var lines: [UICollectionViewLayoutAttributes] = []
    private var rows = 0

    override init() {
        super.init()
        register(LineView.self, forDecorationViewOfKind: Self.line)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepare() {
        super.prepare()
        guard let collectionView, collectionView.bounds.width > 0 else { return }
        let width = collectionView.bounds.width
        // 竖屏原生为 6 列，横屏按相同的列宽增加列数。
        let columns = max(1, Int(width / 59))
        let columnWidth = width / CGFloat(columns)
        var row = 0, column = 0
        items = (0..<collectionView.numberOfItems(inSection: 0)).map { index in
            let span = min(columns, max(1, Int((widthForItem(index) / columnWidth).rounded(.up))))
            if column + span > columns {
                row += 1
                column = 0
            }
            let item = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: index, section: 0))
            item.frame = CGRect(x: CGFloat(column) * columnWidth, y: top(of: row), width: CGFloat(span) * columnWidth, height: row == 0 ? headerHeight : rowHeight)
            column += span
            return item
        }
        rows = items.isEmpty ? 0 : row + 1
        lines = (1..<max(rows, 1)).map { row in
            let line = LineAttributes(forDecorationViewOfKind: Self.line, with: IndexPath(item: row, section: 0))
            // 位置取自原生截图：比单元格边界低 3.67pt，右端在展开按钮前 44pt 处结束。
            line.frame = CGRect(x: 0, y: top(of: row) + 3.67, width: width - 44, height: 1.0 / 3)
            line.color = lineColor
            line.zIndex = -1
            return line
        }
    }

    override var collectionViewContentSize: CGSize {
        CGSize(width: collectionView?.bounds.width ?? 0, height: top(of: rows))
    }

    private func top(of row: Int) -> CGFloat {
        row == 0 ? 0 : headerHeight + CGFloat(row - 1) * rowHeight
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        (items + lines).filter { $0.frame.intersects(rect) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        items.indices.contains(indexPath.item) ? items[indexPath.item] : nil
    }

    override func layoutAttributesForDecorationView(ofKind kind: String, at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        lines.first { $0.indexPath == indexPath }
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        newBounds.width != collectionView?.bounds.width
    }

    private final class LineAttributes: UICollectionViewLayoutAttributes {
        var color = UIColor.clear

        override func copy(with zone: NSZone? = nil) -> Any {
            let copy = super.copy(with: zone) as! LineAttributes
            copy.color = color
            return copy
        }

        override func isEqual(_ object: Any?) -> Bool {
            super.isEqual(object) && (object as? LineAttributes)?.color == color
        }
    }

    private final class LineView: UICollectionReusableView {
        override func apply(_ attributes: UICollectionViewLayoutAttributes) {
            super.apply(attributes)
            backgroundColor = (attributes as? LineAttributes)?.color
        }
    }
}
