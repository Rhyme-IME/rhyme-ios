import UIKit

/// 键盘的尺寸参数。
struct KeyboardMetrics {
    var candidateHeight: CGFloat
    var rowHeight: CGFloat
    var columnGap: CGFloat
    var rowGap: CGFloat
    var insets: UIEdgeInsets

    var totalHeight: CGFloat { candidateHeight + keysHeight }
    var keysHeight: CGFloat { insets.top + rowHeight * 4 + rowGap * 3 + insets.bottom }

    /// 待校准：目前是估计值，要用 Reference 工程采集到的原生按键坐标替换。
    static let portrait = KeyboardMetrics(
        candidateHeight: 44, rowHeight: 43, columnGap: 6, rowGap: 11,
        insets: UIEdgeInsets(top: 6, left: 6, bottom: 4, right: 6)
    )
    static let landscape = KeyboardMetrics(
        candidateHeight: 38, rowHeight: 32, columnGap: 6, rowGap: 7,
        insets: UIEdgeInsets(top: 4, left: 6, bottom: 3, right: 6)
    )
}

/// 计算每一页按键的位置。只依赖传入的参数，不读取界面状态。
struct KeyboardLayout {
    var layout: KeyboardSettings.Layout
    var page: KeyboardPage
    var isEnglish: Bool
    var isShifted: Bool
    var returnKey: Key
    var metrics: KeyboardMetrics
    var width: CGFloat

    func keys() -> [PlacedKey] {
        switch page {
        case .letters: layout == .nine && !isEnglish ? nineKeys() : letterKeys()
        case .numbers: symbolKeys(numberRows, switchTo: Key(action: .page(.symbols), face: .text("#+="), role: .function, spokenName: "更多符号"))
        case .symbols: symbolKeys(symbolRows, switchTo: Key(action: .page(.numbers), face: .text("123"), role: .function, spokenName: "数字"))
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
            : [chars("【】｛｝#%^*+="), chars("_—\\｜～《》$&·"), chars("…，。？！‘")]
    }

    private var backspace: Key { Key(action: .backspace, face: .symbol("delete.left"), role: .function, spokenName: "删除") }
    private var space: Key { Key(action: .space, face: .text(isEnglish ? "space" : "空格")) }
    private var language: Key {
        Key(action: .toggleLanguage, face: .text(isEnglish ? "中" : "英"), role: .function, spokenName: isEnglish ? "切换到中文" : "切换到英文")
    }

    // MARK: 26 键

    /// 十个等宽按键占满一行时的单键宽度，其他行按它对齐。
    private var unit: CGFloat { (contentWidth - metrics.columnGap * 9) / 10 }
    private var contentWidth: CGFloat { width - metrics.insets.left - metrics.insets.right }

    private func letterKeys() -> [PlacedKey] {
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map { chars(isShifted ? $0.uppercased() : $0) }
        let shift = Key(
            action: .shift, face: .symbol(isShifted ? "shift.fill" : "shift"),
            role: .function, spokenName: "大写", isSelected: isShifted
        )
        return centered(rows[0], row: 0) + centered(rows[1], row: 1)
            + flanked(rows[2], row: 2, left: shift, keyWidth: unit)
            + bottomRow(pageKey: Key(action: .page(.numbers), face: .text("123"), role: .function, spokenName: "数字"))
    }

    private func symbolKeys(_ rows: [[String]], switchTo: Key) -> [PlacedKey] {
        let side = sideWidth(count: 7, keyWidth: unit)
        let count = CGFloat(rows[2].count)
        let middle = contentWidth - side * 2 - metrics.columnGap * 4
        let keyWidth = (middle - metrics.columnGap * (count - 1)) / count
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
        let side = sideWidth(count: 7, keyWidth: unit)
        return [place(left, x: metrics.insets.left, width: side, row: row)]
            + line(characters, x: (width - total) / 2, keyWidth: keyWidth, row: row)
            + [place(backspace, x: width - metrics.insets.right - side, width: side, row: row)]
    }

    private func sideWidth(count: CGFloat, keyWidth: CGFloat) -> CGFloat {
        let middle = keyWidth * count + metrics.columnGap * (count - 1)
        return (contentWidth - middle) / 2 - metrics.columnGap * 2
    }

    private func bottomRow(pageKey: Key) -> [PlacedKey] {
        let small = unit * 1.25 + metrics.columnGap / 2
        let enter = small * 2 + metrics.columnGap
        var x = metrics.insets.left
        var result: [PlacedKey] = []
        for (key, keyWidth) in [
            (pageKey, small), (language, small),
            (space, contentWidth - enter * 2 - metrics.columnGap * 2), (returnKey, enter),
        ] {
            result.append(place(key, x: x, width: keyWidth, row: 3))
            x += keyWidth + metrics.columnGap
        }
        return result
    }

    // MARK: 9 键

    private func nineKeys() -> [PlacedKey] {
        let column = (contentWidth - metrics.columnGap * 4) / 5
        func cell(_ key: Key, _ x: Int, _ y: Int, columns: CGFloat = 1, rows: CGFloat = 1) -> PlacedKey {
            let origin = metrics.insets.left + CGFloat(x) * (column + metrics.columnGap)
            var placed = place(key, x: origin, width: column * columns + metrics.columnGap * (columns - 1), row: y)
            placed = PlacedKey(key: key, frame: CGRect(
                origin: placed.frame.origin,
                size: CGSize(width: placed.frame.width, height: metrics.rowHeight * rows + metrics.rowGap * (rows - 1))
            ))
            return placed
        }
        let groups = ["ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ"]
        var result = [
            cell(Key(action: .page(.numbers), face: .text("123"), role: .function, spokenName: "数字"), 0, 0),
            cell(Key(action: .page(.symbols), face: .text("#+="), role: .function, spokenName: "符号"), 0, 1),
            cell(language, 0, 2),
            // 数字 1 在九键方案里是分词键，没有输入时由引擎给出常用符号。
            cell(Key(action: .character("1"), face: .text("分词")), 1, 0),
        ]
        for (index, letters) in groups.enumerated() {
            let position = index + 1
            result.append(cell(Key(action: .character(String(position + 1)), face: .text(letters)), 1 + position % 3, position / 3))
        }
        return result + [
            cell(backspace, 4, 0),
            cell(Key(action: .clear, face: .text("重输"), role: .function), 4, 1),
            cell(returnKey, 4, 2, rows: 2),
            cell(space, 0, 3, columns: 4),
        ]
    }

    // MARK: 定位

    private func line(_ characters: [String], x: CGFloat, keyWidth: CGFloat, row: Int) -> [PlacedKey] {
        characters.enumerated().map { index, text in
            place(Key(action: .character(text), face: .text(text)), x: x + CGFloat(index) * (keyWidth + metrics.columnGap), width: keyWidth, row: row)
        }
    }

    private func place(_ key: Key, x: CGFloat, width: CGFloat, row: Int) -> PlacedKey {
        let y = metrics.insets.top + CGFloat(row) * (metrics.rowHeight + metrics.rowGap)
        return PlacedKey(key: key, frame: CGRect(x: x, y: y, width: width, height: metrics.rowHeight))
    }

    private func chars(_ text: String) -> [String] { text.map(String.init) }
}
