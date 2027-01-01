import CoreGraphics
import Foundation

/// 一次“长按空格移动光标”的手势：把手指的移动换算成光标要移动的 UTF-16 长度。
///
/// 步骤与 Hex 的 `trackpadStep` 相同，排版和速度规则见 `TrackpadCursor`。
struct TrackpadGesture {
    /// 按住多久进入光标模式。数值取自 UIKit 27.3 中原生键盘的长按空格手势：
    /// `_configureLongPressRecognizer:` 设为 0.375 秒。上一个键刚抬起时它会再加 0.4 秒以防误触，
    /// 这时先到的是 `responsivenessDelay` 的 0.5 秒。
    /// - Parameter idle: 从上一个键抬起到按下空格的时间。
    static func holdDelay(idle: TimeInterval) -> TimeInterval {
        idle > 0.375 ? 0.375 : 0.5
    }
    /// 进入之前手指滑动超过这个距离，仍按普通的空格处理。
    static let holdSlop: CGFloat = 10

    typealias Context = () -> (before: String, after: String)

    private var state: TrackpadCursor.State
    private var path: [TrackpadCursor.Sample]
    private let width: (Character) -> CGFloat

    /// - Parameter width: 字符在输入框里的宽度。扩展读不到真实字体，按系统正文字体估算。
    init(at point: CGPoint, time: TimeInterval, keyboardWidth: CGFloat, lineHeight: CGFloat, context: Context, width: @escaping (Character) -> CGFloat) {
        let text = context()
        self.width = width
        path = [.init(time: time, point: point)]
        state = .init(
            before: text.before, after: text.after,
            wrapWidth: TrackpadCursor.wrapWidth(forWidth: keyboardWidth), lineHeight: lineHeight, width: width
        )
    }

    mutating func move(to point: CGPoint, time: TimeInterval, context: Context) -> Int {
        let last = path.last ?? .init(time: time, point: point)
        let sample = TrackpadCursor.Sample(time: time, point: point)
        path = time > last.time ? path.suffix(7) + [sample] : [sample]
        let gain = TrackpadCursor.gain(speed: TrackpadCursor.speed(along: path))
        let dx = point.x - last.point.x, dy = point.y - last.point.y
        let isVertical = path.count > 1 ? TrackpadCursor.isVertical(path) : abs(dy) > abs(dx)
        let offset = state.move(by: CGVector(dx: dx * gain, dy: dy * gain), at: time, vertical: isVertical)
        return offset + (catchUp(context) ? state.settle(at: time) : 0)
    }

    /// 宿主只提供光标附近的文字，移动后会陆续给出更多，这时要重新对齐光标。
    mutating func refresh(time: TimeInterval, context: Context) -> Int {
        _ = catchUp(context)
        return state.settle(at: time)
    }

    mutating func end(time: TimeInterval) -> Int {
        state.settle(at: time, lifting: true)
    }

    private mutating func catchUp(_ context: Context) -> Bool {
        guard state.nearsEdge else { return false }
        let text = context()
        return state.catchUp(before: text.before, after: text.after, width: width)
    }
}
