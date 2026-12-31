import Foundation
import notify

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
    /// 键盘已经收起，而不是随宿主 App 退到后台或切换到其他键盘。
    private var isDismissed = false
    /// 收起之后切换过 App。这时再弹出键盘没有空白，但临时高度与有空白时相同。
    private(set) var didSwitchAppWhileDismissed = false
    private let appSwitch = AppSwitchMonitor()
    /// 上次开着键盘回到宿主 App 的时间。
    private var returnedAt: TimeInterval?
    /// 这次出现是由回到宿主 App 引起的。iOS 27 这时也可能给出没有空白时的临时高度，但实际有空白。
    private var isReturning = false

    init() {
        var known: [String: Double] = ["402": 444]
        if #available(iOS 27, *) { known = ["402": 216] }
        let saved = UserDefaults.standard.dictionary(forKey: Self.storageKey) as? [String: Double] ?? [:]
        defaults = known.merging(saved, uniquingKeysWith: min)
    }

    mutating func appear(height: CGFloat) {
        initialHeight = height
        // 每次出现都要读取，清掉打开 App 本身产生的记录。
        let didSwitch = appSwitch.consume()
        didSwitchAppWhileDismissed = isDismissed && didSwitch
        isDismissed = false
        // 系统收到通知后约 0.3 秒就会重新显示键盘。隔得久说明当时显示的是其他键盘，与这次出现无关。
        isReturning = returnedAt.map { ProcessInfo.processInfo.systemUptime - $0 < 2 } ?? false
        returnedAt = nil
    }

    /// 键盘开始消失。丢弃显示期间的记录，之后只反映消失以后有没有切换 App。
    mutating func disappear() {
        _ = appSwitch.consume()
    }

    mutating func dismiss() {
        isDismissed = true
    }

    /// - Parameter own: 扩展自己要求的高度。iOS 27 在同一个 App 里再次弹出键盘时会直接采用它，不再给出临时高度，这时都有空白。
    mutating func layout(size: CGSize, own: CGFloat) {
        guard let initialHeight, size.height != initialHeight, size.height > 0 else { return }
        self.initialHeight = nil
        if didSwitchAppWhileDismissed {
            didSwitchAppWhileDismissed = false
            value = 0
            return
        }
        if isReturning {
            isReturning = false
            value = Self.systemKeyboard
            return
        }
        guard abs(size.height - own) > 0.5 else {
            value = Self.systemKeyboard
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
        returnedAt = ProcessInfo.processInfo.systemUptime
    }
}

/// 查询系统有没有切换过 App。
///
/// 键盘收起后扩展会被挂起，收不到宿主 App 的前后台通知。
/// 这个系统通知由 notifyd 记录，扩展恢复运行后仍能查到挂起期间是否发出过。
private struct AppSwitchMonitor {
    private let token: Int32?

    init() {
        var token: Int32 = 0
        let status = notify_register_check("com.apple.mobile.SubstantialTransition", &token)
        self.token = status == NOTIFY_STATUS_OK ? token : nil
        // 注册后的第一次查询总是返回“有”，不代表真的切换过。
        _ = consume()
    }

    /// 上次查询之后有没有切换过 App。
    func consume() -> Bool {
        guard let token else { return false }
        var changed: Int32 = 0
        return notify_check(token, &changed) == NOTIFY_STATUS_OK && changed != 0
    }
}
