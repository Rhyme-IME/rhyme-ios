import UIKit

/// 系统在第三方键盘上方多留的空白。
///
/// 从系统键盘切换过来时，系统仍保留系统键盘的顶部留白（17pt），画在扩展视图之外。
/// 扩展画不到那里，也读不到它的高度，只能推断它是否存在，再从自己的高度里减掉，
/// 使键盘总高度与原生一致。
struct HostPadding {
    static let systemKeyboard: CGFloat = 17

    private(set) var value: CGFloat = 0
    private var document: UUID?

    /// 同一个输入框里再次出现，说明中途切换过键盘。
    mutating func appear(document: UUID?) {
        value = document != nil && document == self.document ? Self.systemKeyboard : 0
        self.document = document
    }

    /// 键盘未收起时离开宿主 App 再回来，系统也会加上这段空白。
    mutating func returnToForeground() {
        value = Self.systemKeyboard
    }
}
