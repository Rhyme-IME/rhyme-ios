import SwiftUI
import UIKit

/// 只用于采集系统键盘参考数据的宿主 App，不随产品发布。
@main
struct HostApp: App {
    var body: some Scene {
        WindowGroup {
            PinnedInput()
                .ignoresSafeArea(.keyboard)
        }
    }
}

private struct PinnedInput: UIViewRepresentable {
    func makeUIView(context: Context) -> PinnedTextView {
        let view = PinnedTextView()
        view.font = .systemFont(ofSize: 20)
        view.accessibilityIdentifier = "input"
        return view
    }

    func updateUIView(_ uiView: PinnedTextView, context: Context) {}
}

/// 通过环境变量 KB_ID 固定要弹出的系统键盘。
/// 26 键和 9 键拼音的 primaryLanguage 相同，只能靠内部 identifier 区分。
final class PinnedTextView: UITextView {
    override var textInputContextIdentifier: String? { nil }

    override var textInputMode: UITextInputMode? {
        let wanted = ProcessInfo.processInfo.environment["KB_ID"] ?? ""
        let match = UITextInputMode.activeInputModes.first {
            ($0.value(forKey: "identifier") as? String)?.contains(wanted) == true
        }
        return match ?? super.textInputMode
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { self.becomeFirstResponder() }
    }
}
