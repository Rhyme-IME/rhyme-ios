import UIKit

/// 键盘的尺寸参数。
struct KeyboardMetrics {
    var candidateHeight: CGFloat
    var rowHeight: CGFloat
    var columnGap: CGFloat
    var rowGap: CGFloat
    var insets: UIEdgeInsets
    /// 候选栏上方的拼音选择行，只有 9 键使用。
    var pinyinHeight: CGFloat = 0
    /// 底行四个按键各占的列数：换页、语言、空格、回车。
    var bottomColumns: [CGFloat]

    var isLandscape: Bool { rowHeight < 40 }
    var totalHeight: CGFloat { pinyinRowHeight + candidateHeaderHeight + keysHeight }
    var keysHeight: CGFloat { insets.top + rowHeight * 4 + rowGap * 3 + insets.bottom }

    /// 两个系统给扩展的底边位置相同（iPhone 18 Pro 上为 799pt），但 iOS 27 的原生按键比 iOS 26 低 7pt，
    /// 末行会超出底边 3–4pt。超出的部分会被系统裁掉，由 `KeyboardLayout` 把末行键帽收短到底边。
    private static func bottomInset(_ value: CGFloat) -> CGFloat {
        if #available(iOS 27, *) { value - 7 } else { value }
    }

    /// 候选栏第一行的高度。系统在键盘上方多留空白时，第一行相应变矮，见 `HostPadding`。
    var candidateHeaderHeight: CGFloat { candidateHeight - (pinyinHeight > 0 ? 0 : hostPadding) }
    var pinyinRowHeight: CGFloat { max(0, pinyinHeight - hostPadding) }
    var hostPadding: CGFloat = 0

    /// 取自 iOS 27.2 原生拼音 26 键（iPhone 18 Pro，宽 402pt）的采集结果。
    static let portrait = KeyboardMetrics(
        candidateHeight: 45, rowHeight: 43, columnGap: 6, rowGap: 11,
        insets: UIEdgeInsets(top: 8, left: 20.0 / 3, bottom: bottomInset(3), right: 20.0 / 3),
        bottomColumns: [1.25, 1.25, 5, 2.5]
    )
    /// 取自同一设备的原生 9 键。键帽比 26 键高 4pt，间隙小 4pt。
    static let ninePortrait = KeyboardMetrics(
        candidateHeight: 45, rowHeight: 47, columnGap: 6, rowGap: 7,
        insets: UIEdgeInsets(top: 10, left: 23.0 / 3, bottom: bottomInset(4), right: 22.0 / 3),
        pinyinHeight: 38, bottomColumns: [1.25, 1.25, 5, 2.5]
    )

    /// 取自同一设备的横屏采集结果，键盘内容宽 724pt。
    static let landscape = KeyboardMetrics(
        candidateHeight: 44, rowHeight: 32, columnGap: 6, rowGap: 8,
        insets: UIEdgeInsets(top: 6, left: 4, bottom: 19, right: 4),
        bottomColumns: [1, 1, 6, 2]
    )
}

/// 计算每一页按键的位置。只依赖传入的参数，不读取界面状态。
struct KeyboardLayout {
    var layout: KeyboardSettings.Layout
    var page: KeyboardPage
    var isEnglish: Bool
    var isShifted: Bool
    var isComposing = false
    var returnKey: Key
    var metrics: KeyboardMetrics
    var width: CGFloat

    func keys() -> [PlacedKey] {
        switch page {
        case .letters: usesNineKeys ? nineKeys() : letterKeys()
        case .numbers where usesNineKeys: nineNumberKeys()
        case .numbers: symbolKeys(numberRows, switchTo: Key(action: .page(.symbols), face: .text("#+="), role: .function, spokenName: "更多符号"))
        case .symbols: symbolKeys(symbolRows, switchTo: Key(action: .page(.numbers), face: .text("123"), role: .function, spokenName: "数字", isCompact: true))
        }
    }

    private var numberRows: [[String]] {
        isEnglish
            ? [chars("1234567890"), chars("-/:;()$&@\""), chars(".,?!'")]
            : [chars("1234567890"), chars("-/：；（）¥@“”"), chars("。，、？！.")]
    }

    private var symbolRows: [[String]] {
        isEnglish
            ? [chars("[]{}#%^*+="), chars("_\\|~<>€£¥•"), chars(".,?!'")]
            : [chars("【】｛｝#%^*+="), chars("_—\\｜～《》$&·"), ["…", "，", "^_^", "？", "！", "'"]]
    }

    private var backspace: Key { Key(action: .backspace, face: .symbol("delete.left"), role: .function, spokenName: "删除") }
    private var space: Key { Key(action: .space, face: .text(""), spokenName: "空格", badge: isEnglish ? "A" : "拼") }
    private var language: Key {
        Key(action: .toggleLanguage, face: .text(isEnglish ? "中" : "英"), role: .function, spokenName: isEnglish ? "切换到中文" : "切换到英文")
    }

    // MARK: 26 键

    /// 十个等宽按键占满一行时的单键宽度，其他行按它对齐。
    private var unit: CGFloat { (contentWidth - metrics.columnGap * 9) / 10 }
    private var contentWidth: CGFloat { width - metrics.insets.left - metrics.insets.right }
    /// 列距。原生键盘的功能键宽度都是列距的固定倍数，再减去一个间隙。
    private var pitch: CGFloat { unit + metrics.columnGap }
    private func span(_ columns: CGFloat) -> CGFloat { pitch * columns - metrics.columnGap }

    private func letterKeys() -> [PlacedKey] {
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map { chars(isShifted ? $0.uppercased() : $0) }
        let shift = Key(
            action: .shift, face: .symbol(isShifted ? "shift.fill" : "shift"),
            role: .function, spokenName: "大写"
        )
        return centered(rows[0], row: 0) + centered(rows[1], row: 1)
            + flanked(rows[2], row: 2, left: shift, keyWidth: unit)
            + bottomRow(pageKey: Key(action: .page(.numbers), face: .text("123"), role: .function, spokenName: "数字"))
    }

    private func symbolKeys(_ rows: [[String]], switchTo: Key) -> [PlacedKey] {
        // 中文第三行有 6 个标点，英文有 5 个，原生分别占 1.2 列和 1.4 列。
        let keyWidth = span(rows[2].count == 6 ? 1.2 : 1.4)
        let back = Key(action: .page(.letters), face: .text(isEnglish ? "ABC" : "拼音"), role: .function, spokenName: "字母")
        return centered(rows[0], row: 0) + centered(rows[1], row: 1)
            + flanked(rows[2], row: 2, left: switchTo, keyWidth: keyWidth)
            + bottomRow(pageKey: back)
    }

    private func centered(_ characters: [String], row: Int) -> [PlacedKey] {
        let count = CGFloat(characters.count)
        let total = unit * count + metrics.columnGap * (count - 1)
        return line(characters, x: (width - total) / 2, keyWidth: unit, row: row)
    }

    /// 第三行：左侧功能键、中间字符、右侧删除键。
    private func flanked(_ characters: [String], row: Int, left: Key, keyWidth: CGFloat) -> [PlacedKey] {
        let count = CGFloat(characters.count)
        let total = keyWidth * count + metrics.columnGap * (count - 1)
        let side = span(1.3)
        return [place(left, x: metrics.insets.left, width: side, row: row)]
            + line(characters, x: (width - total) / 2, keyWidth: keyWidth, row: row)
            + [place(backspace, x: width - metrics.insets.right - side, width: side, row: row)]
    }

    private func bottomRow(pageKey: Key) -> [PlacedKey] {
        var x = metrics.insets.left
        var result: [PlacedKey] = []
        for (key, columns) in zip([pageKey, language, space, returnKey], metrics.bottomColumns) {
            let keyWidth = span(columns)
            result.append(place(key, x: x, width: keyWidth, row: 3))
            x += keyWidth + metrics.columnGap
        }
        return result
    }

    // MARK: 9 键

    /// 符号页沿用 26 键布局，其余页面在中文 9 键下使用五列布局。
    var usesNineKeys: Bool { layout == .nine && !isEnglish && page != .symbols }

    private func nineKeys() -> [PlacedKey] {
        let groups = ["ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ"]
        var result = [
            cell(Key(action: .page(.numbers), face: .text("123"), role: .function, spokenName: "数字"), 0, 0),
            cell(Key(action: .punctuation, face: .text("，。？！"), spokenName: "常用标点"), 1, 0),
        ]
        for (index, letters) in groups.enumerated() {
            let position = index + 1
            result.append(cell(Key(action: .character(String(position + 1)), face: .text(letters)), 1 + position % 3, position / 3))
        }
        // 数字 1 在万象的九键方案里是分词键。
        let separator = Key(action: .character("1"), face: .text("分隔"), role: .function)
        let face = Key(action: .text("^_^"), face: .text("^_^"), role: .function, spokenName: "颜文字")
        return result + [
            cell(isComposing ? separator : face, 4, 1),
            cell(Key(action: .choosePinyin, face: .text("选拼音"), role: .function), 1, 3),
            cell(Key(action: .space, face: .text(isComposing ? "选定" : "空格")), 2, 3, columns: 2),
        ] + nineSideKeys()
    }

    private func nineNumberKeys() -> [PlacedKey] {
        var result = [cell(Key(action: .page(.letters), face: .text("拼音"), role: .function), 0, 0)]
        for digit in 1...9 {
            result.append(cell(Key(action: .character(String(digit)), face: .text(String(digit))), 1 + (digit - 1) % 3, (digit - 1) / 3))
        }
        return result + [
            cell(Key(action: .page(.symbols), face: .text("更多"), role: .function, spokenName: "更多符号"), 4, 1),
            cell(Key(action: .character("."), face: .text(".,:"), spokenName: "点"), 1, 3),
            cell(Key(action: .character("0"), face: .text("0")), 2, 3),
            cell(Key(action: .space, face: .text("空格")), 3, 3),
        ] + nineSideKeys()
    }

    /// 两页共用的左右两列按键。
    private func nineSideKeys() -> [PlacedKey] {
        [
            cell(backspace, 4, 0),
            cell(Key(action: .page(.symbols), face: .text("#@¥"), role: .function, spokenName: "符号"), 0, 1),
            cell(Key(action: .toggleLanguage, face: .text("ABC"), role: .function, spokenName: "切换到英文", isCompact: true), 0, 2),
            // 扩展无法调出系统的表情键盘，这个位置放清空输入。
            cell(Key(action: .clear, face: .text("重输"), role: .function), 0, 3),
            cell(isComposing ? Key(action: .enter, face: .text("确认"), role: .function) : returnKey, 4, 2, rows: 2),
        ]
    }

    private func cell(_ key: Key, _ x: Int, _ y: Int, columns: CGFloat = 1, rows: CGFloat = 1) -> PlacedKey {
        let column = (contentWidth - metrics.columnGap * 4) / 5
        var key = key
        key.isNine = true
        let origin = place(key, x: metrics.insets.left + CGFloat(x) * (column + metrics.columnGap), width: column, row: y).frame.origin
        return fitted(key, CGRect(
            x: origin.x, y: origin.y,
            width: column * columns + metrics.columnGap * (columns - 1),
            height: metrics.rowHeight * rows + metrics.rowGap * (rows - 1)
        ))
    }

    // MARK: 定位

    private func line(_ characters: [String], x: CGFloat, keyWidth: CGFloat, row: Int) -> [PlacedKey] {
        characters.enumerated().map { index, text in
            place(Key(action: .character(text), face: .text(text)), x: x + CGFloat(index) * (keyWidth + metrics.columnGap), width: keyWidth, row: row)
        }
    }

    private func place(_ key: Key, x: CGFloat, width: CGFloat, row: Int) -> PlacedKey {
        let y = metrics.insets.top + CGFloat(row) * (metrics.rowHeight + metrics.rowGap)
        return fitted(key, CGRect(x: x, y: y, width: width, height: metrics.rowHeight))
    }

    /// 键帽超出键盘底边的部分会被系统裁成直角，所以收短键帽，文字位置不变。
    private func fitted(_ key: Key, _ frame: CGRect) -> PlacedKey {
        let trim = max(0, frame.maxY - metrics.keysHeight)
        var frame = frame
        frame.size.height -= trim
        return PlacedKey(key: key, frame: frame, trim: trim)
    }

    private func chars(_ text: String) -> [String] { text.map(String.init) }
}
