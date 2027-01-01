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
        List {
            Section {
                Picker("来源", selection: $source) {
                    Text("全部").tag(Source?.none)
                    ForEach(Source.allCases, id: \.self) { Text($0.rawValue).tag(Source?.some($0)) }
                }
                .pickerStyle(.segmented)
                Toggle("只看异常", isOn: $onlyProblems)
            }
            Section {
                if shown.isEmpty {
                    Text("没有日志").foregroundStyle(.secondary)
                }
                ForEach(shown) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.entry.text).foregroundStyle(row.entry.isFailure ? .red : .primary)
                        Text("\(Self.time(row.entry))  \(row.source.rawValue)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("不包含按键、词库、密码和剪贴板内容，只保存在本机。未打开“允许完全访问”时没有键盘日志。关闭“同步剪贴板”后，剪贴板日志随即删除。")
            }
        }
        .navigationTitle("日志")
        .toolbar {
            ToolbarItem {
                Button("清空", systemImage: "trash") { isConfirmingClear = true }
                    .disabled(rows.isEmpty)
                    .confirmationDialog("清空全部日志", isPresented: $isConfirmingClear, titleVisibility: .visible) {
                        Button("清空日志", role: .destructive) {
                            for source in Source.allCases { source.log(in: storage).remove() }
                            load()
                        }
                    }
            }
            ToolbarItem {
                ShareLink(item: text(shown)).disabled(shown.isEmpty)
            }
        }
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
        let header = "Rime \(version)，iOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
        return ([header] + rows.map {
            "\(Self.time($0.entry))  \($0.source.rawValue)\($0.entry.isFailure ? "  异常" : "")  \($0.entry.text)"
        }).joined(separator: "\n")
    }

    private static func time(_ entry: EventLog.Entry) -> String {
        entry.date.formatted(.verbatim("\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)", timeZone: .current, calendar: .current))
    }
}
