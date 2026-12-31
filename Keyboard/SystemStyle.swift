import UIKit

// 颜色取自 iOS 27.2 原生键盘的截图像素。
// 深色用半透明白色表示：在原生底色 (32, 32, 32) 上叠加后与截图一致，底色变化时也能随之变化。
extension KeyStyle {
    static var system: KeyStyle {
        KeyStyle(
            cornerRadius: 8.5,
            symbolConfiguration: UIImage.SymbolConfiguration(pointSize: 19),
            foreground: .dynamic(light: .black, dark: .white),
            badgeForeground: .dynamic(light: UIColor(white: 0.8, alpha: 1), dark: UIColor(white: 1, alpha: 0.3)),
            prominentForeground: .white,
            background: .dynamic(light: .white, dark: UIColor(white: 1, alpha: 0.161)),
            pressedInputBackground: .dynamic(light: UIColor(white: 0.87, alpha: 1), dark: UIColor(white: 1, alpha: 0.323)),
            pressedFunctionBackground: .dynamic(light: UIColor(red: 197 / 255, green: 197 / 255, blue: 201 / 255, alpha: 1), dark: UIColor(white: 1, alpha: 0.44)),
            cursorBackground: .dynamic(light: UIColor(red: 242 / 255, green: 242 / 255, blue: 247 / 255, alpha: 1), dark: UIColor(white: 1, alpha: 0.099)),
            // 原生深色气泡是半透明材质，亮度随位置在 53–91 之间变化，这里取中间值。
            calloutBackground: .dynamic(light: .white, dark: UIColor(white: 0.3, alpha: 1)),
            prominentBackground: .systemBlue
        )
    }
}

extension CandidateBar.Style {
    static var system: CandidateBar.Style {
        CandidateBar.Style(
            font: .systemFont(ofSize: 20), foreground: .dynamic(light: .black, dark: .white),
            highlight: .dynamic(light: UIColor(white: 1, alpha: 0.75), dark: UIColor(white: 1, alpha: 0.13)),
            cornerRadius: 9, separator: UIColor(white: 0.5, alpha: 0.35), padding: 10,
            gridLine: .dynamic(light: UIColor(white: 0.55, alpha: 1), dark: UIColor(white: 0.04, alpha: 1)),
            buttonWidth: 45
        )
    }
}

extension UIColor {
    /// 系统会丢掉落在扩展全透明像素上的触摸，按键空隙和候选字周围都要垫一层看不出来的底色。
    /// 浅色用白、深色用黑，叠加后与原底色相差不到 1 级。
    static let touchable = dynamic(light: UIColor(white: 1, alpha: 0.02), dark: UIColor(white: 0, alpha: 0.02))
}

private extension UIColor {
    static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }
}
