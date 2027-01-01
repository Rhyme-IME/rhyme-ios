import UIKit

enum KeyboardPage: Equatable {
    case letters
    case numbers
    case symbols

    /// 点按后仍留在当前页的字符，其余符号都会返回字母页。
    /// 取自 iOS 27.2 原生拼音键盘，见 `Reference` 的 `testPageReturn` 和 `testPageReturnNine`。
    private static let staying = Set("0123456789-/：¥.—～$…".map(String.init))

    /// 在数字页或符号页执行 `action` 后，是否自动返回字母页。
    func returnsToLetters(after action: KeyAction, layout: KeyboardSettings.Layout) -> Bool {
        // 原生 9 键的数字页点按任何键都不返回。
        guard self != .letters, !(self == .numbers && layout == .nine) else { return false }
        return switch action {
        case .character(let text): !Self.staying.contains(text)
        case .space: true
        // 原生 9 键换行后仍留在符号页。
        case .enter: layout == .full
        default: false
        }
    }
}

enum KeyAction: Equatable {
    case character(String)
    case backspace
    case shift
    case space
    case enter
    case clear
    case page(KeyboardPage)
    /// 切换到下一个系统键盘，与地球键相同。
    case nextKeyboard
    /// 直接上屏一段文字，不经过引擎。
    case text(String)
    /// 9 键的标点键，连续点按时依次替换为下一个标点。
    case punctuation
    /// 依次选定拼音行中的下一个音节。
    case choosePinyin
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
    /// 9 键布局的按键，字号和字距与 26 键不同。
    var isNine = false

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
    /// 判断触摸归属时，键帽向外多算的范围。相邻两键的分界线会向对方移动一半。
    var touchOutset = UIEdgeInsets.zero

    var touchFrame: CGRect {
        CGRect(x: frame.minX - touchOutset.left, y: frame.minY - touchOutset.top,
               width: frame.width + touchOutset.left + touchOutset.right, height: frame.height + touchOutset.top + touchOutset.bottom)
    }
}

/// 按键外观，数值取自原生键盘的采集结果。
struct KeyStyle {
    /// 文字字号，以及基线到键帽顶部的距离（键帽高 43pt 时）。
    struct TextMetrics {
        var size: CGFloat
        var baseline: CGFloat
        /// 相对水平居中的偏移。
        var dx: CGFloat = 0
        /// 字距，原生 9 键的字母组和中文功能键带有额外字距。
        var kern: CGFloat = 0
        /// 键帽上显示的字形，与上屏字符不同时才设置。原生的部分全角标点显示为半角字形。
        var glyph: String?
        /// 使用苹方而不是键帽字体。
        var isPingFang = false

        func font(scale: CGFloat) -> UIFont {
            isPingFang ? UIFont(name: "PingFangSC-Regular", size: size * scale) ?? .systemFont(ofSize: size * scale)
                : KeyStyle.font(ofSize: size * scale)
        }
    }

    /// 原生键帽用的是 SF Compact 常规体，不是 SF Pro。大写字母和数字用它渲染后与原生截图逐像素一致。
    /// UIKit 没有公开这个设计的常量，只能用 CoreText 里的名字；取不到时退回系统字体。
    static func font(ofSize size: CGFloat) -> UIFont {
        let system = UIFont.systemFont(ofSize: size)
        let compact = UIFontDescriptor.SystemDesign(rawValue: "NSCTFontUIFontDesignCompact")
        return system.fontDescriptor.withDesign(compact).map { UIFont(descriptor: $0, size: size) } ?? system
    }

    /// 与默认字号或基线不同的标点，由原生截图逐个拟合得到。
    private static let punctuation: [String: TextMetrics] = [
        "#": .init(size: 27, baseline: 28.67, dx: 0.6),
        "-": .init(size: 23, baseline: 26, dx: 0.3), "+": .init(size: 22.5, baseline: 25.8, dx: 0.7),
        "=": .init(size: 22.75, baseline: 25.8, dx: 0.2), "_": .init(size: 26.5, baseline: 30.7, dx: 0.2),
        "/": .init(size: 20.5, baseline: 25.8, dx: 0.1), "\\": .init(size: 20.5, baseline: 25.8, dx: 0.3),
        "@": .init(size: 23, baseline: 26.5), "*": .init(size: 19.5, baseline: 25.6, dx: 0.2, glyph: "∗"),
        ".": .init(size: 25.75, baseline: 30.7, dx: 0.2), "'": .init(size: 23, baseline: 28, dx: 0.2, glyph: "′"),
        "—": .init(size: 21.75, baseline: 25.7, dx: 0.2),
        "(": .init(size: 23, baseline: 26.5), ")": .init(size: 23, baseline: 26.5),
        "（": .init(size: 23, baseline: 26.5, glyph: "("), "）": .init(size: 23, baseline: 26.5, glyph: ")"),
        "[": .init(size: 23, baseline: 26.5), "]": .init(size: 23, baseline: 26.5),
        "{": .init(size: 23, baseline: 26.5, dx: 0.4), "}": .init(size: 23, baseline: 26.5),
        "｛": .init(size: 23, baseline: 26.5, dx: 0.4, glyph: "{"), "｝": .init(size: 23, baseline: 26.5, glyph: "}"),
        "【": .init(size: 22.25, baseline: 28.9, dx: -1.3), "】": .init(size: 22.25, baseline: 28.9, dx: 1.3),
        "｜": .init(size: 20.5, baseline: 25.8, dx: 0.1, glyph: "|"), "～": .init(size: 22.5, baseline: 29.2, dx: 1),
        // 中文标点取苹方的半角字形：全角字形两侧的空白会被系统压缩，不能稳定居中。
        "、": .init(size: 24.25, baseline: 27.6, dx: 0.6, glyph: "､", isPingFang: true),
        "。": .init(size: 24.25, baseline: 27.5, dx: 1.25, glyph: "｡", isPingFang: true),
        "，": .init(size: 19.25, baseline: 28.9, dx: 0.2, glyph: ",", isPingFang: true),
        "：": .init(size: 22, baseline: 27.8, dx: 0.4, glyph: ":", isPingFang: true),
        "；": .init(size: 22, baseline: 27.9, dx: 0.3, glyph: ";", isPingFang: true),
        "？": .init(size: 21.25, baseline: 28.6, dx: 0.5, glyph: "?", isPingFang: true),
        "！": .init(size: 21.5, baseline: 29.1, dx: -0.4, glyph: "!", isPingFang: true),
        // 以下两组没有找到完全相同的字形，取最接近的。
        "《": .init(size: 22.25, baseline: 27.4, dx: 0.3, glyph: "«"), "》": .init(size: 22, baseline: 27.2, dx: 1.3, glyph: "»"),
        "^_^": .init(size: 14.75, baseline: 27.2, dx: -0.3, kern: -3, isPingFang: true),
    ]

    static let referenceHeight: CGFloat = 43
    static let nineReferenceHeight: CGFloat = 47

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

    /// 9 键的键帽高 47pt，这里的基线同样以键帽顶部为准，由视图换算。
    private static func nineMetrics(_ key: Key, _ text: String) -> TextMetrics {
        switch text {
        // 语言切换键与字母组“ABC”文字相同，但字距更紧。
        case "ABC" where key.isCompact: return TextMetrics(size: 16, baseline: 29.67, dx: 0.2, kern: -0.5)
        case "123": return TextMetrics(size: 16, baseline: 28.67, dx: 0.5, kern: -0.25)
        case "#@¥": return TextMetrics(size: 16, baseline: 28.67, dx: 0.4, kern: -0.5)
        case "，。？！": return TextMetrics(size: 15.75, baseline: 28.5, dx: -0.3, kern: 1.5, glyph: ",｡?!", isPingFang: true)
        case ".,:": return TextMetrics(size: 16, baseline: 28.67, kern: 1.5)
        case "拼音", "更多": return TextMetrics(size: 16, baseline: 29)
        case "^_^": return TextMetrics(size: 14.75, baseline: 27.9, dx: -0.7, kern: -3, isPingFang: true)
        default: break
        }
        if text.count == 1 { return TextMetrics(size: 22, baseline: 30, dx: -0.3) }
        if text.first?.isASCII == true { return TextMetrics(size: 16, baseline: 29, kern: 1.75) }
        return TextMetrics(size: 16, baseline: 28.67, dx: 0.6, kern: 2)
    }

    func textMetrics(_ key: Key, _ text: String) -> TextMetrics {
        if key.isNine { return Self.nineMetrics(key, text) }
        if key.role == .input {
            if let special = Self.punctuation[text] { return special }
            let isLowercase = text.count == 1 && text.first!.isLowercase
            // 小写字母取自 iOS 27 真机截图，比模拟器低约 1.7pt。
            return TextMetrics(size: isLowercase ? 24.8 : 23, baseline: isLowercase ? 29.5 : 28, dx: isLowercase ? -0.2 : 0.1)
        }
        switch text {
        case "拼音": return TextMetrics(size: 14, baseline: 26.67, dx: 0.4)
        case "#+=": return TextMetrics(size: 13, baseline: 25)
        // 符号页第三行的“123”比字母页底部的小。
        case "123" where key.action == .page(.numbers) && key.isCompact: return TextMetrics(size: 16, baseline: 26.67, dx: -0.2, kern: -0.25)
        case "123", "ABC": return TextMetrics(size: 19, baseline: 26.67, dx: 0.4)
        default: return TextMetrics(size: 18, baseline: 27)
        }
    }
}
