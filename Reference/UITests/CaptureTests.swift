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

    // 深浅色由工作流用 simctl 切换，每种外观各运行一遍。
    private let appearance = ProcessInfo.processInfo.environment["APPEARANCE"] ?? "light"

    func testPinyin26() throws {
        let app = launch("sw=Pinyin-Simplified")
        let name = "pinyin26-\(appearance)"
        try record(app, "\(name)-idle")
        for key in ["n", "i", "h", "a", "o"] { tap(app, [key, key.uppercased()]) }
        try record(app, "\(name)-composing")
        app.terminate()

        let pages = launch("sw=Pinyin-Simplified")
        tap(pages, ["more", "numbers", "123", "数字"])
        try record(pages, "\(name)-numbers")
        tap(pages, ["shift", "symbols", "#+=", "符号"])
        try record(pages, "\(name)-symbols")
    }

    func testPinyin9() throws {
        let app = try launchNine()
        let name = "pinyin9-\(appearance)"
        try record(app, "\(name)-idle")
        // 按键名称未知，用五列四行的位置点出 64426（ni hao）。
        let keyboard = app.keyboards.firstMatch
        for (x, y) in [(0.7, 0.36), (0.3, 0.36), (0.3, 0.36), (0.5, 0.13), (0.7, 0.36)] {
            keyboard.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
            settle()
        }
        try record(app, "\(name)-composing")
        app.terminate()

        let pages = try launchNine()
        pages.keyboards.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.13)).tap()
        settle()
        try record(pages, "\(name)-numbers")
    }

    func testEnglish() throws {
        let app = launch("en_US")
        let name = "english-\(appearance)"
        try record(app, "\(name)-shifted")
        tap(app, ["H", "h"])
        try record(app, "\(name)-lower")
        tap(app, ["more", "numbers", "123"])
        try record(app, "\(name)-numbers")
        tap(app, ["shift", "symbols", "#+="])
        try record(app, "\(name)-symbols")
    }

    func testPressed() throws {
        let app = launch("sw=Pinyin-Simplified")
        // 两侧的按键气泡形状不同，所以边缘和中间都要采集。
        for key in ["q", "g", "p", "delete", "space"] {
            let element = app.keyboards.firstMatch.descendants(matching: .any)[key].firstMatch
            guard element.exists else {
                XCTFail("找不到按键：\(key)")
                continue
            }
            recordWhilePressing(element, "pressed-\(key)-\(appearance)")
            settle()
        }
    }

    func testKeyLayers() throws {
        let app = launch("sw=Pinyin-Simplified")
        app.buttons["dump"].tap()
        settle()
        let text = app.buttons["dump"].value as? String ?? ""
        let attachment = XCTAttachment(string: text)
        attachment.name = "layers-\(appearance)"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertFalse(text.isEmpty, "没有读到图层")
    }

    /// 逐点点按 26 键，记录每个位置实际触发哪个键。无障碍坐标不一定等于触发范围，所以要实测。
    func testTouchAreas() throws {
        let app = launch("sw=Pinyin-Simplified")
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func tap(_ x: Double, _ y: Double) { origin.withOffset(CGVector(dx: x, dy: y)).tap() }
        let input = app.textViews["input"], reset = app.buttons["reset"]

        /// 每次都从“x”开始，避免官方键盘根据上文修正落点。
        func probe(_ x: Double, _ y: Double) -> String {
            reset.tap()
            tap(x, y)
            var text = input.value as? String ?? ""
            if text != "x" { return text.isEmpty ? "删除" : String(text.dropFirst()) }
            // 没有变化时再点一次 q，区分换页、大写和没有触发。
            tap(24, 620)
            text = input.value as? String ?? ""
            switch text {
            case "xq": return "无"
            case "xQ": return "大写"
            case "x1":
                tap(28, 779)
                return "123"
            default:
                app.terminate()
                app.launch()
                _ = app.keyboards.firstMatch.waitForExistence(timeout: 20)
                settle()
                return "未知 \(text)"
            }
        }

        var lines: [String] = []
        func scan(_ name: String, _ points: [(Double, Double)]) {
            for (x, y) in points { lines.append("\(name)\t\(x)\t\(y)\t\(probe(x, y).debugDescription)") }
        }
        func range(_ from: Double, _ to: Double, _ step: Double) -> [Double] { Array(stride(from: from, through: to, by: step)) }
        scan("竖向中部", range(586, 824, 2).map { (172, $0) })
        scan("竖向左边缘", range(590, 798, 6).map { (3, $0) })
        scan("第一行 q|w", range(36, 52, 1).map { ($0, 620) })
        scan("第一行右边缘", range(393, 401, 2).map { ($0, 620) })
        scan("第二行左侧", range(1, 34, 3).map { ($0, 673) })
        scan("第二行右侧", range(368, 401, 3).map { ($0, 673) })
        scan("第三行左侧", range(44, 76, 2).map { ($0, 727) })
        scan("第三行右侧", range(330, 360, 2).map { ($0, 727) })
        scan("第四行空格|换行", range(290, 312, 2).map { ($0, 779) })
        let attachment = XCTAttachment(string: lines.joined(separator: "\n"))
        attachment.name = "touch-areas"
        attachment.lifetime = .keepAlways
        add(attachment)
        print(lines.map { "TOUCH\t" + $0 }.joined(separator: "\n"))
    }

    /// 在数字页和符号页逐个点按，记录点按后是否自动返回拼音页，并导出布局中的对应属性。
    func testPageReturn() throws {
        let app = launch("sw=Pinyin-Simplified")
        try checkPageReturn(app, "full", letter: "q", pages: [
            ("数字页", [["more"]]),
            ("符号页", [["more"], ["shift", "symbols", "#+="]]),
        ])
    }

    func testPageReturnNine() throws {
        let app = try launchNine()
        try checkPageReturn(app, "nine", letter: "A B C ", pages: [
            ("数字页", [["Number-Plane"]]),
            ("符号页", [["More"]]),
            ("数字页的更多", [["Number-Plane"], ["更多"]]),
        ])
    }

    private func checkPageReturn(_ app: XCUIApplication, _ name: String, letter: String, pages: [(String, [[String]])]) throws {
        let keyboard = app.keyboards.firstMatch
        let input = app.textViews["input"], reset = app.buttons["reset"]
        var lines: [String] = []
        /// 从拼音页重新打开要测的一页。有些页没有返回键可点，所以直接重启。
        func open(_ steps: [[String]]) {
            if !keyboard.keys[letter].exists {
                app.terminate()
                app.launch()
                _ = keyboard.waitForExistence(timeout: 20)
                settle()
            }
            reset.tap()
            for step in steps { tap(app, step) }
        }
        func check(_ page: String, _ steps: [[String]], _ keys: [String]) {
            open(steps)
            for key in keys { tap(app, [key]) }
            let result = keyboard.keys[letter].exists ? "返回" : "不返回"
            let line = "\(page)\t\(keys.joined(separator: " → "))\t\(result)\t\((input.value as? String ?? "").debugDescription)"
            lines.append(line)
            print("PAGE\t" + line)
        }

        for (page, steps) in pages {
            open(steps)
            try record(app, "return-\(name)-\(page)")
            app.buttons["keys"].tap()
            settle()
            attach(app.buttons["keys"].value as? String ?? "", "return-\(name)-\(page)-attributes")
            let skipped = ["", "拼音", "更多", "More", "Number-Plane", "ASCIICapable", "换行", "空格", "选定", "删除", "字母", "数字"]
            let labels = keyboard.keys.allElementsBoundByIndex.filter(\.isHittable).map(\.label)
            let symbols = labels.filter { !skipped.contains($0) && !$0.hasPrefix("Padding") }
            XCTAssertFalse(symbols.isEmpty, "\(page)没有读到按键")
            for symbol in symbols { check(page, steps, [symbol]) }
            // 空格和换行只有在这一页输入过内容后才可能返回。
            let first = symbols.first ?? "1"
            for end in ["space", "换行"] {
                check(page, steps, [end])
                check(page, steps, [first, end])
                check(page, steps, [first, "delete", end])
            }
        }
        attach(lines.joined(separator: "\n"), "return-\(name)")
    }

    private func attach(_ text: String, _ name: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testExpandedCandidates() throws {
        let app = launch("sw=Pinyin-Simplified")
        for key in ["n", "i"] { tap(app, [key]) }
        let more = app.buttons["More suggestions"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5), "找不到展开候选的按钮")
        more.tap()
        settle()
        try record(app, "expanded-\(appearance)")
    }

    /// 反复展开和收起候选，动画过程由工作流录屏。
    func testExpandAnimation() throws {
        let app = launch("sw=Pinyin-Simplified")
        for key in ["n", "i"] { tap(app, [key]) }
        let bar = app.buttons["More suggestions"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "找不到展开候选的按钮")
        // 收起按钮的名称未知，但位置与展开按钮相同，所以按坐标点。
        let center = CGVector(dx: bar.frame.midX, dy: bar.frame.midY)
        let button = app.coordinate(withNormalizedOffset: .zero).withOffset(center)
        for index in 0..<6 {
            button.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            if index < 2 { try record(app, "animation-\(index)") }
        }
    }

    func testLandscape() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch("sw=Pinyin-Simplified")
        settle()
        try record(app, "pinyin26-landscape-\(appearance)")
    }

    func testPinyin9Landscape() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try launchNine()
        settle()
        try record(app, "pinyin9-landscape-\(appearance)")
    }

    /// press 会阻塞主线程，按住期间的画面要在后台线程连续截取。
    private func recordWhilePressing(_ element: XCUIElement, _ name: String) {
        let lock = NSLock()
        let finished = DispatchSemaphore(value: 0)
        var shots: [XCUIScreenshot] = []
        var isPressing = true
        DispatchQueue.global(qos: .userInitiated).async {
            while lock.withLock({ isPressing }) {
                let shot = XCUIScreen.main.screenshot()
                lock.withLock { shots.append(shot) }
                Thread.sleep(forTimeInterval: 0.05)
            }
            finished.signal()
        }
        element.press(forDuration: 1.5)
        lock.withLock { isPressing = false }
        finished.wait()
        for (index, shot) in shots.enumerated() {
            let attachment = XCTAttachment(screenshot: shot, quality: .original)
            attachment.name = "\(name)-\(index)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    private static let nine = "sw=Pinyin10-Simplified"

    private func launchNine() throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["KB_ID"] = Self.nine
        app.launch()
        let input = app.textViews["input"]
        XCTAssertTrue(input.waitForExistence(timeout: 20))
        settle()
        if !input.label.contains(Self.nine) {
            let orientation = XCUIDevice.shared.orientation
            XCUIDevice.shared.orientation = .portrait
            try selectNineKeys()
            XCUIDevice.shared.orientation = orientation
        }
        app.terminate()
        let result = launch(Self.nine)
        // 没有切换成功时弹出的是 26 键，继续采集只会得到误导性的数据。
        try XCTSkipUnless(result.textViews["input"].label.contains(Self.nine), "9 键没有启用")
        return result
    }

    /// 全键盘和九宫格会同时出现在系统设置里，但 activeInputModes 只返回其中的全键盘。
    /// 删掉全键盘后，九宫格才能被宿主 App 选中。
    private func selectNineKeys() throws {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.terminate()
        settings.launch()
        for names in [["通用", "General"], ["键盘", "Keyboard"], ["键盘", "Keyboards"]] {
            guard tapRow(names, in: settings) else {
                try record(settings, "settings-missing")
                return XCTFail("设置中找不到：\(names)")
            }
        }
        settle()
        try record(settings, "settings-before")
        let nine = settings.cells.matching(NSPredicate(format: "identifier CONTAINS %@", Self.nine)).firstMatch
        XCTAssertTrue(nine.waitForExistence(timeout: 5), "键盘列表中没有九宫格")
        let full = settings.cells.matching(NSPredicate(format: "identifier CONTAINS %@", "sw=Pinyin-Simplified")).firstMatch
        if full.exists {
            let row = full.frame
            full.swipeLeft()
            settle()
            let delete = settings.buttons.matching(NSPredicate(format: "label IN %@", ["删除", "Delete"])).firstMatch
            if delete.waitForExistence(timeout: 2) {
                delete.tap()
            } else {
                // 删除按钮有时已经显示，却不在无障碍树里，只能按位置点。这之前不能截取界面树，否则侧滑可能收回。
                settings.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: row.maxX - 35, dy: row.midY)).tap()
            }
            settle()
        }
        try record(settings, "settings-after")
        XCTAssertFalse(full.exists, "全键盘没有删除")
        settings.terminate()
    }

    private func tapRow(_ names: [String], in settings: XCUIApplication) -> Bool {
        let label = NSCompoundPredicate(orPredicateWithSubpredicates: names.map { NSPredicate(format: "label BEGINSWITH %@", $0) })
        for _ in 0..<6 {
            settle()
            settle()
            for query in [settings.cells.matching(label), settings.cells.containing(label)] {
                let row = query.firstMatch
                if row.exists, row.isHittable {
                    row.tap()
                    return true
                }
            }
            settings.swipeUp(velocity: .slow)
        }
        return false
    }

    private func launch(_ keyboard: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["KB_ID"] = keyboard
        app.launch()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 20), "键盘没有弹出")
        settle()
        let modes = app.textViews["input"].label
        XCTAssertTrue(modes.contains(keyboard), "系统没有启用 \(keyboard)，现有：\(modes)")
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
