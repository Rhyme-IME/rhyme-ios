import Foundation

/// 键盘最近一次同步剪贴板的结果，由主 App 显示。不包含剪贴板内容。
struct ClipboardReport: Codable, Equatable {
    var date: Date
    /// 失败原因，成功时为空。
    var failure: String?

    static func load(from storage: Storage) -> ClipboardReport? {
        (try? Data(contentsOf: storage.clipboardReport)).flatMap { try? JSONDecoder().decode(ClipboardReport.self, from: $0) }
    }

    func save(to storage: Storage) {
        try? JSONEncoder().encode(self).write(to: storage.clipboardReport, options: .atomic)
    }
}
