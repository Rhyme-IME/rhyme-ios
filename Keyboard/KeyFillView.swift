import UIKit

/// 键帽底色。浅色下使用与原生键帽相同的颜色滤镜。
///
/// 原生键帽不是纯白，而是把键盘底色经颜色矩阵提亮，结果略超纯白且偏蓝。截图会截断到 255，看不出这个差别。
final class KeyFillView: UIView {
    /// 是否为未按下的普通键帽，只有这种底色在原生键盘上使用滤镜。
    var isPlain = false { didSet { if isPlain != oldValue { updateFilter() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerCurve = .continuous
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: KeyFillView, _) in view.updateFilter() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateFilter()
    }

    private func updateFilter() {
        let usesFilter = isPlain && traitCollection.userInterfaceStyle != .dark
        layer.filters = usesFilter ? Self.lightFilter.map { [$0] } : nil
    }

    /// 参数读自 iOS 27.2 原生键帽的图层，见 `Reference` 的 `testKeyLayers`。深色的结果与现有底色一致，不需要滤镜。
    /// UIKit 没有公开这个滤镜，取不到时返回 nil，键帽仍是纯白。
    private static let lightFilter: NSObject? = {
        guard #available(iOS 27, *) else { return nil }
        let create = NSSelectorFromString("filterWithType:")
        guard let type = NSClassFromString("CAFilter") as? NSObject.Type, type.responds(to: create),
              let filter = type.perform(create, with: "vibrantColorMatrix")?.takeUnretainedValue() as? NSObject else { return nil }
        let matrix: [Float] = [
            0.583, -0.233, -0.024, 0, 0.72,
            -0.069, 0.419, -0.024, 0, 0.72,
            -0.069, -0.233, 0.629, 0, 0.72,
            0, 0, 0, 1, 0,
        ]
        let value = matrix.withUnsafeBytes { NSValue(bytes: $0.baseAddress!, objCType: "{CAColorMatrix=ffffffffffffffffffff}") }
        filter.setValue(value, forKey: "inputColorMatrix")
        return filter
    }()
}
