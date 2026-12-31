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

    private(set) var isExpanded = false
    /// 单行高度，横屏比竖屏矮。
    var rowHeight: CGFloat = 45 { didSet { if rowHeight != oldValue { setNeedsLayout() } } }
    var onToggle: () -> Void = {}

    var onSelect: (Int) -> Void = { _ in }
    /// 滚动接近末尾时请求更多候选，参数是已有数量。
    var onNeedMore: (Int) -> Void = { _ in }

    private let style: Style
    private let row = UICollectionViewFlowLayout()
    private let grid = CandidateGridLayout()
    private let collection: UICollectionView
    /// 候选的可见范围，动画期间只改它的高度。
    private let clip = UIView()
    private var animator: UIViewPropertyAnimator?
    private var laidOutSize = CGSize.zero
    private let button = UIButton(type: .system)
    private let separator = UIView()
    private var items: [String] = []
    private var highlightsFirst = false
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
            return width(of: items[index])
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
        clip.clipsToBounds = true
        clip.addSubview(collection)
        [clip, separator, button].forEach(addSubview)
        updateButton()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// 视图始终占满展开后的范围，收起时下方的触摸要留给按键。
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        CGRect(x: 0, y: 0, width: bounds.width, height: visibleHeight).contains(point)
    }

    private var visibleHeight: CGFloat { isExpanded ? bounds.height : rowHeight }
    private var listWidth: CGFloat { bounds.width - style.buttonWidth - 1 }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = CGSize(width: bounds.width, height: bounds.height)
        guard size != laidOutSize || grid.rowHeight != rowHeight else { return }
        finishTransition()
        laidOutSize = size
        grid.rowHeight = rowHeight
        let width = bounds.width - style.buttonWidth
        button.frame = CGRect(x: width, y: contentOffset, width: style.buttonWidth, height: rowHeight)
        separator.frame = CGRect(x: width - 1, y: 6.33 + contentOffset, width: 1, height: 34.33)
        resizeList(height: visibleHeight)
        collection.collectionViewLayout.invalidateLayout()
    }

    private func resizeList(height: CGFloat) {
        clip.frame = CGRect(x: 1, y: 0, width: listWidth, height: visibleHeight)
        collection.frame = CGRect(x: 0, y: 0, width: listWidth, height: height)
    }

    // MARK: 展开与收起

    /// 时长和曲线取自原生键盘，见 `Reference` 的 `testExpandAnimation`。
    static let transitionDuration = 0.25

    /// 与原生相同：一行候选横向滑到网格中的位置，其余各行不动，随下边缘移动露出或遮住。
    /// 展开和收起后，原来排在最前面的候选仍在最前面。
    func setExpanded(_ expanded: Bool, animated: Bool) {
        guard expanded != isExpanded else { return }
        finishTransition()
        layoutIfNeeded()
        // 候选刚换过时，网格要先按新的候选排好，后面才能按序号取位置。
        collection.layoutIfNeeded()
        guard !items.isEmpty, listWidth > 0 else {
            isExpanded = expanded
            updateButton()
            separator.alpha = expanded ? 0 : 1
            settle(offset: .zero)
            return
        }

        // 候选栏中每一项的左边缘，末尾是总宽度。
        var edges: [CGFloat] = [0]
        for item in items { edges.append(edges.last! + min(width(of: item), listWidth)) }
        var barOffset = collection.contentOffset.x
        isExpanded = expanded
        updateButton()

        let row: Int
        if expanded {
            let first = items.indices.first { (edges[$0] + edges[$0 + 1]) / 2 > barOffset } ?? 0
            collection.frame.size.height = bounds.height
            collection.setCollectionViewLayout(grid, animated: false)
            collection.layoutIfNeeded()
            row = grid.row(of: first)
            let limit = max(0, grid.collectionViewContentSize.height - bounds.height)
            collection.setContentOffset(CGPoint(x: 0, y: min(grid.top(of: row), limit)), animated: false)
        } else {
            row = grid.firstRow(below: collection.contentOffset.y)
            barOffset = min(edges[grid.firstItem(in: row)], max(0, edges.last! - listWidth))
        }
        let barEnd = CGPoint(x: barOffset, y: 0)
        guard animated, window != nil, !UIAccessibility.isReduceMotionEnabled else {
            separator.alpha = expanded ? 0 : 1
            settle(offset: expanded ? collection.contentOffset : barEnd)
            return
        }

        // 原生滑动的一行会与下面各行同时显示相同的候选，所以这一行另外绘制，网格中的同一行先隐藏。
        let moving = UIView(frame: collection.frame)
        moving.isUserInteractionEnabled = false
        moving.accessibilityElementsHidden = true
        let y = grid.top(of: row) - collection.contentOffset.y
        var cells: [(cell: Cell, end: CGRect)] = []
        for index in items.indices {
            let inBar = CGRect(x: edges[index] - barOffset, y: 0, width: edges[index + 1] - edges[index], height: rowHeight)
            let isVisible = inBar.maxX > 0 && inBar.minX < listWidth
            guard isVisible || grid.row(of: index) == row else { continue }
            let inGrid = grid.unwrappedFrame(of: index, from: row).offsetBy(dx: 0, dy: y)
            let cell = Cell(frame: expanded ? inBar : inGrid)
            cell.show(items[index], style: style, offset: contentOffset, isHighlighted: highlightsFirst && index == 0)
            cell.layoutIfNeeded()
            moving.addSubview(cell)
            cells.append((cell, expanded ? inGrid : inBar))
        }
        grid.hiddenRow = row
        // 立即隐藏，否则会在动画中逐渐变淡，与滑动的一行重影。
        UIView.performWithoutAnimation { collection.layoutIfNeeded() }
        clip.addSubview(moving)

        let animator = UIViewPropertyAnimator(duration: Self.transitionDuration, curve: .easeInOut) { [self] in
            for (cell, end) in cells {
                cell.frame = end
                cell.layoutIfNeeded()
            }
            clip.frame.size.height = visibleHeight
            separator.alpha = expanded ? 0 : 1
        }
        animator.addCompletion { [weak self] _ in
            guard let self else { return }
            self.animator = nil
            moving.removeFromSuperview()
            grid.hiddenRow = nil
            settle(offset: expanded ? collection.contentOffset : barEnd)
        }
        self.animator = animator
        animator.startAnimation()
    }

    /// 动画期间又要换候选、改尺寸或反向切换时，先直接到达终点。
    private func finishTransition() {
        guard let animator else { return }
        animator.stopAnimation(false)
        animator.finishAnimation(at: .end)
    }

    private func settle(offset: CGPoint) {
        let layout = isExpanded ? grid : row
        if collection.collectionViewLayout !== layout { collection.setCollectionViewLayout(layout, animated: false) }
        resizeList(height: visibleHeight)
        collection.layoutIfNeeded()
        collection.setContentOffset(offset, animated: false)
    }

    /// 原生竖屏的文字、高亮和按钮都比单元格中心低 4pt，横屏低 1pt。
    private var contentOffset: CGFloat { rowHeight < 45 ? 1 : 4 }

    private func updateButton() {
        let symbol = UIImage.SymbolConfiguration(pointSize: 15)
        button.setImage(UIImage(systemName: isExpanded ? "chevron.up" : "chevron.down", withConfiguration: symbol), for: .normal)
        button.accessibilityLabel = isExpanded ? "收起候选" : "更多候选"
        button.isHidden = items.isEmpty
        separator.isHidden = items.isEmpty
    }

    /// - Parameter highlightsFirst: 首个候选就是按空格会上屏的那个，组字时需要标出来。
    func show(_ items: [String], highlightsFirst: Bool) {
        finishTransition()
        self.items = items
        self.highlightsFirst = highlightsFirst
        requested = 0
        updateButton()
        collection.reloadData()
        collection.setContentOffset(.zero, animated: false)
    }

    /// 起点与现有数量不符说明候选已经换过一批，丢弃这次结果。
    func append(_ more: [String], from start: Int) {
        guard start == items.count, start == requested, !more.isEmpty else { return }
        items += more
        collection.insertItems(at: (start..<items.count).map { IndexPath(item: $0, section: 0) })
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "candidate", for: indexPath) as! Cell
        cell.show(items[indexPath.item], style: style, offset: contentOffset, isHighlighted: highlightsFirst && indexPath.item == 0)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        CGSize(width: min(width(of: items[indexPath.item]), collectionView.bounds.width), height: rowHeight)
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
            let area = contentView.bounds.offsetBy(dx: 0, dy: offset)
            // 标签宽度只取决于文字。随单元格变宽时，文字会在动画开始时直接跳到新的居中位置。
            let width = min(label.intrinsicContentSize.width, area.width)
            label.frame = CGRect(x: area.midX - width / 2, y: area.minY, width: width, height: area.height)
            background.frame = area.insetBy(dx: 6, dy: 4)
        }

        func show(_ text: String, style: Style, offset: CGFloat, isHighlighted: Bool) {
            self.offset = offset
            setNeedsLayout()
            label.text = text
            label.font = style.font
            label.textColor = style.foreground
            background.backgroundColor = isHighlighted ? style.highlight : .clear
            background.layer.cornerRadius = style.cornerRadius
            accessibilityLabel = text
        }
    }
}

/// 展开后的候选网格：每行等分为若干列，较长的候选占多列，行间有横线。
private final class CandidateGridLayout: UICollectionViewLayout {
    var rowHeight: CGFloat = 45
    var lineColor = UIColor.clear
    var widthForItem: (Int) -> CGFloat = { _ in 0 }

    private static let line = "line"
    private var items: [UICollectionViewLayoutAttributes] = []
    private var lines: [UICollectionViewLayoutAttributes] = []
    /// 每项之前累计占用的列数，不计换行留下的空列。
    private var columnsBefore: [Int] = []
    private var rowOfItem: [Int] = []
    private var columnWidth: CGFloat = 0
    private var rows = 0
    /// 正在另外绘制动画的一行。
    var hiddenRow: Int? { didSet { if hiddenRow != oldValue { invalidateLayout() } } }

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
        columnWidth = width / CGFloat(columns)
        var row = 0, column = 0, total = 0
        columnsBefore = []
        rowOfItem = []
        items = (0..<collectionView.numberOfItems(inSection: 0)).map { index in
            let span = min(columns, max(1, Int((widthForItem(index) / columnWidth).rounded(.up))))
            if column + span > columns {
                row += 1
                column = 0
            }
            let item = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: index, section: 0))
            item.frame = CGRect(x: CGFloat(column) * columnWidth, y: top(of: row), width: CGFloat(span) * columnWidth, height: rowHeight)
            item.alpha = row == hiddenRow ? 0 : 1
            columnsBefore.append(total)
            rowOfItem.append(row)
            column += span
            total += span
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

    func top(of row: Int) -> CGFloat {
        CGFloat(row) * rowHeight
    }

    func row(of index: Int) -> Int { rowOfItem.indices.contains(index) ? rowOfItem[index] : 0 }

    func firstItem(in row: Int) -> Int { rowOfItem.firstIndex(of: row) ?? 0 }

    /// 滚动到 `offset` 时，第一个完整露出的行。
    func firstRow(below offset: CGFloat) -> Int {
        min(max(0, Int(((offset - 1) / rowHeight).rounded(.up))), max(0, rows - 1))
    }

    /// 从 `row` 的第一项开始不换行排列时的位置，y 为 0。
    func unwrappedFrame(of index: Int, from row: Int) -> CGRect {
        let columns = columnsBefore[index] - columnsBefore[firstItem(in: row)]
        return CGRect(x: CGFloat(columns) * columnWidth, y: 0, width: items[index].frame.width, height: rowHeight)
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
