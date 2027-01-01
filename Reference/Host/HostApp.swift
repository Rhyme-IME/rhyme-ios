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
        let reset = UIButton(type: .system, primaryAction: UIAction(title: "重置") { [weak view] _ in
            view?.unmarkText()
            view?.text = "x"
        })
        reset.accessibilityIdentifier = "reset"
        reset.frame = CGRect(x: 150, y: 300, width: 100, height: 60)
        view.addSubview(reset)
        let dump = UIButton(type: .system)
        dump.setTitle("图层", for: .normal)
        dump.addAction(UIAction { [weak dump] _ in dump?.accessibilityValue = LayerDump.keyboard() }, for: .touchUpInside)
        dump.accessibilityIdentifier = "dump"
        dump.frame = CGRect(x: 270, y: 300, width: 100, height: 60)
        view.addSubview(dump)
        let keys = UIButton(type: .system)
        keys.setTitle("属性", for: .normal)
        keys.addAction(UIAction { [weak keys] _ in keys?.accessibilityValue = KeyDump.keyboard() }, for: .touchUpInside)
        keys.accessibilityIdentifier = "keys"
        keys.frame = CGRect(x: 30, y: 300, width: 100, height: 60)
        view.addSubview(keys)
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
        let modes = UITextInputMode.activeInputModes
        // 供测试核对：找不到目标键盘时不能悄悄换成别的键盘。
        accessibilityLabel = modes.map(Self.layoutIdentifier).joined(separator: " | ")
        return modes.first { Self.layoutIdentifier($0).contains(wanted) } ?? super.textInputMode
    }

    /// `identifier` 只有语言（如 zh_Hans-Pinyin），布局信息在 `identifierWithLayouts` 里。
    private static func layoutIdentifier(_ mode: UITextInputMode) -> String {
        for key in ["identifierWithLayouts", "identifier"] where mode.responds(to: NSSelectorFromString(key)) {
            if let value = mode.value(forKey: key) as? String { return value }
        }
        return ""
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { self.becomeFirstResponder() }
    }
}

/// 导出系统键盘的图层属性。截图会丢掉超出普通白色的亮度和混合方式，只能从图层上看到。
private enum LayerDump {
    static func keyboard() -> String {
        let selector = NSSelectorFromString("allWindowsIncludingInternalWindows:onlyVisibleWindows:")
        guard let method = class_getClassMethod(UIWindow.self, selector) else { return "没有窗口接口" }
        typealias Function = @convention(c) (AnyClass, Selector, Bool, Bool) -> [UIWindow]
        let windows = unsafeBitCast(method_getImplementation(method), to: Function.self)(UIWindow.self, selector, true, false)
        var lines: [String] = []
        for window in windows {
            lines.append("== \(type(of: window)) \(window.frame)")
            if String(describing: type(of: window)).contains("Keyboard") || String(describing: type(of: window)).contains("Effects") {
                walk(window.layer, 0, &lines)
            }
        }
        return lines.joined(separator: "\n")
    }

    /// 滤镜的默认描述只有名称，颜色矩阵要单独读取，内容是 4 行 5 列的浮点数。
    private static func describe(_ filter: NSObject) -> String {
        // 只读颜色矩阵类滤镜，其他滤镜没有这个键。
        guard "\(filter)".lowercased().contains("colormatrix") else { return "\(filter)：不是颜色矩阵" }
        guard let boxed = filter.value(forKey: "inputColorMatrix") as? NSValue else { return "\(filter)参数{没有矩阵}" }
        var size = 0
        NSGetSizeAndAlignment(boxed.objCType, &size, nil)
        guard size == 80 else { return "\(filter)参数{\(size) 字节 \(boxed)}" }
        var matrix = [Float](repeating: 0, count: 20)
        matrix.withUnsafeMutableBytes { boxed.getValue($0.baseAddress!, size: 80) }
        return "\(filter)参数{\(matrix)}"
    }

    private static func walk(_ layer: CALayer, _ depth: Int, _ lines: inout [String]) {
        guard lines.count < 1500 else { return }
        var parts = ["\(type(of: layer))", layer.delegate.map { "\(type(of: $0))" } ?? "-", "\(layer.frame)"]
        if let color = layer.backgroundColor { parts.append("背景 \(color)") }
        if layer.opacity != 1 { parts.append("透明度 \(layer.opacity)") }
        if layer.isHidden { parts.append("隐藏") }
        // CALayer 对未定义的键返回 nil，不会抛异常。
        for key in ["compositingFilter", "filters", "backgroundFilters", "contentsFormat", "wantsExtendedDynamicRangeContent",
                    "preferredDynamicRange", "contentsHeadroom", "contentsMultiplyColor", "contents"] {
            guard let value = layer.value(forKey: key) else { continue }
            parts.append("\(key)=\(String(describing: value).prefix(160).replacingOccurrences(of: "\n", with: " "))")
        }
        for case let filter as NSObject in layer.filters ?? [] { parts.append(describe(filter)) }
        lines.append(String(repeating: " ", count: depth) + parts.joined(separator: " | "))
        layer.sublayers?.forEach { walk($0, depth + 1, &lines) }
    }
}

/// 导出系统键盘每一页的按键，以及点按后是否返回字母页。
///
/// 依据是 UIKit 中的 `-[UIKeyboardLayoutStar upActionFlagsForKey:]`：按键带有 more-after 属性时，抬起后换回另一页。
private enum KeyDump {
    static func keyboard() -> String {
        let active = NSSelectorFromString("activeInstance")
        guard let type = NSClassFromString("UIKeyboardImpl") as? NSObject.Type, type.responds(to: active),
              let instance = type.perform(active)?.takeUnretainedValue() as? NSObject,
              let keyboard = object(object(instance, "_layout"), "keyboard") else { return "没有读到键盘" }
        var lines = ["键盘 \(text(keyboard, "name"))", "属性名 \(moreAfter) \(conditionalMoreAfter)"]
        walk(keyboard, "", &lines)
        return lines.joined(separator: "\n")
    }

    private static let moreAfter = attribute("UIKBAttributeNameMoreAfter", "more-after")
    private static let conditionalMoreAfter = attribute("UIKBAttributeNameConditionalMoreAfter", "conditional-more-after")

    private static func attribute(_ symbol: String, _ fallback: String) -> String {
        guard let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), symbol) else { return fallback }
        return address.load(as: NSString.self) as String
    }

    private static func object(_ target: NSObject?, _ name: String) -> NSObject? {
        let selector = NSSelectorFromString(name)
        guard let target, target.responds(to: selector) else { return nil }
        return target.perform(selector)?.takeUnretainedValue() as? NSObject
    }

    private static func text(_ target: NSObject, _ name: String) -> String { object(target, name) as? String ?? "" }

    private static func flag(_ key: NSObject, _ property: String) -> Bool {
        let selector = NSSelectorFromString("boolForProperty:")
        guard key.responds(to: selector) else { return false }
        typealias Function = @convention(c) (NSObject, Selector, NSString) -> Bool
        return unsafeBitCast(key.method(for: selector), to: Function.self)(key, selector, property as NSString)
    }

    private static func walk(_ node: NSObject, _ path: String, _ lines: inout [String]) {
        guard lines.count < 3000 else { return }
        let children = object(node, "subtrees") as? [NSObject] ?? []
        if children.isEmpty {
            let value = text(node, "representedString")
            guard !value.isEmpty else { return }
            let flags = (flag(node, moreAfter) ? "返回 " : "") + (flag(node, conditionalMoreAfter) ? "条件返回" : "")
            lines.append("\(path)\t\(text(node, "name"))\t\(value.debugDescription)\t\(flags)")
        }
        for child in children { walk(child, path.isEmpty ? text(child, "name") : path, &lines) }
    }
}
