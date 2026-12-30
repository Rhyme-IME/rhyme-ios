import XCTest

/// 在模拟器里真正弹出 Rime 键盘并打字，验证扩展能启动、引擎能出词、文字能上屏。
/// 键盘按用户的实际步骤启用：从 App 进入系统设置，打开 Rime 和“允许完全访问”。
final class SmokeTests: XCTestCase {
    func testTypeWithRimeKeyboard() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        try enableKeyboard(from: app)
        app.activate()
        let field = app.descendants(matching: .any).matching(
            NSPredicate(format: "placeholderValue == %@ OR label == %@", "试输入", "试输入")
        ).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), "找不到输入框")
        field.tap()

        try switchToRime(app)
        record(app, "rime-idle")
        for name in ["n", "i", "h", "a", "o"] { element(app, name).tap() }
        let candidate = element(app, "你好")
        let appeared = candidate.waitForExistence(timeout: 15)
        record(app, "rime-composing")
        XCTAssertTrue(appeared, "没有出现候选“你好”")
        candidate.tap()

        let committed = expectation(for: NSPredicate(format: "value == %@", "你好"), evaluatedWith: field)
        let result = XCTWaiter.wait(for: [committed], timeout: 10)
        record(app, "rime-committed")
        XCTAssertEqual(result, .completed, "输入框内容：\(String(describing: field.value))")
    }

    private func element(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.descendants(matching: .any)[name].firstMatch
    }

    private func enableKeyboard(from app: XCUIApplication) throws {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        app.buttons["打开系统设置"].tap()
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 20), "没有打开系统设置")

        let keyboards = settings.descendants(matching: .any).matching(
            NSPredicate(format: "label IN %@", ["键盘", "Keyboards"])
        ).firstMatch
        let found = keyboards.waitForExistence(timeout: 15)
        record(settings, "settings-app")
        XCTAssertTrue(found, "App 的设置页中没有“键盘”")
        keyboards.tap()

        try turnOn(["Rime"], in: settings)
        try turnOn(["允许完全访问", "Allow Full Access"], in: settings)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for host in [settings, springboard] {
            let allow = host.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["允许", "Allow"])).firstMatch
            if allow.waitForExistence(timeout: 5) {
                allow.tap()
                break
            }
        }
        record(settings, "settings-keyboard")
    }

    private func turnOn(_ names: [String], in settings: XCUIApplication) throws {
        let toggle = settings.switches.matching(NSPredicate(format: "label IN %@", names)).firstMatch
        let found = toggle.waitForExistence(timeout: 10)
        if !found { record(settings, "settings-missing") }
        XCTAssertTrue(found, "找不到开关：\(names[0])")
        guard toggle.value as? String != "1" else { return }
        // 元素范围是整行，点中间不会切换，要点右侧的开关。
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    private func switchToRime(_ app: XCUIApplication) throws {
        for _ in 0..<4 {
            if element(app, "切换到英文").waitForExistence(timeout: 10) { return }
            let globe = app.buttons.matching(
                NSPredicate(format: "label IN %@", ["Next keyboard", "下一个键盘"])
            ).firstMatch
            guard globe.exists else { break }
            globe.tap()
        }
        record(app, "rime-missing")
        XCTFail("没有切换到 Rime 键盘")
    }

    private func record(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot(), quality: .original)
        let tree = XCTAttachment(string: app.debugDescription)
        for attachment in [image, tree] {
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
