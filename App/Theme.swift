import SwiftUI

/// 主 App 界面的颜色。键盘不使用这些颜色，它的取值以 Reference 的采集结果为准。
enum Theme {
    static let accent = color(0x6654C8, 0xB8A8FF)
    /// 选中和强调区域的底色。
    static let soft = color(0xEEEBFF, 0x3E365F)
    static let background = color(0xF4F4FA, 0x16161E)
    static let card = color(0xFFFFFF, 0x272731)
    static let sub = color(0xF8F8FC, 0x31313E)
    static let line = color(0xE7E7F0, 0x3A3944)
    static let ink = color(0x27273B, 0xF4F2FF)
    static let muted = color(0x747487, 0xAAA9BE)
    static let danger = color(0xBB3D50, 0xFF9097)
    static let success = color(0x288267, 0x7FDBC0)
    /// 主要按钮，上面的文字固定为白色，所以深浅色相同。
    static let primary = color(0x705CD2, 0x705CD2)
    static let wave = color(0x9481E3, 0x9481E3)

    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1
            )
        })
    }
}

// MARK: 页面和卡片

/// 一页设置：纵向排列的卡片。
struct Page<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) { content }
                .padding(.horizontal, 15)
                .padding(.top, 6)
                .padding(.bottom, 22)
        }
        .font(.subheadline)
        .foregroundStyle(Theme.ink)
        .background(Theme.background.ignoresSafeArea())
    }
}

extension View {
    /// 标签页的标题栏。
    func tabTitle(_ title: String) -> some View {
        navigationTitle(title).toolbarTitleDisplayMode(.inlineLarge)
    }

    /// 二级页面的标题栏。
    func pageTitle(_ title: String) -> some View {
        navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

/// 一组选项，各行之间自动加分隔线。
struct Card<Content: View, Note: View>: View {
    private let title: String?
    private let content: Content
    private let note: Note

    init(_ title: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder note: () -> Note) {
        self.title = title
        self.content = content()
        self.note = note()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.muted)
                    .padding(.leading, 6)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Line() }
                        row
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                    }
                }
            }
            .cardBackground()
            // 说明可能随状态消失，没有内容时不留间距。
            Group(subviews: note) { notes in
                if !notes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) { notes }
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 6)
                }
            }
        }
    }
}

extension Card where Note == EmptyView {
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, content: content) { EmptyView() }
    }
}

extension View {
    func cardBackground() -> some View {
        padding(.horizontal, 15).background(Theme.card, in: .rect(cornerRadius: 16, style: .continuous))
    }
}

struct Line: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1).accessibilityHidden(true) }
}

/// 沿用程序图标。
struct Logo: View {
    let size: CGFloat

    var body: some View {
        Image("Logo")
            .resizable()
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: size * 0.29, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: 行

/// 选项名称，可以带说明。已与电脑同步的选项带有标记。
struct RowLabel: View {
    static let syncSymbol = "checkmark.icloud"
    let title: String
    var detail: String?
    var isSynced = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(title)
                if isSynced {
                    Image(systemName: Self.syncSymbol)
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                        .accessibilityLabel("已同步")
                }
            }
            if let detail { Text(detail).font(.caption).foregroundStyle(Theme.muted) }
        }
        .opacity(isEnabled ? 1 : 0.42)
    }
}

/// 左侧是名称，右侧是控件。字号很大时改为上下排列。
///
/// 名称不单独朗读，右侧的控件要有自己的无障碍名称。
struct SettingRow<Control: View>: View {
    private let title: String
    private let detail: String?
    private let isSynced: Bool
    private let control: Control
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ title: String, detail: String? = nil, isSynced: Bool = false, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.isSynced = isSynced
        self.control = control()
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            RowLabel(title: title, detail: detail, isSynced: isSynced)
                .layoutPriority(1)
                .accessibilityHidden(true)
            control.frame(maxWidth: .infinity, alignment: typeSize.isAccessibilitySize ? .leading : .trailing)
        }
    }
}

/// 只读的名称和内容。
struct ValueRow: View {
    let title: String
    let value: String

    var body: some View {
        SettingRow(title) {
            Text(value)
                .font(.footnote)
                .foregroundStyle(Theme.muted)
                .accessibilityLabel(title)
                .accessibilityValue(value)
        }
    }
}

/// 输入框，内容靠右。
struct FieldRow: View {
    let title: String
    let prompt: String
    @Binding var text: String
    var isSecure = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        SettingRow(title) {
            Group {
                if isSecure {
                    SecureField(title, text: $text, prompt: Text(prompt))
                } else {
                    TextField(title, text: $text, prompt: Text(prompt))
                }
            }
            .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
            .foregroundStyle(Theme.accent)
            .frame(minHeight: 34)
            .opacity(isEnabled ? 1 : 0.42)
        }
    }
}

struct ProgressRow: View {
    let title: String

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            ProgressView()
        }
        .accessibilityElement(children: .combine)
    }
}

/// 进入下一页或打开网页的行，放在 `NavigationLink` 或 `Link` 里。
struct JumpLabel: View {
    let title: String
    var detail: String?
    var systemImage: String?
    var value = ""
    var isSynced = false
    var isExternal = false
    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth = 20

    var body: some View {
        // 名称由 RowLabel 自己变灰。
        let opacity = isEnabled ? 1 : 0.42
        HStack(spacing: 12) {
            if let systemImage {
                Image(systemName: systemImage)
                    .foregroundStyle(Theme.accent)
                    .frame(width: iconWidth)
                    // textformat 在中文界面会变成“格式”二字，固定显示字母 Aa。
                    .environment(\.locale, Locale(identifier: "en"))
                    .opacity(opacity)
                    .accessibilityHidden(true)
            }
            RowLabel(title: title, detail: detail, isSynced: isSynced)
            Spacer(minLength: 8)
            if !value.isEmpty { Text(value).font(.footnote).foregroundStyle(Theme.muted).opacity(opacity) }
            Image(systemName: isExternal ? "arrow.up.right" : "chevron.right")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
                .opacity(opacity)
                .accessibilityHidden(true)
        }
        .foregroundStyle(Theme.ink)
        .frame(minHeight: 34)
        .contentShape(.rect)
    }
}

// MARK: 控件

/// 卡片里的小按钮。
struct ActionStyle: ButtonStyle {
    enum Kind { case normal, primary, danger }

    var kind = Kind.normal
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .font(.footnote.weight(kind == .primary ? .semibold : .regular))
            .foregroundStyle(kind == .primary ? .white : kind == .danger ? Theme.danger : Theme.ink)
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .frame(minHeight: 36)
            .background(kind == .primary ? Theme.primary : Theme.background, in: shape)
            .overlay { if kind != .primary { shape.strokeBorder(Theme.line) } }
            // 按钮高 36，触摸范围补到 44。
            .contentShape(Rectangle().inset(by: -4))
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.42)
    }
}

extension ButtonStyle where Self == ActionStyle {
    static var action: ActionStyle { ActionStyle() }
    static func action(_ kind: ActionStyle.Kind) -> ActionStyle { ActionStyle(kind: kind) }
}

/// 从菜单中选择一项。
struct ChoiceRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var isSynced = false

    var body: some View {
        let current = options.first { $0.value == selection }?.title ?? ""
        SettingRow(title, isSynced: isSynced) {
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 4) {
                    Text(current)
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                .foregroundStyle(Theme.accent)
                .frame(minHeight: 34)
                .contentShape(.rect)
            }
            .accessibilityLabel(isSynced ? "\(title)，已同步" : title)
            .accessibilityValue(current)
        }
    }
}

struct StepControl: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var unit = ""
    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric(relativeTo: .footnote) private var valueWidth = 38

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(spacing: 0) {
            button("minus", -1)
            Text("\(value)\(unit)").font(.footnote.monospacedDigit()).frame(minWidth: valueWidth)
            button("plus", 1)
        }
        .background(Theme.background, in: shape)
        .overlay { shape.strokeBorder(Theme.line) }
        .opacity(isEnabled ? 1 : 0.42)
        .accessibilityRepresentation {
            Stepper(title, value: $value, in: range).accessibilityValue("\(value)\(unit)")
        }
    }

    private func button(_ symbol: String, _ step: Int) -> some View {
        let isAllowed = range.contains(value + step)
        return Button {
            value = min(max(value + step, range.lowerBound), range.upperBound)
        } label: {
            Image(systemName: symbol)
                .font(.footnote)
                .frame(width: 36, height: 36)
                .contentShape(.rect)
                .opacity(isAllowed ? 1 : 0.35)
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(!isAllowed)
    }
}
