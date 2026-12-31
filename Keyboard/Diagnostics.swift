#if DEBUG
import ObjectiveC
import OSLog
import UIKit
import notify

/// 只在测试版中使用：记录键盘出现时系统内部的状态，用来寻找判断顶部留白的依据。
@MainActor
enum Diagnostics {
    private static let logger = Logger(subsystem: "dev.sor85.rime", category: "layout")
    private static var count = 0

    /// 扩展挂起时收不到通知，但恢复后仍能查到期间有没有发出过。
    private static let tokens: [(name: String, token: Int32)] = [
        "com.apple.mobile.SubstantialTransition",
        "com.apple.springboard.hasBlankedScreen",
        "com.apple.springboard.lockstate",
        "com.apple.springboard.homescreen",
        "com.apple.SpringBoard.frontmostApplicationChanged",
        "com.apple.UIKit.keyboard.changed",
    ].compactMap { name in
        var token: Int32 = 0
        let status = notify_register_check(name, &token)
        logger.notice("系统通知 \(name, privacy: .public) 注册结果 \(status)")
        return status == 0 ? (name, token) : nil
    }

    static func reportNotifications(_ event: String) {
        let changed = tokens.filter { item in
            var flag: Int32 = 0
            return notify_check(item.token, &flag) == 0 && flag != 0
        }.map(\.name)
        logger.notice("系统通知 \(event, privacy: .public)：\(changed.joined(separator: " "), privacy: .public)")
    }

    static func dump(_ controller: UIInputViewController, padding: CGFloat) {
        var roots: [(String, NSObject)] = [("controller", controller)]
        var view: UIView? = controller.view
        while let current = view {
            roots.append(("view", current))
            view = current.superview
        }
        if let window = controller.view.window {
            if let root = window.rootViewController { roots.append(("root", root)) }
            if let scene = window.windowScene { roots.append(("scene", scene)) }
        }
        for (name, getter) in [
            ("UIRemoteKeyboards", "sharedRemoteKeyboards"), ("UIKeyboardImpl", "activeInstance"),
            ("UIPeripheralHost", "sharedInstance"), ("UIKeyboardPreferencesController", "sharedPreferencesController"),
        ] {
            let selector = NSSelectorFromString(getter)
            guard let type = NSClassFromString(name) as? NSObject.Type, type.responds(to: selector),
                  let object = type.perform(selector)?.takeUnretainedValue() as? NSObject else { continue }
            roots.append((name, object))
        }

        var seen = Set<ObjectIdentifier>()
        var text = "留白 \(padding) 键盘高 \(controller.view.bounds.height)\n"
        for (name, object) in roots where seen.insert(ObjectIdentifier(object)).inserted {
            text += "\n#### \(name) \(type(of: object))\n" + describe(object)
            guard !(object is UIView) else { continue }
            for (field, child) in children(of: object) where seen.insert(ObjectIdentifier(child)).inserted {
                text += "\n## \(name).\(field) \(type(of: child))\n" + describe(child)
            }
        }
        count += 1
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let stamp = Int(Date().timeIntervalSince1970)
        try? text.write(to: folder.appendingPathComponent("rime-dump-\(stamp)-\(count).txt"), atomically: true, encoding: .utf8)
        logger.notice("已导出 rime-dump-\(stamp)-\(count)")
    }

    private static func describe(_ object: NSObject) -> String {
        let selector = NSSelectorFromString("_ivarDescription")
        guard object.responds(to: selector) else { return "\(object)" }
        return object.perform(selector)?.takeUnretainedValue() as? String ?? "无"
    }

    /// 只展开 UIKit 自己的普通对象。XPC 代理会把调用转发给宿主，不能访问。
    private static func children(of object: NSObject) -> [(String, NSObject)] {
        var result: [(String, NSObject)] = []
        var type: AnyClass? = Swift.type(of: object)
        while let current = type, current != NSObject.self, current != UIResponder.self {
            defer { type = class_getSuperclass(current) }
            guard NSStringFromClass(current).hasPrefix("UI") || NSStringFromClass(current).hasPrefix("_UI") else { continue }
            var total: UInt32 = 0
            guard let fields = class_copyIvarList(current, &total) else { continue }
            defer { free(fields) }
            for index in 0..<Int(total) {
                guard let encoding = ivar_getTypeEncoding(fields[index]).map({ String(cString: $0) }),
                      encoding.hasPrefix("@\"UI") || encoding.hasPrefix("@\"_UI"),
                      let name = ivar_getName(fields[index]).map({ String(cString: $0) }),
                      let value = object_getIvar(object, fields[index]) as? NSObject,
                      !(value is UIView) else { continue }
                result.append((name, value))
            }
        }
        return result
    }
}
#endif
