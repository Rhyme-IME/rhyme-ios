import RimeSync
import SwiftUI

/// 键盘、同步和剪贴板的日志，按时间从新到旧排列。
struct LogView: View {
    private enum Source: String, CaseIterable {
        case keyboard = "键盘"
        case sync = "同步"
        case clipboard = "剪贴板"

        func log(in storage: Storage) -> EventLog {
            switch self {
            case .keyboard: EventLog(url: storage.keyboardLog)
            case .sync: EventLog(url: storage.syncLog)
            case .clipboard: EventLog(url: storage.clipboardLog)
            }
        }
    }

    private struct Row: Identifiable {
        let id: Int
        let source: Source
        let entry: EventLog.Entry
    }

    /// 更早的仍在文件中，导出时也不包含。
    private static let limit = 500

    let storage: Storage
    @Environment(\.scenePhase) private var scenePhase
    @State private var rows: [Row] = []
    @State private var source: Source?
    @State private var onlyProblems = false
    @State private var isConfirmingClear = false

    private var shown: [Row] {
        rows.filter { (source == nil || $0.source == source) && (!onlyProblems || $0.entry.isFailure) }
    }

    var body: some View {
        let shown = shown
        Page(startsWithTitle: false) {
            Card {
                ChoiceRow(title: "来源", selection: $source, options: [(nil, "全部")] + Source.allCases.map { ($0, $0.rawValue) })
                Toggle(isOn: $onlyProblems) { RowLabel(title: "只看异常") }
                SettingRow("日志管理") {
                    HStack(spacing: 10) {
                        ShareLink("分享", item: text(shown))
                            .labelStyle(.titleOnly)
                            .buttonStyle(.action)
                            .disabled(shown.isEmpty)
                        Button("清空", role: .destructive) { isConfirmingClear = true }
                            .buttonStyle(.action(.danger))
                            .disabled(rows.isEmpty)
                            .confirmationDialog("清空全部日志", isPresented: $isConfirmingClear, titleVisibility: .visible) {
                                Button("清空日志", role: .destructive) {
                                    for source in Source.allCases { source.log(in: storage).remove() }
                                    load()
                                }
                            }
                    }
                }
            } note: {
                Text("不包含按键、词库、密码和剪贴板内容，只保存在本机。未打开“允许完全访问”时没有键盘日志。")
            }

            // 最多有 500 条，要按需加载，不能放进 Card。
            LazyVStack(alignment: .leading, spacing: 0) {
                if shown.isEmpty {
                    EmptyState(systemImage: "doc.text", text: onlyProblems ? "没有异常日志" : "没有日志")
                }
                ForEach(shown) { row in
                    if row.id != shown.first?.id { Line() }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 12) {
                            Text(Self.time(row.entry)).monospacedDigit().foregroundStyle(Theme.muted)
                            Text(row.source.rawValue).foregroundStyle(row.entry.isFailure ? Theme.danger : Theme.success)
                        }
                        .font(.footnote)
                        Text(row.entry.text).foregroundStyle(row.entry.isFailure ? Theme.danger : Theme.ink)
                    }
                    .padding(.vertical, 13)
                    .accessibilityElement(children: .combine)
                }
            }
            .cardBackground()
            .cardSpacing()
        }
        .pageTitle("日志")
        .onAppear(perform: load)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { load() }
        }
    }

    private func load() {
        rows = Source.allCases
            .flatMap { source in source.log(in: storage).load().map { (source, $0) } }
            .sorted { $0.1.date > $1.1.date }
            .prefix(Self.limit)
            .enumerated()
            .map { Row(id: $0.offset, source: $0.element.0, entry: $0.element.1) }
    }

    /// 导出当前筛选出的内容，开头注明版本，方便排查。
    private func text(_ rows: [Row]) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let header = "韵 \(version)，iOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
        return ([header] + rows.map {
            "\(Self.time($0.entry))  \($0.source.rawValue)\($0.entry.isFailure ? "  异常" : "")  \($0.entry.text)"
        }).joined(separator: "\n")
    }

    private static func time(_ entry: EventLog.Entry) -> String {
        entry.date.formatted(.verbatim("\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)", timeZone: .current, calendar: .current))
    }
}
