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

    /// “打开系统设置”可能停在设置首页，所以从首页沿 App 里写明的路径走。
    private func enableKeyboard(from app: XCUIApplication) throws {
        app.buttons["打开系统设置"].tap()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 20), "没有打开系统设置")
        // 重新启动以保证从首页开始。
        settings.terminate()
        settings.launch()

        try tapRow(["通用", "General"], in: settings, step: "1-root")
        try tapRow(["键盘", "Keyboard"], in: settings, step: "2-general")
        try tapRow(["键盘", "Keyboards"], in: settings, step: "3-keyboard")
        try tapRow(["添加新键盘", "Add New Keyboard"], in: settings, step: "4-keyboards")
        try tapRow(["Rime"], in: settings, step: "5-add")
        try tapRow(["Rime"], in: settings, step: "6-added")

        let toggle = settings.switches.firstMatch
        let found = toggle.waitForExistence(timeout: 10)
        record(settings, "settings-7-access")
        XCTAssertTrue(found, "找不到“允许完全访问”开关")
        if toggle.value as? String != "1" {
            // 元素范围可能是整行，点右侧才会切换。
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for host in [settings, springboard] {
            let allow = host.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["允许", "Allow"])).firstMatch
            if allow.waitForExistence(timeout: 5) {
                allow.tap()
                break
            }
        }
        settle()
        record(settings, "settings-8-done")
        XCTAssertEqual(toggle.value as? String, "1", "“允许完全访问”没有打开")
    }

    /// 行的文字可能在单元格上，也可能在其中的子元素上；后面还可能跟着数量或省略号。
    private func tapRow(_ names: [String], in settings: XCUIApplication, step: String) throws {
        settle()
        let label = NSCompoundPredicate(orPredicateWithSubpredicates: names.map {
            NSPredicate(format: "label BEGINSWITH %@", $0)
        })
        for attempt in 0..<6 {
            for query in [settings.cells.matching(label), settings.cells.containing(label)] {
                let row = query.firstMatch
                if row.exists, row.isHittable {
                    record(settings, "settings-\(step)")
                    row.tap()
                    return
                }
            }
            // 首次先等待页面加载，之后再滚动查找。
            if attempt == 0 { settle() } else { settings.swipeUp(velocity: .slow) }
        }
        record(settings, "settings-\(step)-missing")
        XCTFail("设置中找不到：\(names[0])（\(step)）")
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(2))
    }

    private func switchToRime(_ app: XCUIApplication) throws {
        let intro = app.buttons.matching(NSPredicate(format: "label IN %@", ["Continue", "继续"])).firstMatch
        let globe = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["Next keyboard", "下一个键盘"])
        ).firstMatch
        for step in 0..<8 {
            if element(app, "切换到英文").waitForExistence(timeout: 5) { return }
            record(app, "rime-switch-\(step)")
            // 首次点地球键会弹出系统引导页，盖住整个键盘，要先关掉。
            if intro.exists, intro.isHittable {
                intro.tap()
            } else if globe.exists {
                globe.tap()
            }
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
