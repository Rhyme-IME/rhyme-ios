import SwiftUI

/// 万象方案的个性化设置。只在一种布局下有效的选项，在另一种布局下不显示，已保存的值不变。
struct WanxiangView: View {
    @Binding var settings: KeyboardSettings
    @Environment(ModelStore.self) private var model
    @State private var isConfirmingReset = false

    var body: some View {
        let isFull = settings.layout == .full
        Form {
            Section("候选") {
                Picker("字形", selection: $settings.wanxiang.script) {
                    ForEach(WanxiangOptions.Script.allCases, id: \.self) { Text($0.title) }
                }
                Toggle("表情候选", isOn: $settings.wanxiang.emoji)
                Toggle("拼音显示声调", isOn: $settings.wanxiang.showsTones)
                if isFull {
                    Toggle("隐藏生僻字", isOn: $settings.wanxiang.hidesRareCharacters)
                }
            }

            Section {
                Toggle("使用个人词库", isOn: $settings.wanxiang.usesPersonalDictionary)
                Group {
                    Toggle("上屏后联想下一个词", isOn: $settings.wanxiang.predictsNextWord)
                    Toggle("个人上下文调频", isOn: $settings.wanxiang.ranksByPersonalContext)
                }
                .disabled(!settings.wanxiang.usesPersonalDictionary)
            } header: {
                Text("个人习惯")
            } footer: {
                Text("个人上下文调频根据上一个词调整候选顺序。关闭个人词库后，不再使用也不再记录输入习惯，已有的词库不会删除。")
            }

            Section {
                Toggle("语言模型调频", isOn: $settings.wanxiang.ranksByModel)
            } footer: {
                Text(model.isEnabled
                    ? "用语言模型判断与上一个词的搭配，例如“吃”之后输入 fan，首选为“饭”。"
                    : "需要先在“语言模型”中下载并启用模型，目前不起作用。")
            }

            Section {
                NavigationLink {
                    FuzzyView(fuzzy: $settings.wanxiang.fuzzy)
                } label: {
                    LabeledContent("模糊音", value: settings.wanxiang.fuzzy.isEmpty ? "关闭" : "\(settings.wanxiang.fuzzy.count) 组")
                }
                Toggle("按键纠错", isOn: $settings.wanxiang.corrects)
                Toggle("长词补全", isOn: $settings.wanxiang.completes)
                if !isFull {
                    Toggle("简码", isOn: $settings.wanxiang.abbreviations)
                }
                Toggle("退格重打时交换前两个候选", isOn: $settings.wanxiang.swapsOnRetype)
            } header: {
                Text("输入")
            } footer: {
                Text("按键纠错会加入相邻按键的候选，重码随之增多。")
            }

            if isFull {
                Section("英文") {
                    Toggle("英文单词候选", isOn: $settings.wanxiang.englishWords)
                    Group {
                        Toggle("显示单词的中文翻译", isOn: $settings.wanxiang.translatesEnglish)
                        Toggle("连续输入单词时自动加空格", isOn: $settings.wanxiang.spacesEnglish)
                    }
                    .disabled(!settings.wanxiang.englishWords)
                }
            }

            Section {
                Button("恢复默认设置", role: .destructive) { isConfirmingReset = true }
                    .disabled(settings.wanxiang == WanxiangOptions())
                    .confirmationDialog("恢复万象的默认设置", isPresented: $isConfirmingReset, titleVisibility: .visible) {
                        Button("恢复默认设置", role: .destructive) { settings.wanxiang = WanxiangOptions() }
                    }
            } footer: {
                Text("更改在下次弹出键盘时生效。这些设置只保存在本机，不参与同步。")
            }
        }
        .navigationTitle("万象设置")
    }
}

private struct FuzzyView: View {
    @Binding var fuzzy: Set<WanxiangOptions.Fuzzy>

    var body: some View {
        Form {
            Section {
                ForEach(WanxiangOptions.Fuzzy.allCases, id: \.self) { item in
                    Toggle(item.title, isOn: Binding {
                        fuzzy.contains(item)
                    } set: { isOn in
                        if isOn { fuzzy.insert(item) } else { fuzzy.remove(item) }
                    })
                }
            } footer: {
                Text("打开后，两种读音可以互相代替，重码随之增多。")
            }
        }
        .navigationTitle("模糊音")
    }
}
