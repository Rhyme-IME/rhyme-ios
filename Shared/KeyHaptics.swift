// 引擎测试在 macOS 上编译本目录，那里没有 UIKit。
#if canImport(UIKit)
import UIKit

/// 按键震动。主 App 用它试震，键盘用它反馈，两边的手感一致。
@MainActor
final class KeyHaptics {
    /// 从弱到强的各档。同一种冲击最强只到 1，再强要换更重的冲击。
    private static let levels: [(style: UIImpactFeedbackGenerator.FeedbackStyle, intensity: CGFloat)] = [
        (.light, 0.4), (.light, 0.7), (.light, 1), (.medium, 1), (.heavy, 1),
    ]

    private let generator: UIImpactFeedbackGenerator
    private let intensity: CGFloat

    /// - Parameter level: 见 `KeyboardSettings.hapticLevel`，超出范围时取最近的一档。
    init(level: Int, view: UIView? = nil) {
        let range = KeyboardSettings.hapticLevels
        let (style, intensity) = Self.levels[min(max(level, range.lowerBound), range.upperBound) - range.lowerBound]
        self.intensity = intensity
        generator = if let view { UIImpactFeedbackGenerator(style: style, view: view) } else { UIImpactFeedbackGenerator(style: style) }
    }

    func prepare() { generator.prepare() }

    func play() {
        generator.impactOccurred(intensity: intensity)
        generator.prepare()
    }
}
#endif
