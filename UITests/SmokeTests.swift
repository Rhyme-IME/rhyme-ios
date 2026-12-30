import XCTest

/// 在模拟器里真正弹出 Rime 键盘并打字，验证扩展能启动、引擎能出词、文字能上屏。
/// 模拟器中没有打开“允许完全访问”，因此不覆盖共享词库。
final class SmokeTests: XCTestCase {
    func testTypeWithRimeKeyboard() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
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
