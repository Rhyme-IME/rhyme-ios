import SwiftUI

/// 内置插件的开关和选项，内容由各插件的清单决定。
struct PluginsView: View {
    @Binding var settings: KeyboardSettings
    let plugins: [Plugin]

    var body: some View {
        Form {
            ForEach(plugins) { plugin in
                let setting = Binding { settings.plugins[plugin.id] ?? PluginSettings() } set: { settings.plugins[plugin.id] = $0 }
                Section {
                    Toggle(isOn: setting.isEnabled) {
                        Text(plugin.name)
                        Text("版本 \(plugin.version)")
                    }
                    if setting.wrappedValue.isEnabled {
                        ForEach(plugin.options) { PluginOptionRow(option: $0, setting: setting) }
                    }
                } footer: {
                    Text(plugin.summary + (plugin.schema == settings.layout.schema ? "" : "当前的 9 键布局不使用这个插件。"))
                }
            }
            if plugins.isEmpty { Text("没有内置插件").foregroundStyle(.secondary) }
            Section {} footer: { Text("更改在下次弹出键盘时生效，只保存在本机。") }
        }
        .navigationTitle("插件")
    }
}

private struct PluginOptionRow: View {
    let option: Plugin.Option
    @Binding var setting: PluginSettings

    private var text: Binding<String> {
        Binding { setting.value(option) } set: { setting.values[option.key] = $0 }
    }

    var body: some View {
        switch option.kind {
        case .flag:
            Toggle(isOn: Binding { text.wrappedValue == "true" } set: { text.wrappedValue = String($0) }) { label }
        case .number:
            Stepper(value: Binding { Int(text.wrappedValue) ?? option.range.lowerBound } set: { text.wrappedValue = String($0) }, in: option.range) {
                LabeledContent { Text(text.wrappedValue).monospacedDigit() } label: { label }
            }
        case .words:
            VStack(alignment: .leading, spacing: 6) {
                label
                TextField(option.title, text: text, prompt: Text(option.placeholder ?? ""), axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
            }
        }
    }

    @ViewBuilder private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(option.title)
            if let detail = option.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
        }
    }
}
