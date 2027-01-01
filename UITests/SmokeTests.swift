import XCTest

/// 在模拟器里真正弹出 Rime 键盘并打字，验证扩展能启动、引擎能出词、文字能上屏。
/// 键盘按用户的实际步骤启用：从 App 进入系统设置，打开 Rime 和“允许完全访问”。
final class SmokeTests: XCTestCase {
    private static var isKeyboardEnabled = false
    /// 按键名 → 它的顶边位置。键盘贴着屏幕底部，所以这个位置不受顶部留白影响。
    private var keyTops: [String: CGFloat] = [:]

    func testTypeWithRimeKeyboard() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        try enableKeyboard(from: app)
        type(["n", "i", "h", "a", "o"], in: app, name: "rime")
        // 功能都验证完再检查高度，避免外观问题挡住后面的步骤。
        let space = element(app, "空格").frame
        let globe = self.globe(app).frame

        app.terminate()
        app.launch()
        element(app, "拼音 9 键").tap()
        let nine = ["MNO", "GHI", "GHI", "ABC", "MNO"]
        type(nine, in: app, name: "rime9")
        let nineSpace = element(app, "空格").frame

        // 连点标点会替换上一个，但中间点过候选后不能再替换，否则会删掉刚上屏的字。
        for name in ["常用标点", "常用标点", "我", "常用标点"] { element(app, name).tap() }
        let field = element(app, "trial")
        let punctuated = expectation(for: NSPredicate(format: "value == %@", "你好。我，"), evaluatedWith: field)
        XCTAssertEqual(XCTWaiter.wait(for: [punctuated], timeout: 10), .completed, "输入框内容：\(String(describing: field.value))")

        // 选定读音 mi 后，首选应从“你好”变为 mi 开头的词。
        for key in nine { element(app, key).tap() }
        element(app, "拼音 mi").tap()
        let filtered = element(app, "米糕").waitForExistence(timeout: 10)
        record(app, "rime9-pinyin")
        XCTAssertTrue(filtered, "选拼音后没有出现“米糕”")
        XCTAssertFalse(element(app, "你好").exists, "选拼音后仍有其他读音的候选")

        for frame in [space, nineSpace] {
            XCTAssertLessThan(globe.minY - frame.maxY, 15, "键盘下方有多余空白：空格 \(frame)，地球键 \(globe)")
        }

        app.terminate()
        app.launch()
        app.buttons["打开系统设置"].tap()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 20), "没有打开系统设置")
    }

    /// 开着键盘切换 App 后仍要能输入中文，并检查长按空格移动光标、点按空白处收起键盘。
    func testSwitchingAppsAndCursor() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["打开系统设置"].waitForExistence(timeout: 20), "App 没有启动")
        try enableKeyboard(from: app)
        element(app, "拼音 26 键").tap()
        let field = element(app, "trial")
        field.tap()
        switchToRime(app)
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.terminate()
        for round in 1...4 {
            // 让另一个 App 也弹出 Rime，两边的键盘会争用引擎。
            settings.activate()
            let search = settings.searchFields.firstMatch
            if search.waitForExistence(timeout: 10), search.isHittable { search.tap() }
            settle()
            record(settings, "switch-\(round)-other")
            app.activate()
            if round.isMultiple(of: 2) { settle() }
            if !isKeyboardShown(app) { field.tap() }
            // 系统可能换回自带键盘，或弹出盖住键盘的引导页，这时按键点不到 Rime。
            switchToRime(app)
            for key in ["n", "i", "h", "a", "o"] { element(app, key).tap() }
            let candidate = element(app, "你好")
            let appeared = candidate.waitForExistence(timeout: 15)
            record(app, "switch-\(round)-typed")
            XCTAssertTrue(appeared, "第 \(round) 次切换 App 后不能输入中文，输入框内容：\(String(describing: field.value))")
            candidate.tap()
        }
        let text = String(repeating: "你好", count: 4)
        let committed = expectation(for: NSPredicate(format: "value == %@", text), evaluatedWith: field)
        XCTAssertEqual(XCTWaiter.wait(for: [committed], timeout: 10), .completed, "输入框内容：\(String(describing: field.value))")

        // 左移约一个字宽，再删除时删掉的应是倒数第二个字。
        let start = element(app, "空格").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.8, thenDragTo: start.withOffset(CGVector(dx: -15, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.5)
        settle()
        element(app, "删除").tap()
        settle()
        record(app, "cursor")
        XCTAssertEqual(field.value as? String, "你好你好你好好", "长按空格左滑后光标位置不对")

        app.staticTexts["启用键盘"].firstMatch.tap()
        settle()
        record(app, "tap-blank")
        XCTAssertFalse(isKeyboardShown(app), "点按空白处没有收起键盘")
        XCTAssertEqual(field.value as? String, "你好你好你好好", "收起键盘后内容变了")
    }

    /// 按键之间的空隙和键盘边缘也要能触发按键。系统会丢掉落在扩展透明像素上的触摸，只有真正点按才能发现。
    func testTypesInGaps() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["打开系统设置"].waitForExistence(timeout: 20), "App 没有启动")
        try enableKeyboard(from: app)
        element(app, "拼音 26 键").tap()
        let field = element(app, "trial")
        field.tap()
        switchToRime(app)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func tap(_ x: CGFloat, _ y: CGFloat) { origin.withOffset(CGVector(dx: x, dy: y)).tap() }
        let q = element(app, "q").frame, t = element(app, "t").frame, a = element(app, "a").frame
        let l = element(app, "l").frame, z = element(app, "z").frame, m = element(app, "m").frame
        let delete = element(app, "删除").frame
        let points: [(String, CGFloat, CGFloat, String)] = [
            ("键帽中心", t.midX, t.midY, "t"),
            ("左右两键之间", t.maxX + 2, t.midY, "t"),
            ("第一行下方", t.midX, t.maxY + 3, "t"),
            ("第二行下方", a.midX, a.maxY + 3, "a"),
            ("第一行上方", t.midX, t.minY - 4, "t"),
            ("第一行左边缘", 2, q.midY, "q"),
            ("第二行左侧", a.minX - 10, a.midY, "a"),
            ("第二行右侧", l.maxX + 10, l.midY, "l"),
            ("z 左侧", z.minX - 3, z.midY, "z"),
            ("m 右侧", m.maxX + 3, m.midY, "m"),
            // 以下三处是实测的原生分界线两侧。
            ("第一行下边界", t.minX + 7.5, t.maxY + 7, "t"),
            ("第二行上边界", t.minX + 7.5, t.maxY + 9, "f"),
            ("m 右边界", m.maxX + 8, m.midY, "m"),
        ]
        var lines: [String] = []
        for (name, x, y, expected) in points {
            tap(x, y)
            let typed = expectation(for: NSPredicate(format: "value == %@", expected), evaluatedWith: field)
            _ = XCTWaiter.wait(for: [typed], timeout: 5)
            // 机器慢时等待可能在最后一次检查之前就超时，以最终内容为准。
            let value = String(describing: field.value ?? "")
            let passed = value == expected
            lines.append("\(name)\t\(x)\t\(y)\t应为 \(expected)\t实际 \(value)")
            // 没有触发时输入框仍为空，不需要删除。
            if value.count == 1 { tap(delete.midX, delete.midY) }
            if !passed { XCTFail(lines.last!) }
        }
        // 原生空格键直到键帽下方约 12pt 处仍有效，这里已经超出扩展的范围，只记录结果。
        let space = element(app, "空格").frame
        tap(space.midX, space.maxY + 6)
        settle()
        lines.append("空格下方（仅记录）\t\(space.midX)\t\(space.maxY + 6)\t实际 \(String(describing: field.value ?? "").debugDescription)")
        print(lines.map { "GAP\t" + $0 }.joined(separator: "\n"))
        record(app, "gaps")
    }

    #if GAP_LAB
    private var mode = "baseline"
    private func closeForGapTest(_ app: XCUIApplication) {
        app.staticTexts["启用键盘"].firstMatch.tap()
        settle()
        XCTAssertFalse(isKeyboardShown(app), "手动收起失败")
    }

    func testGapLab() throws {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchEnvironment["GAP_MODE"] = mode
        app.launch()
        try enableKeyboard(from: app)
        element(app, "拼音 26 键").tap()
        element(app, "trial").tap()
        switchToRime(app)
        for variant in ["on-swipe", "on-home", "off-swipe", "off-home", "manual", "on-switch"] {
            mode = variant
            app.terminate()
            app.launchEnvironment["GAP_MODE"] = mode
            app.launch()
            let field = element(app, "trial")
            guard field.waitForExistence(timeout: 15) else { XCTFail("\(mode) 缺少输入框"); continue }
            field.tap()
            guard rimeKey(app).waitForExistence(timeout: 15) else { XCTFail("\(mode) 没有直接恢复 Rime"); switchToRime(app); continue }
            checkHeight(app, mode + "-before")
            if mode == "manual" { closeForGapTest(app) }
            if mode.hasSuffix("swipe") {
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.999))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -430)), withVelocity: .fast, thenHoldForDuration: 0)
                settle()
                let left = app.state != .runningForeground
                print("GAP_SWIPE \(mode) left=\(left)")
                guard left else { record(app, mode + "-not-switched"); XCTFail("系统未接受底边上滑"); continue }
            } else if mode == "on-switch" {
                let other = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
                other.launch()
                XCTAssertTrue(other.wait(for: .runningForeground, timeout: 10))
                settle()
            } else {
                XCUIDevice.shared.press(.home)
                settle()
            }
            app.activate()
            settle()
            let restored = isKeyboardShown(app)
            print("GAP_FOCUS \(mode) restored=\(restored)")
            if !restored { field.tap() }
            checkHeight(app, mode + "-after")

        }
    }
    #endif

    /// 按键位置不应随切换键盘、切换 App 或收起键盘而变化。
    func testUnchangedHeightAcrossTransitions() throws {
        let app = XCUIApplication()
        app.launch()
        if !app.buttons["打开系统设置"].waitForExistence(timeout: 20) { return XCTFail("App 没有启动") }
        try enableKeyboard(from: app)
        element(app, "拼音 26 键").tap()
        let field = element(app, "trial")
        field.tap()
        switchToRime(app)
        checkHeight(app, "height-1-switched")

        globe(app).tap()
        settle()
        switchToRime(app)
        checkHeight(app, "height-2-round-trip")

        XCUIDevice.shared.press(.home)
        settle()
        app.activate()
        checkHeight(app, "height-3-foreground")



        // 9 键比 26 键高，切换后要跟着变。
        dismissKeyboard(app)
        element(app, "拼音 9 键").tap()
        field.tap()
        checkHeight(app, "height-4-nine", key: "ABC", expected: 93)

        dismissKeyboard(app)
        field.tap()
        checkHeight(app, "height-5-nine-dismissed", key: "ABC", expected: 93)
    }

    /// 在 App 里打开的万象选项要在键盘上生效。模糊音还要在扩展里生成索引。
    func testWanxiangOptions() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["打开系统设置"].waitForExistence(timeout: 20), "App 没有启动")
        try enableKeyboard(from: app)
        element(app, "拼音 26 键").tap()
        open("万象设置", in: app)
        turnOn("表情候选", in: app)
        open("模糊音", in: app)
        turnOn("z / zh", in: app)
        record(app, "options-fuzzy")
        app.navigationBars.buttons.firstMatch.tap()
        settle()
        record(app, "options")
        app.navigationBars.buttons.firstMatch.tap()
        settle()

        app.terminate()
        app.launch()
        element(app, "trial").tap()
        switchToRime(app)
        for (keys, word) in [("weixiao", "😊"), ("zongguo", "中国")] {
            for key in keys { element(app, String(key)).tap() }
            let appeared = element(app, word).waitForExistence(timeout: 15)
            record(app, "options-\(keys)")
            XCTAssertTrue(appeared, "输入 \(keys) 没有出现“\(word)”")
            for _ in keys { element(app, "删除").tap() }
        }

        app.terminate()
        app.launch()
        open("万象设置", in: app)
        let reset = app.buttons["恢复默认设置"]
        for _ in 0..<6 where !(reset.exists && reset.isHittable) { scrollDown(app) }
        settle()
        reset.firstMatch.tap()
        settle()
        record(app, "options-reset")
        // 确认框里的按钮与页面上的同名。弹出后页面上的那个被挡住，点不到。
        let confirm = app.buttons.matching(identifier: "恢复默认设置").allElementsBoundByIndex.first { $0.isHittable }
        try XCTUnwrap(confirm, "没有弹出确认框").tap()
        settle()
        XCTAssertFalse(reset.firstMatch.isEnabled, "没有恢复默认设置")
    }

    /// 从屏幕中间往上拖。直接调用 swipeUp 会从键盘上开始滑，键盘弹出时页面不会滚动。
    private func scrollDown(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)))
    }

    private func open(_ name: String, in app: XCUIApplication) {
        let link = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        for _ in 0..<6 where !(link.exists && link.isHittable) { scrollDown(app) }
        settle()
        link.tap()
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 10), "没有打开“\(name)”")
    }

    private func turnOn(_ name: String, in app: XCUIApplication) {
        let toggle = app.switches[name].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "找不到开关“\(name)”")
        // 元素范围是整行，点右侧才会切换。
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        settle()
        XCTAssertEqual(toggle.value as? String, "1", "“\(name)”没有打开")
    }

    /// 展开和收起候选后，候选和按键都要能点按。动画过程看测试录像。
    func testExpandCandidates() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["打开系统设置"].waitForExistence(timeout: 20), "App 没有启动")
        try enableKeyboard(from: app)
        element(app, "拼音 26 键").tap()
        let field = element(app, "trial")
        field.tap()
        switchToRime(app)
        for key in ["n", "i"] { element(app, key).tap() }
        let expand = app.buttons["更多候选"], collapse = app.buttons["收起候选"]
        for round in 1...3 {
            XCTAssertTrue(expand.waitForExistence(timeout: 10), "第 \(round) 次找不到展开按钮")
            expand.tap()
            XCTAssertTrue(collapse.waitForExistence(timeout: 10), "第 \(round) 次没有展开")
            settle()
            if round == 1 { record(app, "expand-open") }
            collapse.tap()
            XCTAssertTrue(expand.waitForExistence(timeout: 10), "第 \(round) 次没有收起")
            settle()
        }
        record(app, "expand-closed")

        // 连续快速切换后仍要停在正确的状态。
        let button = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: expand.frame.midX, dy: expand.frame.midY))
        for _ in 0..<4 { button.tap() }
        settle()
        XCTAssertTrue(expand.exists, "快速切换后没有回到收起状态")
        element(app, "h").tap()
        element(app, "a").tap()
        element(app, "o").tap()
        XCTAssertTrue(element(app, "你好").waitForExistence(timeout: 10), "收起后按键不能输入")

        expand.tap()
        settle()
        // 选词后候选立即更换并收起。
        element(app, "你好").tap()
        let committed = expectation(for: NSPredicate(format: "value == %@", "你好"), evaluatedWith: field)
        XCTAssertEqual(XCTWaiter.wait(for: [committed], timeout: 10), .completed, "输入框内容：\(String(describing: field.value))")
        XCTAssertTrue(expand.waitForExistence(timeout: 10), "选词后没有收起")
        settle()
        record(app, "expand-selected")
        element(app, "q").tap()
        XCTAssertTrue(collapse.exists == false && element(app, "q").isHittable, "收起后按键被挡住")
    }

    /// 连接失败时要显示原因并能重试，没有设置服务器时不能修改名称。
    func testRenameDevice() throws {
        let app = XCUIApplication()
        // 用启动参数带入同步设置，避免经过键盘输入。端口 1 上没有服务，连接会立即失败。
        launch(app, server: "http://127.0.0.1:1")
        open("WebDAV 同步", in: app)
        let rename = app.buttons["修改本机名称"]
        XCTAssertTrue(rename.waitForExistence(timeout: 10), "找不到“修改本机名称”")
        // 启动时会自动同步，结束后才能修改名称。
        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: rename)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 30), .completed, "设置服务器后仍不能修改名称")
        rename.tap()
        let alert = app.alerts["修改本机名称"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "没有弹出名称输入框")
        alert.textFields.firstMatch.typeText("123")
        record(app, "rename-alert")
        alert.buttons["保存"].tap()
        let failed = element(app, "rename-error").waitForExistence(timeout: 20)
        record(app, "rename-failed")
        XCTAssertTrue(failed, "没有显示保存失败的原因")
        XCTAssertTrue(rename.isEnabled, "保存失败后不能重试")
        XCTAssertFalse(app.staticTexts["123"].exists, "保存失败时不应显示新名称")

        app.terminate()
        launch(app, server: "")
        open("WebDAV 同步", in: app)
        XCTAssertTrue(rename.waitForExistence(timeout: 10), "找不到“修改本机名称”")
        XCTAssertFalse(rename.isEnabled, "没有设置服务器时不应能修改名称")
        // 离开页面时会保存设置，恢复成没有服务器的状态，不影响其他用例。
        app.navigationBars.buttons.firstMatch.tap()
        settle()
    }

    private func launch(_ app: XCUIApplication, server: String) {
        let json = #"{"server":"\#(server)","username":"","directory":"Rime/sync","deviceID":"iphone-test"}"#
        app.launchArguments = ["-sync-configuration", "<" + Data(json.utf8).map { String(format: "%02x", $0) }.joined() + ">"]
        app.launch()
    }

    private func openNextPageAndReturn(_ app: XCUIApplication) {
        let link = app.buttons["开源许可"]
        for _ in 0..<5 where !(link.exists && link.isHittable) { scrollDown(app) }
        let back = app.navigationBars.buttons.firstMatch
        // 列表回弹时，链接可能只露出一条边，点在屏幕底边不会打开页面，所以停稳后再点，没打开就重试。
        for _ in 0..<3 where !back.exists {
            settle()
            link.tap()
            _ = back.waitForExistence(timeout: 5)
        }
        settle()
        back.tap()
        settle()
    }

    /// iOS 27 有时读不到扩展里的按键，所以用系统画的地球键判断键盘是否显示。
    private func isKeyboardShown(_ app: XCUIApplication) -> Bool {
        let globe = self.globe(app)
        return globe.exists && globe.frame.minY < app.frame.maxY
    }

    /// 真正收起键盘。输入框滚出屏幕后再离开页面，返回时系统不会恢复焦点。
    private func dismissKeyboard(_ app: XCUIApplication) {
        for _ in 0..<3 where isKeyboardShown(app) {
            for _ in 0..<5 { scrollDown(app) }
            openNextPageAndReturn(app)
        }
        XCTAssertFalse(isKeyboardShown(app), "键盘没有收起")
        for _ in 0..<5 where !element(app, "trial").isHittable { app.swipeDown(velocity: .slow) }
    }

    /// 系统键盘底板是键盘窗口里最靠上的满宽视图，从它的顶边量到第一行按键。
    private func checkHeight(_ app: XCUIApplication, _ name: String, key label: String = "q", expected: CGFloat = 53) {
        settle()
        record(app, name)
        guard isKeyboardShown(app) else { return XCTFail("\(name)：键盘没有出现") }
        let key = element(app, label)
        let keyTop: CGFloat
        if rimeKey(app).exists, key.exists {
            keyTop = key.frame.minY
            if let known = keyTops[label] { XCTAssertEqual(keyTop, known, accuracy: 0.5, "\(name)：按键位置发生变化") }
            keyTops[label] = keyTop
        } else if !key.exists, let known = keyTops[label] {
            // 键盘已经显示，只是读不到扩展里的按键，用之前读到的位置代替。
            keyTop = known
        } else {
            // 扩展崩溃后系统会换回自带键盘，它的高度本来就正确。
            return XCTFail("\(name)：显示的不是 Rime 键盘，或读不到按键")
        }
        let width = app.frame.width, height = app.frame.height
        // 逐个查询元素时界面可能已经变化，所以从一次快照中读取全部位置。
        guard let root = try? app.snapshot() else { return XCTFail("\(name)：读不到界面") }
        var tops: [CGFloat] = [], pending: [any XCUIElementSnapshot] = [root]
        // iOS 27 的 app.snapshot() 对扩展子树返回局部坐标，和上面读取按键一样直接查询屏幕坐标。
        #if GAP_LAB
        let content = element(app, "rime.keyboard.content." + mode)
        #else
        let content = element(app, "rime.keyboard.content")
        #endif
        let contentTop = content.exists ? content.frame.minY : nil
        while let item = pending.popLast() {
            pending += item.children
            let frame = item.frame
            if frame.width == width, frame.maxY >= height - 1, frame.minY > height * 0.4, frame.minY < keyTop { tops.append(frame.minY) }
        }
        guard let top = tops.min() else { return XCTFail("\(name)：找不到键盘底板") }
        // 分开量系统留白和扩展内部高度，否则压扁候选栏也能让总距离看起来正确。
        if let contentTop {
            XCTAssertEqual(keyTop - contentTop, expected, accuracy: 1.5, "\(name)：扩展内部高度变化")
            print("KEYBOARD_GAP \(name) 底板=\(top) 扩展=\(contentTop) 首行=\(keyTop) 留白=\(contentTop - top)")
        }
        #if GAP_LAB
        guard let contentTop else { return XCTFail("\(name)：未加载指定实验或无法读取扩展") }
        let expectedGap: CGFloat = mode.hasPrefix("off-") && name.hasSuffix("-after") ? 17 : 0
        XCTAssertEqual(contentTop - top, expectedGap, accuracy: 1.5, "\(name)：系统留白与预期不符")
        #else
        let distance = keyTop - top
        XCTAssertTrue([expected, expected + 17].contains { abs(distance - $0) <= 1.5 }, "\(name)：第一行按键到键盘顶边 \(distance)pt")
        #endif
    }

    /// 切到 Rime，输入 ni hao，选择候选并确认上屏。
    private func type(_ keys: [String], in app: XCUIApplication, name: String) {
        let field = element(app, "trial")
        XCTAssertTrue(field.waitForExistence(timeout: 20), "找不到输入框")
        field.tap()
        switchToRime(app)
        XCTAssertTrue(element(app, "我").waitForExistence(timeout: 20), "\(name) 没有输入时候选栏是空的")
        record(app, "\(name)-idle")
        for key in keys { element(app, key).tap() }
        let candidate = element(app, "你好")
        let appeared = candidate.waitForExistence(timeout: 15)
        record(app, "\(name)-composing")
        XCTAssertTrue(appeared, "\(name) 没有出现候选“你好”")
        candidate.tap()

        let committed = expectation(for: NSPredicate(format: "value == %@", "你好"), evaluatedWith: field)
        let result = XCTWaiter.wait(for: [committed], timeout: 10)
        record(app, "\(name)-committed")
        XCTAssertEqual(result, .completed, "\(name) 输入框内容：\(String(describing: field.value))")
    }

    /// 只有 Rime 才有的按键：26 键的“大写”、9 键的“重输”，用来与系统键盘区分。
    private func rimeKey(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["大写", "重输"])).firstMatch
    }

    /// 系统画的地球键，中英文系统里名称不同。
    private func globe(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label IN %@", ["Next keyboard", "下一个键盘"])).firstMatch
    }

    private func element(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.descendants(matching: .any)[name].firstMatch
    }

    /// 从系统设置首页开始，沿 App 里写明的路径走。
    /// 前一个用例可能在启用之前就中断，所以每个用例都要调用，已经启用时直接返回。
    private func enableKeyboard(from app: XCUIApplication) throws {
        guard !Self.isKeyboardEnabled else { return }
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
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
        Self.isKeyboardEnabled = true
        // 改动键盘设置后，系统可能结束 App，这时无法切回，只能重新启动。
        app.launch()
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
                    let page = navigationBars(settings)
                    // 设置刚启动时可能不响应点按，iOS 27 底部的搜索栏也会挡住最后一行。页面没有变化就往上滚一点再点。
                    for _ in 0..<4 {
                        row.tap()
                        settle()
                        if navigationBars(settings) != page || !row.exists { return }
                        scrollDown(settings)
                        settle()
                    }
                    record(settings, "settings-\(step)-stuck")
                    return XCTFail("点按后页面没有变化：\(names[0])（\(step)）")
                }
            }
            // 首次先等待页面加载，之后再滚动查找。
            if attempt == 0 { settle() } else { settings.swipeUp(velocity: .slow) }
        }
        record(settings, "settings-\(step)-missing")
        XCTFail("设置中找不到：\(names[0])（\(step)）")
    }

    private func navigationBars(_ app: XCUIApplication) -> [String] {
        app.navigationBars.allElementsBoundByIndex.map(\.identifier)
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(2))
    }

    private func switchToRime(_ app: XCUIApplication) {
        let intro = app.buttons.matching(NSPredicate(format: "label IN %@", ["Continue", "继续"])).firstMatch
        let globe = self.globe(app)
        // 扩展首次启动可能超过 10 秒。提前再点地球键会切走，之后系统只在最近用过的两个键盘之间切换。
        var timeout: TimeInterval = 5
        for step in 0..<8 {
            if rimeKey(app).waitForExistence(timeout: timeout) { return }
            timeout = 20
            record(app, "rime-switch-\(step)")
            // 首次点地球键会弹出系统引导页，盖住整个键盘，要先关掉。
            if intro.exists, intro.isHittable {
                intro.tap()
            } else if globe.exists {
                // 短按可能只在最近两个键盘之间来回切换。连续失败时从列表明确选择 Rime。
                if step >= 2 && step.isMultiple(of: 2) {
                    globe.press(forDuration: 1)
                    record(app, "rime-switch-\(step)-list")
                    let choice = app.descendants(matching: .any).matching(
                        NSPredicate(format: "label BEGINSWITH[c] %@", "Rime")
                    ).allElementsBoundByIndex.first { [.button, .staticText, .cell, .menuItem].contains($0.elementType) && $0.frame.minY > app.frame.midY && $0.isHittable }
                    if let choice { choice.tap() } else { globe.tap() }
                } else {
                    globe.tap()
                }
            } else {
                // 切换过程中键盘偶尔会整个收起，需要重新聚焦输入框。
                element(app, "trial").tap()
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
