import SwiftUI
import UIKit

extension View {
    /// 点按输入框以外的位置时收起键盘，不影响按钮和列表原有的点按。
    func dismissesKeyboardOnTap() -> some View { background(KeyboardDismisser()) }
}

/// 手势装在窗口上：SwiftUI 的点按手势会与 Form 里的按钮冲突，也分不清点的是不是输入框。
private struct KeyboardDismisser: UIViewRepresentable {
    func makeUIView(context: Context) -> InstallerView { InstallerView() }
    func updateUIView(_ uiView: InstallerView, context: Context) {}

    final class InstallerView: UIView, UIGestureRecognizerDelegate {
        private lazy var tap: UITapGestureRecognizer = {
            let tap = UITapGestureRecognizer(target: self, action: #selector(dismiss))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            return tap
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            tap.view?.removeGestureRecognizer(tap)
            window?.addGestureRecognizer(tap)
        }

        @objc private func dismiss() { window?.endEditing(true) }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // 弹窗不在根视图里。在弹窗上收起键盘会使它移位，正在点的按钮因此不触发。
            guard let view = touch.view, let root = window?.rootViewController?.view, view.isDescendant(of: root) else { return false }
            return !sequence(first: view, next: \.superview).contains { $0 is any UITextInput }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
