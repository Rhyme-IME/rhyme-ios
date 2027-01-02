#if canImport(UIKit)
import UIKit

/// 系统剪贴板。键盘扩展需要“允许完全访问”才能使用。
public struct SystemClipboard: Clipboard {
    /// 密码管理器用它标记不应被记录的内容，见 nspasteboard.org。
    private static let concealed = "org.nspasteboard.ConcealedType"

    public init() {}

    public var changeCount: Int { UIPasteboard.general.changeCount }

    public func read() -> String? {
        let pasteboard = UIPasteboard.general
        guard pasteboard.hasStrings, !pasteboard.contains(pasteboardTypes: [Self.concealed]) else { return nil }
        return pasteboard.string
    }

    public func reasonForEmptyRead() -> ClipboardSync.Unsupported {
        let pasteboard = UIPasteboard.general
        if pasteboard.numberOfItems == 0 { return .empty }
        if pasteboard.contains(pasteboardTypes: [Self.concealed]) { return .concealed }
        return pasteboard.hasStrings ? .unreadable : .notText
    }

    public func write(_ text: String) { UIPasteboard.general.string = text }
}
#endif
