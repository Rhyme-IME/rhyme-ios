import UIKit

enum KeyboardPage: Equatable {
    case letters
    case numbers
    case symbols
}

enum KeyAction: Equatable {
    case character(String)
    case backspace
    case shift
    case space
    case enter
    case clear
    case page(KeyboardPage)
    case toggleLanguage
}

struct Key: Equatable {
    enum Face: Equatable {
        case text(String)
        case symbol(String)
    }

    enum Role: Equatable {
        case input
        case function
        /// 强调色按键，例如“发送”“搜索”。
        case prominent
    }

    var action: KeyAction
    var face: Face
    var role = Role.input
    /// 旁白读出的名称。图标按键必须提供。
    var spokenName: String?
    /// 右下角的小字，原生空格键用它标出当前语言。
    var badge: String?
    /// 使用较小的字号。
    var isCompact = false

    /// 按下时弹出放大气泡的按键。9 键的键面是字母组，与实际输入不同，不弹气泡。
    var calloutText: String? {
        guard case .character(let character) = action, face == .text(character) else { return nil }
        return character
    }
}

/// 已经确定位置的按键。布局由外部计算，视图只负责显示和触控。
struct PlacedKey: Equatable {
    let key: Key
    let frame: CGRect
}

/// 按键外观，数值取自原生键盘的采集结果。
struct KeyStyle {
    /// 文字字号，以及基线到键帽顶部的距离（键帽高 43pt 时）。
    struct TextMetrics {
        var size: CGFloat
        var baseline: CGFloat
        /// 相对水平居中的偏移。
        var dx: CGFloat = 0
        /// 键帽上显示的字形，与上屏字符不同时才设置。原生的部分全角标点显示为半角字形。
        var glyph: String?
    }

    /// 与默认字号或基线不同的标点，由原生截图逐个拟合得到。
    private static let punctuation: [String: TextMetrics] = [
        "#": .init(size: 25, baseline: 29, dx: 0.6),
        "-": .init(size: 22, baseline: 26.6), "+": .init(size: 22, baseline: 26.7, dx: 0.4),
        "=": .init(size: 19, baseline: 25.4), "_": .init(size: 21, baseline: 31.7),
        "/": .init(size: 19, baseline: 25.7, dx: -0.4), "\\": .init(size: 19, baseline: 25.7),
        "@": .init(size: 22, baseline: 27.2), "^": .init(size: 16, baseline: 25.5, dx: 0.5),
        "*": .init(size: 28, baseline: 36.9, dx: 0.4), ".": .init(size: 28, baseline: 31.2, dx: 0.6),
        "'": .init(size: 22, baseline: 28.2, glyph: "′"), "·": .init(size: 20, baseline: 29.2, dx: 0.2),
        "—": .init(size: 28, baseline: 28.1, dx: 0.2), "…": .init(size: 26, baseline: 28.2, dx: 0.2),
        "“": .init(size: 22, baseline: 28.4, dx: -0.5), "”": .init(size: 22, baseline: 28.4),
        "、": .init(size: 25, baseline: 28, dx: 0.7), "。": .init(size: 26, baseline: 27.7, dx: 1.3),
        "，": .init(size: 22, baseline: 28.9, dx: 1.4), "：": .init(size: 24, baseline: 30.9, dx: 0.5),
        "；": .init(size: 24, baseline: 31.1, dx: 0.5), "？": .init(size: 23, baseline: 29, dx: 0.4),
        "！": .init(size: 23, baseline: 29.3, dx: -0.4),
        "（": .init(size: 22, baseline: 26.5, glyph: "("), "）": .init(size: 22, baseline: 26.5, glyph: ")"),
        "｛": .init(size: 22, baseline: 26.5, glyph: "{"), "｝": .init(size: 22, baseline: 26.5, dx: -0.3, glyph: "}"),
        "【": .init(size: 22, baseline: 28.8, dx: -1.3), "】": .init(size: 22, baseline: 28.8, dx: 1.3),
        "｜": .init(size: 21, baseline: 25.6), "～": .init(size: 21, baseline: 29.1, dx: 0.9),
        // 以下两组没有找到完全相同的字形，取最接近的。
        "《": .init(size: 23, baseline: 30, glyph: "«"), "》": .init(size: 23, baseline: 29.7, dx: 1.2, glyph: "»"),
        "^_^": .init(size: 12, baseline: 28),
    ]

    static let referenceHeight: CGFloat = 43
    /// 按笔画面积拟合，介于 light（-0.4）和 regular（0）之间。
    static let fontWeight = UIFont.Weight(-0.25)

    var cornerRadius: CGFloat
    var symbolConfiguration: UIImage.SymbolConfiguration
    var foreground: UIColor
    var badgeForeground: UIColor
    var prominentForeground: UIColor
    var background: UIColor
    var pressedInputBackground: UIColor
    var pressedFunctionBackground: UIColor
    /// 长按空格移动光标时，全部按键变为空白并使用这个颜色。
    var cursorBackground: UIColor
    var calloutBackground: UIColor
    var prominentBackground: UIColor

    func background(_ key: Key, pressed: Bool) -> UIColor {
        if pressed, case .character = key.action { return pressedInputBackground }
        if pressed { return pressedFunctionBackground }
        return key.role == .prominent ? prominentBackground : background
    }

    func textMetrics(_ key: Key, _ text: String) -> TextMetrics {
        if key.role == .input {
            if let special = Self.punctuation[text] { return special }
            let isLowercase = text.count == 1 && text.first!.isLowercase
            return TextMetrics(size: isLowercase ? 25 : 22, baseline: 28, dx: isLowercase ? 0.3 : 0)
        }
        switch text {
        case "拼音": return TextMetrics(size: 14, baseline: 27)
        case "#+=": return TextMetrics(size: 13, baseline: 25)
        // 符号页第三行的“123”比字母页底部的小。
        case "123" where key.action == .page(.numbers) && key.isCompact: return TextMetrics(size: 15, baseline: 27.33)
        default: return TextMetrics(size: 18, baseline: 27.33)
        }
    }
}
