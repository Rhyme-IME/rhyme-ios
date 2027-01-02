import SwiftUI

private extension Plugin {
    /// 与电脑端一致：代替英文候选的插件用字母图标，其余用拼图。
    var symbol: String { replaces.contains("english") ? "textformat" : "puzzlepiece.extension" }
}

/// 内置插件的列表，点按后在二级页面中修改选项。
struct PluginsView: View {
    @Binding var settings: KeyboardSettings
    let plugins: [Plugin]

    var body: some View {
        Page {
            if plugins.isEmpty {
                EmptyState(systemImage: "puzzlepiece.extension", text: "没有内置插件")
            } else {
                Card("内置插件") {
                    ForEach(plugins) { plugin in
                        NavigationLink { PluginView(settings: $settings, plugin: plugin) } label: {
                            JumpLabel(
                                title: plugin.name, detail: "版本 \(plugin.version)", systemImage: plugin.symbol,
                                value: settings.plugins[plugin.id]?.isEnabled == true ? "已启用" : "未启用"
                            )
                        }
                    }
                }
            }
        }
        .pageTitle("插件")
    }
}

/// 一个插件的开关和选项，内容由它的清单决定。
struct PluginView: View {
    @Binding var settings: KeyboardSettings
    let plugin: Plugin

    var body: some View {
        let setting = Binding { settings.plugins[plugin.id] ?? PluginSettings() } set: { settings.plugins[plugin.id] = $0 }
        Page(startsWithTitle: false) {
            Card {
                Toggle(isOn: setting.isEnabled) { RowLabel(title: "启用插件", detail: "版本 \(plugin.version)") }
            } note: {
                Text(plugin.summary + (plugin.schema == settings.layout.schema ? "" : "当前的 9 键布局不使用这个插件。"))
                Text((plugin.replaces.contains("english") ? "启用后代替“万象设置”里的英文单词候选。" : "") + "插件设置只保存在本机。")
            }
            Group {
                options("选项", plugin.options.filter { $0.kind != .words }, setting)
                options("词表", plugin.options.filter { $0.kind == .words }, setting)
            }
            .disabled(!setting.wrappedValue.isEnabled)
        }
        .pageTitle(plugin.name)
    }

    @ViewBuilder private func options(_ title: String, _ options: [Plugin.Option], _ setting: Binding<PluginSettings>) -> some View {
        if !options.isEmpty {
            Card(title) {
                ForEach(options) { PluginOptionRow(option: $0, setting: setting) }
            }
        }
    }
}

private struct PluginOptionRow: View {
    let option: Plugin.Option
    @Binding var setting: PluginSettings
    @Environment(\.isEnabled) private var isEnabled

    private var text: Binding<String> {
        Binding { setting.value(option) } set: { setting.values[option.key] = $0 }
    }

    var body: some View {
        switch option.kind {
        case .flag:
            Toggle(isOn: Binding { text.wrappedValue == "true" } set: { text.wrappedValue = String($0) }) { label }
        case .number:
            SettingRow(option.title, detail: option.detail) {
                StepControl(
                    title: option.title,
                    value: Binding { Int(text.wrappedValue) ?? option.range.lowerBound } set: { text.wrappedValue = String($0) },
                    range: option.range
                )
                .accessibilityHint(option.detail ?? "")
            }
        case .words:
            VStack(alignment: .leading, spacing: 8) {
                label
                TextField(option.title, text: text, prompt: Text(option.placeholder ?? ""), axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .background(Theme.background, in: .rect(cornerRadius: 10, style: .continuous))
                    .opacity(isEnabled ? 1 : 0.42)
            }
            .padding(.vertical, 4)
        }
    }

    private var label: some View { RowLabel(title: option.title, detail: option.detail) }
}

/// 列表为空时的占位。
struct EmptyState: View {
    let systemImage: String
    let text: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage).font(.title).accessibilityHidden(true)
            Text(text)
        }
        .foregroundStyle(Theme.muted)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 54)
    }
}
