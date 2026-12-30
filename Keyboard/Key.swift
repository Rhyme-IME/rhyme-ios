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
    var isSelected = false
}

/// 已经确定位置的按键。布局由外部计算，视图只负责显示和触控。
struct PlacedKey: Equatable {
    let key: Key
    let frame: CGRect
}

/// 按键外观，数值取自原生键盘的采集结果。
struct KeyStyle {
    var cornerRadius: CGFloat
    var inputFont: UIFont
    var functionFont: UIFont
    var symbolConfiguration: UIImage.SymbolConfiguration
    var foreground: UIColor
    var prominentForeground: UIColor
    var inputBackground: UIColor
    var functionBackground: UIColor
    var prominentBackground: UIColor
    var pressedInputBackground: UIColor
    var pressedFunctionBackground: UIColor

    func background(_ key: Key, pressed: Bool) -> UIColor {
        switch key.role {
        case .input: pressed ? pressedInputBackground : inputBackground
        case .function: pressed || key.isSelected ? pressedFunctionBackground : functionBackground
        case .prominent: pressed ? pressedFunctionBackground : prominentBackground
        }
    }
}
