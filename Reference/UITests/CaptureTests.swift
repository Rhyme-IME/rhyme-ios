import XCTest

/// 采集 iOS 原生键盘的截图和每个按键的坐标，作为还原键盘样式的依据。
final class CaptureTests: XCTestCase {
    private struct Node: Encodable {
        let type: UInt
        let identifier: String
        let label: String
        let x, y, width, height: Double
        let children: [Node]

        init(_ snapshot: XCUIElementSnapshot) {
            type = snapshot.elementType.rawValue
            identifier = snapshot.identifier
            label = snapshot.label
            x = snapshot.frame.minX
            y = snapshot.frame.minY
            width = snapshot.frame.width
            height = snapshot.frame.height
            children = snapshot.children.map(Node.init)
        }
    }

    override func setUp() {
        continueAfterFailure = true
    }

    func testPinyin26Light() throws { try capture26(.light) }
    func testPinyin26Dark() throws { try capture26(.dark) }
    func testPinyin9Light() throws { try capture9(.light) }
    func testPinyin9Dark() throws { try capture9(.dark) }
    func testEnglishLight() throws { try captureEnglish(.light) }
    func testEnglishDark() throws { try captureEnglish(.dark) }

    private func capture26(_ appearance: XCUIDevice.Appearance) throws {
        let app = launch("sw=Pinyin-Simplified", appearance)
        let name = "pinyin26-\(suffix(appearance))"
        try record(app, "\(name)-idle")
        for key in ["n", "i", "h", "a", "o"] { tap(app, [key, key.uppercased()]) }
        try record(app, "\(name)-composing")
        app.terminate()

        let pages = launch("sw=Pinyin-Simplified", appearance)
        tap(pages, ["more", "numbers", "123", "数字"])
        try record(pages, "\(name)-numbers")
        tap(pages, ["shift", "symbols", "#+=", "符号"])
        try record(pages, "\(name)-symbols")
    }

    private func capture9(_ appearance: XCUIDevice.Appearance) throws {
        let app = launch("sw=Pinyin10-Simplified", appearance)
        let name = "pinyin9-\(suffix(appearance))"
        try record(app, "\(name)-idle")
        for key in ["MNO", "GHI", "GHI", "ABC", "MNO"] { tap(app, [key, key.lowercased()]) }
        try record(app, "\(name)-composing")
        app.terminate()

        let pages = launch("sw=Pinyin10-Simplified", appearance)
        tap(pages, ["more", "numbers", "123", "数字"])
        try record(pages, "\(name)-numbers")
    }

    private func captureEnglish(_ appearance: XCUIDevice.Appearance) throws {
        let app = launch("en_US", appearance)
        let name = "english-\(suffix(appearance))"
        try record(app, "\(name)-shifted")
        tap(app, ["H", "h"])
        try record(app, "\(name)-lower")
        tap(app, ["more", "numbers", "123"])
        try record(app, "\(name)-numbers")
        tap(app, ["shift", "symbols", "#+="])
        try record(app, "\(name)-symbols")
    }

    private func suffix(_ appearance: XCUIDevice.Appearance) -> String {
        appearance == .dark ? "dark" : "light"
    }

    private func launch(_ keyboard: String, _ appearance: XCUIDevice.Appearance) -> XCUIApplication {
        XCUIDevice.shared.appearance = appearance
        let app = XCUIApplication()
        app.launchEnvironment["KB_ID"] = keyboard
        app.launch()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 20), "键盘没有弹出")
        settle()
        return app
    }

    /// 系统键盘的按键标识会随语言变化，依次尝试候选名称。
    private func tap(_ app: XCUIApplication, _ names: [String]) {
        let keyboard = app.keyboards.firstMatch
        for name in names {
            for query in [keyboard.keys, keyboard.buttons] {
                let element = query[name].firstMatch
                if element.exists, element.isHittable {
                    element.tap()
                    settle()
                    return
                }
            }
        }
        XCTFail("找不到按键：\(names)")
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
    }

    private func record(_ app: XCUIApplication, _ name: String) throws {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot(), quality: .original)
        image.name = name
        image.lifetime = .keepAlways
        add(image)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let tree = XCTAttachment(data: try encoder.encode(Node(app.snapshot())), uniformTypeIdentifier: "public.json")
        tree.name = name
        tree.lifetime = .keepAlways
        add(tree)
    }
}
