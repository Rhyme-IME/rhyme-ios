import UIKit

/// 系统在第三方键盘上方多留的空白。
///
/// 从系统键盘切换过来时，系统可能保留系统键盘的顶部留白（17pt），画在扩展视图之外。
/// 扩展画不到那里，也读不到它的高度，只能推断它是否存在，再从自己的高度里减掉，
/// 使键盘总高度与原生一致。
///
/// 依据是键盘出现时系统先给出的临时高度：有空白时比没有时大。宽 402pt 的模拟器上，
/// iOS 26.5 为 462 和 444，iOS 27.2 为 226 和 216。其他宽度以见过的最小值作为没有空白时的高度。
struct HostPadding {
    static let systemKeyboard: CGFloat = 17
    private static let storageKey = "host-default-heights"

    private(set) var value: CGFloat = 0
    /// 宽度 → 没有空白时的临时高度。
    private var defaults: [String: Double]
    /// 出现时的高度。之后第一次变化得到的就是临时高度。
    private var initialHeight: CGFloat?
    /// 上次显示时所在的输入框。
    private var document: UUID?
    /// 键盘已经收起，而不是随宿主 App 退到后台或切换到其他键盘。
    private var isDismissed = false
    /// 收起之后宿主 App 退到过后台。这时再弹出键盘没有空白，但临时高度与有空白时相同。
    private var didLeaveWhileDismissed = false

    init() {
        var known: [String: Double] = ["402": 444]
        if #available(iOS 27, *) { known = ["402": 216] }
        let saved = UserDefaults.standard.dictionary(forKey: Self.storageKey) as? [String: Double] ?? [:]
        defaults = known.merging(saved, uniquingKeysWith: min)
    }

    mutating func appear(height: CGFloat) {
        initialHeight = height
        isDismissed = false
    }

    mutating func dismiss() {
        isDismissed = true
    }

    mutating func enterBackground() {
        if isDismissed { didLeaveWhileDismissed = true }
    }

    /// - Parameters:
    ///   - own: 扩展自己要求的高度。系统可能直接采用它，这时没有临时高度可供判断。
    ///   - document: 当前输入框。没有临时高度时，仍是同一个输入框说明刚从其他键盘切回来，会有空白；否则沿用上次的结果。
    mutating func layout(size: CGSize, own: CGFloat, document: UUID?) {
        guard let initialHeight, size.height != initialHeight, size.height > 0 else { return }
        self.initialHeight = nil
        let isSameDocument = document != nil && document == self.document
        if let document { self.document = document }
        if didLeaveWhileDismissed {
            didLeaveWhileDismissed = false
            value = 0
            return
        }
        guard abs(size.height - own) > 0.5 else {
            if isSameDocument { value = Self.systemKeyboard }
            return
        }
        let key = String(Int(size.width.rounded()))
        let height = Double(size.height)
        if let known = defaults[key], height > known + 1 {
            value = Self.systemKeyboard
            return
        }
        value = 0
        guard defaults[key] != height else { return }
        defaults[key] = height
        UserDefaults.standard.set(defaults, forKey: Self.storageKey)
    }

    /// 键盘未收起时离开宿主 App 再回来，系统也会加上这段空白。
    mutating func returnToForeground() {
        guard !isDismissed else { return }
        value = Self.systemKeyboard
    }
}
