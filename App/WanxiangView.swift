import SwiftUI

/// 万象方案的个性化设置。只在一种布局下有效的选项，在另一种布局下不显示，已保存的值不变。
struct WanxiangView: View {
    @Binding var settings: KeyboardSettings
    let storage: Storage
    @Environment(ModelStore.self) private var model
    @Environment(SyncService.self) private var sync
    @State private var isConfirmingReset = false

    var body: some View {
        let isFull = settings.layout == .full
        Form {
            Section("候选") {
                Picker(selection: $settings.wanxiang.script) {
                    ForEach(WanxiangOptions.Script.allCases, id: \.self) { Text($0.title) }
                } label: {
                    label("字形", WanxiangOptions.SyncKey.script)
                }
                Toggle(isOn: $settings.wanxiang.emoji) { label("表情候选", WanxiangOptions.SyncKey.emoji) }
                Toggle(isOn: $settings.wanxiang.showsTones) { label("拼音显示声调", WanxiangOptions.SyncKey.tones) }
                if isFull {
                    Toggle(isOn: $settings.wanxiang.hidesRareCharacters) { label("隐藏生僻字", WanxiangOptions.SyncKey.rareCharacters) }
                }
            }

            Section {
                Toggle("使用个人词库", isOn: $settings.wanxiang.usesPersonalDictionary)
                Group {
                    Toggle("上屏后联想下一个词", isOn: $settings.wanxiang.predictsNextWord)
                    Toggle(isOn: $settings.wanxiang.ranksByPersonalContext) { label("个人上下文调频", WanxiangOptions.SyncKey.personalContext) }
                    Stepper(value: $settings.wanxiang.maxContextLength, in: WanxiangOptions.contextLengths) {
                        LabeledContent {
                            Text("\(settings.wanxiang.maxContextLength) 字").monospacedDigit()
                        } label: {
                            label("上文最大长度", WanxiangOptions.SyncKey.contextLength)
                        }
                    }
                    .disabled(!settings.wanxiang.predictsNextWord && !settings.wanxiang.ranksByPersonalContext)
                }
                .disabled(!settings.wanxiang.usesPersonalDictionary)
            } header: {
                Text("个人习惯")
            } footer: {
                Text("上文最大长度是联想和调频参考的汉字数，上一个词超过时不参考。关闭个人词库后不再记录输入习惯，已有的词库保留。")
            }

            Section {
                Toggle(isOn: $settings.wanxiang.ranksByModel) { label("语言模型调频", WanxiangOptions.SyncKey.model) }
                NavigationLink("语言模型") { ModelView() }
            } footer: {
                Text(model.isEnabled
                    ? "根据上一个词调整候选，例如“吃”之后输入 fan，首选为“饭”。"
                    : "需要先在“语言模型”中下载并启用模型。")
            }

            Section {
                NavigationLink {
                    FuzzyView(fuzzy: $settings.wanxiang.fuzzy)
                } label: {
                    LabeledContent {
                        Text(settings.wanxiang.fuzzy.isEmpty ? "关闭" : "\(settings.wanxiang.fuzzy.count) 组")
                    } label: {
                        SyncLabel(title: "模糊音", isSynced: WanxiangOptions.Fuzzy.allCases.allSatisfy { isSynced($0.syncKey) })
                    }
                }
                Toggle(isOn: $settings.wanxiang.corrects) { label("按键纠错", WanxiangOptions.SyncKey.correction) }
                Toggle(isOn: $settings.wanxiang.completes) { label("长词补全", WanxiangOptions.SyncKey.completion) }
                if !isFull {
                    Toggle("简码", isOn: $settings.wanxiang.abbreviations)
                }
                Toggle(isOn: $settings.wanxiang.swapsOnRetype) { label("退格重打时交换前两个候选", WanxiangOptions.SyncKey.swapsOnRetype) }
            } header: {
                Text("输入")
            } footer: {
                Text("按键纠错会加入相邻按键的候选，重码随之增多。")
            }

            if isFull {
                Section {
                    Toggle(isOn: $settings.wanxiang.mixedWords) { label("混合编码词库", WanxiangOptions.SyncKey.mixedWords) }
                    Toggle(isOn: $settings.wanxiang.completesMixedWords) { label("混合编码自动补全", WanxiangOptions.SyncKey.mixedCompletion) }
                        .disabled(!settings.wanxiang.mixedWords)
                } header: {
                    Text("混合编码")
                } footer: {
                    Text("例如“T恤”“卡拉OK”“3D打印”。")
                }

                Section("英文") {
                    Toggle(isOn: $settings.wanxiang.englishWords) { label("英文单词候选", WanxiangOptions.SyncKey.english) }
                    Group {
                        Toggle(isOn: $settings.wanxiang.translatesEnglish) { label("显示单词的中文翻译", WanxiangOptions.SyncKey.translation) }
                        Toggle(isOn: $settings.wanxiang.spacesEnglish) { label("连续输入单词时自动加空格", WanxiangOptions.SyncKey.spacing) }
                    }
                    .disabled(!settings.wanxiang.englishWords)
                }
            }

            Section {
                NavigationLink("插件") { PluginsView(settings: $settings, plugins: Plugin.load(from: storage.plugins)) }
            }

            Section {
                Button("恢复默认设置", role: .destructive) { isConfirmingReset = true }
                    .disabled(settings.wanxiang == WanxiangOptions())
                    .confirmationDialog("恢复万象的默认设置", isPresented: $isConfirmingReset, titleVisibility: .visible) {
                        Button("恢复默认设置", role: .destructive) { settings.wanxiang = WanxiangOptions() }
                    }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if !sync.isConfigured || !sync.syncsSettings {
                        Text("在“同步设置”中打开“同步万象设置”后，可与电脑共用。")
                    } else {
                        Text("带有 \(Image(systemName: SyncLabel.symbol)) 标记的选项已与电脑同步。")
                    }
                    if let message = sync.settingsError {
                        Text("设置同步失败：\(message)").foregroundStyle(.red)
                    }
                }
            }
        }
        .navigationTitle("万象设置")
        .onDisappear { Task { await sync.syncSettings() } }
    }

    private func label(_ title: String, _ key: String) -> SyncLabel { SyncLabel(title: title, isSynced: isSynced(key)) }

    private func isSynced(_ key: String) -> Bool { sync.isSynced(key, in: settings.wanxiang) }
}

/// 选项名称，已与电脑同步时带有标记。
private struct SyncLabel: View {
    static let symbol = "arrow.triangle.2.circlepath"
    let title: String
    let isSynced: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            if isSynced {
                Image(systemName: Self.symbol)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("已同步")
            }
        }
    }
}

private struct FuzzyView: View {
    @Binding var fuzzy: Set<WanxiangOptions.Fuzzy>
    @Environment(SyncService.self) private var sync

    var body: some View {
        Form {
            Section {
                ForEach(WanxiangOptions.Fuzzy.allCases, id: \.self) { item in
                    Toggle(isOn: Binding {
                        fuzzy.contains(item)
                    } set: { isOn in
                        if isOn { fuzzy.insert(item) } else { fuzzy.remove(item) }
                    }) {
                        SyncLabel(title: item.title, isSynced: sync.isSynced(item.syncKey, value: String(fuzzy.contains(item))))
                    }
                }
            } footer: {
                Text("打开的越多，重码越多。")
            }
        }
        .navigationTitle("模糊音")
    }
}

extension SyncService {
    func isSynced(_ key: String, in options: WanxiangOptions) -> Bool {
        options.syncValues[key].map { isSynced(key, value: $0) } ?? false
    }

    /// 修改后到下次同步之前，取值与上次同步的结果不同，不显示标记。
    func isSynced(_ key: String, value: String) -> Bool {
        guard syncsSettings, isConfigured, let item = syncedSettings[key] else { return false }
        return item.time > 0 && item.value == value
    }
}
