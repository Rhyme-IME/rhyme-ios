import SwiftUI

/// 万象方案的个性化设置。只在一种布局下有效的选项，在另一种布局下不显示，已保存的值不变。
struct WanxiangView: View {
    @Binding var settings: KeyboardSettings
    let storage: Storage
    @Environment(ModelStore.self) private var model
    @Environment(SyncService.self) private var sync
    @State private var isConfirmingReset = false
    @State private var plugins: [Plugin] = []

    var body: some View {
        let isFull = settings.layout == .full
        Page {
            Card("候选") {
                ChoiceRow(
                    title: "文字", selection: $settings.wanxiang.script,
                    options: WanxiangOptions.Script.allCases.map { ($0, $0.title) }, isSynced: isSynced(WanxiangOptions.SyncKey.script)
                )
                toggle("表情候选", \.emoji, WanxiangOptions.SyncKey.emoji)
                toggle("拼音显示声调", \.showsTones, WanxiangOptions.SyncKey.tones)
                if isFull { toggle("隐藏生僻字", \.hidesRareCharacters, WanxiangOptions.SyncKey.rareCharacters) }
            } note: {
                if !sync.isConfigured || !sync.syncsSettings {
                    Text("在“同步设置”中打开“同步万象设置”后，可与电脑共用。")
                } else {
                    Text("带有 \(Image(systemName: RowLabel.syncSymbol)) 标记的选项已与电脑同步。")
                }
                if let message = sync.settingsError {
                    Text("设置同步失败：\(message)").foregroundStyle(Theme.danger)
                }
            }

            Card("个人习惯") {
                let usesDictionary = settings.wanxiang.usesPersonalDictionary
                let usesContext = usesDictionary && (settings.wanxiang.predictsNextWord || settings.wanxiang.ranksByPersonalContext)
                toggle("记住选词习惯", \.usesPersonalDictionary, detail: "关闭后不再学习，也不使用个人词库")
                toggle("上屏后联想下一个词", \.predictsNextWord).disabled(!usesDictionary)
                toggle("个人上下文调频", \.ranksByPersonalContext, WanxiangOptions.SyncKey.personalContext).disabled(!usesDictionary)
                let isLengthSynced = isSynced(WanxiangOptions.SyncKey.contextLength)
                SettingRow("参考的上文长度", isSynced: isLengthSynced) {
                    StepControl(title: isLengthSynced ? "参考的上文长度，已同步" : "参考的上文长度", value: $settings.wanxiang.maxContextLength, range: WanxiangOptions.contextLengths, unit: " 字")
                }
                .disabled(!usesContext)
                toggle("数字后量词优先", \.prioritizesClassifiers, WanxiangOptions.SyncKey.classifiers, detail: usesContext ? "例如“3”之后输入 jian，首选为“件”" : "需要打开联想或个人上下文调频").disabled(!usesContext)
            } note: {
                Text("“参考的上文长度”是联想和调频参考的汉字数，上一个词超过时不参考。关闭“记住选词习惯”后，已有的词库保留。")
            }

            Card("语法模型") {
                toggle("使用语法模型排序", \.ranksByModel, WanxiangOptions.SyncKey.model)
                NavigationLink { ModelView() } label: { JumpLabel(title: "语法模型", systemImage: "book", value: modelState) }
            } note: {
                Text(model.isEnabled
                    ? "根据上一个词调整候选，例如“吃”之后输入 fan，首选为“饭”。"
                    : "需要先在“语法模型”中下载并启用模型。")
            }

            Card("输入") {
                NavigationLink { FuzzyView(fuzzy: $settings.wanxiang.fuzzy) } label: {
                    JumpLabel(
                        title: "模糊音", systemImage: "keyboard",
                        value: settings.wanxiang.fuzzy.isEmpty ? "关闭" : "\(settings.wanxiang.fuzzy.count) 组",
                        isSynced: SyncItems.fuzzy.keys.allSatisfy(isSynced)
                    )
                }
                toggle("按键纠错", \.corrects, WanxiangOptions.SyncKey.correction)
                toggle("长词补全", \.completes, WanxiangOptions.SyncKey.completion)
                if !isFull { toggle("简码", \.abbreviations) }
                toggle("退格重打时交换候选", \.swapsOnRetype, WanxiangOptions.SyncKey.swapsOnRetype, detail: "上屏后退格再输入相同拼音，第二候选排到最前")
            } note: {
                Text("按键纠错会加入相邻按键的候选，重码随之增多。")
            }

            if isFull {
                Card("混合编码") {
                    toggle("混合编码词库", \.mixedWords, WanxiangOptions.SyncKey.mixedWords)
                    toggle("混合编码自动补全", \.completesMixedWords, WanxiangOptions.SyncKey.mixedCompletion)
                        .disabled(!settings.wanxiang.mixedWords)
                } note: {
                    Text("例如“T恤”“卡拉OK”“3D打印”。")
                }

                Card("英文") {
                    // 插件会关闭万象自带的英文候选，这时开关不起作用。
                    let replacement = plugins.first {
                        $0.schema == settings.layout.schema && $0.replaces.contains("english") && settings.plugins[$0.id]?.isEnabled == true
                    }
                    toggle("英文候选", \.englishWords, WanxiangOptions.SyncKey.english, detail: replacement.map { "已由“\($0.name)”代替" })
                        .disabled(replacement != nil)
                    Group {
                        toggle("显示中文翻译", \.translatesEnglish, WanxiangOptions.SyncKey.translation)
                        toggle("自动加空格", \.spacesEnglish, WanxiangOptions.SyncKey.spacing, detail: "连续输入英文时")
                    }
                    .disabled(!settings.wanxiang.englishWords)
                    pluginsLink
                }
            } else {
                Card { pluginsLink }
            }

            Card {
                Button(role: .destructive) { isConfirmingReset = true } label: {
                    RowLabel(title: "恢复默认设置")
                        .foregroundStyle(Theme.danger)
                        .frame(maxWidth: .infinity, minHeight: Metrics.controlHeight, alignment: .leading)
                        .contentShape(.rect)
                }
                .disabled(settings.wanxiang == WanxiangOptions())
                .confirmationDialog("恢复万象的默认设置", isPresented: $isConfirmingReset, titleVisibility: .visible) {
                    Button("恢复默认设置", role: .destructive) { settings.wanxiang = WanxiangOptions() }
                }
            }
        }
        .tabTitle("万象设置")
        .onAppear { if plugins.isEmpty { plugins = Plugin.load(from: storage.plugins) } }
        .onDisappear { Task { await sync.syncSettings() } }
    }

    private var pluginsLink: some View {
        NavigationLink { PluginsView(settings: $settings, plugins: plugins) } label: {
            JumpLabel(
                title: "插件", systemImage: "puzzlepiece.extension",
                value: plugins.filter { settings.plugins[$0.id]?.isEnabled == true }.map(\.name).joined(separator: "、")
            )
        }
    }

    private var modelState: String {
        switch model.status {
        case .missing: "未安装"
        case .downloading: "正在下载"
        case .verifying: "正在校验"
        case .ready: model.isEnabled ? "已启用" : "已安装"
        }
    }

    private func toggle(_ title: String, _ path: WritableKeyPath<WanxiangOptions, Bool>, _ key: String? = nil, detail: String? = nil) -> some View {
        Toggle(isOn: Binding { settings.wanxiang[keyPath: path] } set: { settings.wanxiang[keyPath: path] = $0 }) {
            RowLabel(title: title, detail: detail, isSynced: key.map(isSynced) ?? false)
        }
    }

    private func isSynced(_ key: String) -> Bool { sync.isSynced(key, in: settings.wanxiang) }
}

private struct FuzzyView: View {
    @Binding var fuzzy: Set<WanxiangOptions.Fuzzy>
    @Environment(SyncService.self) private var sync
    /// 字号很大时自动改为一列。
    @ScaledMetric(relativeTo: .body) private var chipWidth = 120

    var body: some View {
        Page(startsWithTitle: false) {
            Card {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: min(chipWidth, 280)), spacing: 9)], spacing: 9) {
                    ForEach(WanxiangOptions.Fuzzy.allCases, id: \.self) { item in
                        Toggle(item.title, isOn: Binding {
                            fuzzy.contains(item)
                        } set: { isOn in
                            if isOn { fuzzy.insert(item) } else { fuzzy.remove(item) }
                        })
                        .toggleStyle(ChipStyle(isSynced: sync.isSynced(item.syncKey, value: String(fuzzy.contains(item)))))
                    }
                }
                .padding(.vertical, 6)
            } note: {
                Text("打开的越多，重码越多。")
            }
        }
        .pageTitle("模糊音")
    }
}

/// 选择本机与电脑同步哪些选项。
struct SyncItemsView: View {
    @Environment(SyncService.self) private var sync

    var body: some View {
        Page {
            ForEach(SyncItems.groups, id: \.title) { group in
                Card(group.title) {
                    ForEach(group.items, id: \.title) { item in
                        Toggle(isOn: isIncluded(item)) { RowLabel(title: item.title) }
                    }
                } note: {
                    // 放在第一组下面，不用滚动就能看到。
                    if group.title == SyncItems.groups.first?.title {
                        Text("关闭的项只保存在本机，不上传，也不接收其他设备的修改。每台设备分别选择，已上传的内容保留在服务器上。")
                    }
                }
            }
        }
        .pageTitle("同步项")
        .onDisappear { Task { await sync.syncSettings() } }
    }

    private func isIncluded(_ item: SyncItems.Item) -> Binding<Bool> {
        Binding { item.isIncluded(excluding: sync.excludedSettings) } set: { isOn in
            if isOn { sync.excludedSettings.subtract(item.keys) } else { sync.excludedSettings.formUnion(item.keys) }
        }
    }
}

/// 带勾选框的方块。
private struct ChipStyle: ToggleStyle {
    let isSynced: Bool

    func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.isOn
        let shape = Capsule()
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 7) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isOn ? Theme.accent : Theme.muted.opacity(0.6))
                configuration.label
                if isSynced { Image(systemName: RowLabel.syncSymbol).font(.caption) }
            }
            .foregroundStyle(isOn ? Theme.accent : Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isOn ? Theme.soft : .clear, in: shape)
            .overlay { if !isOn { shape.strokeBorder(Theme.line) } }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) {
                configuration.label
                if isSynced { Text("已同步") }
            }
            .toggleStyle(.switch)
        }
    }
}

extension SyncService {
    func isSynced(_ key: String, in options: WanxiangOptions) -> Bool {
        options.syncValues[key].map { isSynced(key, value: $0) } ?? false
    }

    /// 修改后到下次同步之前，取值与上次同步的结果不同，不显示标记。
    func isSynced(_ key: String, value: String) -> Bool {
        guard syncsSettings, isConfigured, !excludedSettings.contains(key), let item = syncedSettings[key] else { return false }
        return item.time > 0 && item.value == value
    }
}
