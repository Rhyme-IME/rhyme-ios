/// “同步项”页面的内容，名称和顺序与“万象设置”页面一致。模糊音的各组作为一项，一起打开或关闭。
///
/// 必须包含 `WanxiangOptions.syncValues` 的全部项，由 `Engine/Tests` 检查。
enum SyncItems {
    struct Item {
        let title: String
        let keys: [String]

        init(_ title: String, _ keys: String...) { (self.title, self.keys) = (title, keys) }
        init(_ title: String, keys: [String]) { (self.title, self.keys) = (title, keys) }

        func isIncluded(excluding excluded: Set<String>) -> Bool { excluded.isDisjoint(with: keys) }
    }

    private typealias Key = WanxiangOptions.SyncKey

    static let fuzzy = Item("模糊音", keys: WanxiangOptions.Fuzzy.allCases.map(\.syncKey))
    static let groups: [(title: String, items: [Item])] = [
        ("候选", [Item("字形", Key.script), Item("表情候选", Key.emoji), Item("拼音显示声调", Key.tones), Item("隐藏生僻字", Key.rareCharacters)]),
        ("个人习惯", [Item("个人上下文调频", Key.personalContext), Item("上文最大长度", Key.contextLength), Item("数字后量词优先", Key.classifiers)]),
        ("语言模型", [Item("语言模型调频", Key.model)]),
        ("输入", [fuzzy, Item("按键纠错", Key.correction), Item("长词补全", Key.completion), Item("退格重打时交换前两个候选", Key.swapsOnRetype)]),
        ("混合编码", [Item("混合编码词库", Key.mixedWords), Item("混合编码自动补全", Key.mixedCompletion)]),
        ("英文", [Item("英文单词候选", Key.english), Item("显示单词的中文翻译", Key.translation), Item("连续输入单词时自动加空格", Key.spacing)]),
    ]
    static let all = groups.flatMap(\.items)
}
