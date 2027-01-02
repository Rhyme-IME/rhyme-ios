import Foundation

/// 日志文件，用于排查偶尔出现的问题。只有时间、事件和原因，不包含按键、词库、密码，以及剪贴板的内容、长度或摘要。
///
/// 键盘和主 App 会同时写入，所以每条占一行，只追加。
public struct EventLog: Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var date: Date
        public var text: String
        public var isFailure = false
    }

    private static let maxSize = 64 << 10
    private let url: URL

    public init(url: URL) { self.url = url }

    public func add(_ text: String, isFailure: Bool = false) {
        guard var line = try? JSONEncoder().encode(Entry(date: .now, text: text, isFailure: isFailure)) else { return }
        line.append(0x0A)
        guard let file = fopen(url.path, "a") else { return }
        defer { fclose(file) }
        _ = line.withUnsafeBytes { fwrite($0.baseAddress, 1, $0.count, file) }
    }

    public func add(_ event: ClipboardSync.Event) {
        switch event {
        case .uploaded: add("手机 → 服务器：已上传")
        case .downloaded: add("服务器 → 手机：已写入剪贴板")
        case .writeFailed: add("服务器 → 手机：已取回，但系统没有接受写入", isFailure: true)
        case .keptLocal: add("服务器 → 手机：有新内容，因手机刚复制了其他内容而跳过", isFailure: true)
        case .unsupported(let reason): add("手机 → 服务器：\(Self.describe(reason))，没有上传", isFailure: reason == .unreadable)
        case .failed(let reason): add("连接失败：\(reason)", isFailure: true)
        case .recovered: add("连接已恢复")
        }
    }

    private static func describe(_ reason: ClipboardSync.Unsupported) -> String {
        switch reason {
        case .empty: "剪贴板是空的"
        case .unreadable: "剪贴板中有文字，但系统没有允许读取"
        case .notText: "复制的内容不是文字"
        case .concealed: "复制的内容标记为保密"
        case .tooLong: "复制的文字过长"
        }
    }

    /// 从新到旧。
    public func load() -> [Entry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return data.split(separator: 0x0A).compactMap { try? JSONDecoder().decode(Entry.self, from: $0) }.reversed()
    }

    /// 过大时只留较新的一半。
    public func trim() {
        guard let data = try? Data(contentsOf: url), data.count > Self.maxSize else { return }
        let recent = data.suffix(Self.maxSize / 2)
        guard let start = recent.firstIndex(of: 0x0A) else { return }
        try? Data(recent[(start + 1)...]).write(to: url, options: .atomic)
    }

    public func remove() { try? FileManager.default.removeItem(at: url) }
}
