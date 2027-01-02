import Foundation

/// 万象方案的个性化选项。只收录在手机键盘上实测有效果的选项，默认值保持方案原有的行为。
struct WanxiangOptions: Codable, Equatable {
    enum Script: String, Codable, CaseIterable {
        case simplified = "s2s"
        case traditional = "s2t"
        case hongKong = "s2hk"
        case taiwan = "s2tw"

        var title: String {
            switch self {
            case .simplified: "简体"
            case .traditional: "繁体"
            case .hongKong: "香港繁体"
            case .taiwan: "台湾繁体"
            }
        }
    }

    /// 模糊音，规则取自 `wanxiang_algebra.yaml`。
    enum Fuzzy: String, Codable, CaseIterable {
        case zZh, cCh, sSh, nL, hF, rL, rY, kG, enEng, inIng

        var title: String {
            switch self {
            case .zZh: "z / zh"
            case .cCh: "c / ch"
            case .sSh: "s / sh"
            case .nL: "n / l"
            case .hF: "h / f"
            case .rL: "r / l"
            case .rY: "r / y"
            case .kG: "k / g"
            case .enEng: "en / eng"
            case .inIng: "in / ing"
            }
        }

        var rules: [String] {
            switch self {
            case .zZh: ["derive/^zh/z", "derive/^z([^h]*)/zh$1"]
            case .cCh: ["derive/^ch/c", "derive/^c([^h]*)/ch$1"]
            case .sSh: ["derive/^sh/s", "derive/^s([^h]*)/sh$1"]
            case .nL: ["derive/^l/n", "derive/^n/l"]
            case .hF: ["derive/^h/f", "derive/^f/h"]
            case .rL: ["derive/^r/l", "derive/^l/r"]
            case .rY: ["derive/^y/r", "derive/^r/y"]
            case .kG: ["derive/^k/g", "derive/^g/k"]
            case .enEng: ["derive/(ē|é|ě|è|e)ng(.*)$/$1n$2", "derive/(ē|é|ě|è|e)n([^g].*)?$/$1ng$2"]
            case .inIng: ["derive/(ī|í|ǐ|ì|i)ng(.*)$/$1n$2", "derive/(ī|í|ǐ|ì|i)n([^g].*)?$/$1ng$2"]
            }
        }
    }

    // 候选
    var script = Script.simplified
    var emoji = false
    var showsTones = false
    /// 仅 26 键有效。
    var hidesRareCharacters = false

    // 联想与排序
    var usesPersonalDictionary = true
    var predictsNextWord = true
    var ranksByPersonalContext = true
    /// 联想和个人上下文调频参考的上文最多几个汉字。
    var maxContextLength = 8
    static let contextLengths = 1...30
    /// 输入数字后，同音字里的量词排到最前。由联想和调频的脚本实现，两者都关闭时不起作用。
    var prioritizesClassifiers = false
    /// 与方案的 `user_predict/custom_classifiers` 一致。万象默认使用这份列表，留空才会关闭。
    private static let classifiers = "个只名位口人头匹条群批伙多张把件台部块根颗粒滴片朵面扇顶栋座所辆艘架盏支枝杆双对副套打串束排阵堆叠摞扎杯瓶盒包份碗锅盆桶袋罐盘次场局回趟顿番遍声项宗桩款步招年月天周岁秒分刻代期届任夜季本册篇首句段卷幅节堂门帖字行米寸尺里斤两吨克升元角毛笔百千万亿"
    /// 没有下载语法模型时不起作用。
    var ranksByModel = true
    var swapsOnRetype = false

    // 输入
    var fuzzy: Set<Fuzzy> = []
    var corrects = false
    var completes = true
    /// 仅 9 键有效。
    var abbreviations = true

    // 中英文混合的词，例如“T恤”，仅 26 键有效
    var mixedWords = true
    var completesMixedWords = true

    // 英文，仅 26 键有效
    var englishWords = true
    var translatesEnglish = false
    var spacesEnglish = true
}

extension WanxiangOptions {
    /// 引擎打开后设置的开关。互斥的一组要逐个写明，librime 不会自动关闭同组的其他项。
    var switches: [(name: String, isOn: Bool)] {
        // 个人词库关闭时也不能记录联想。
        let predicts = usesPersonalDictionary && predictsNextWord
        let ranks = usesPersonalDictionary && ranksByPersonalContext
        return Script.allCases.map { ($0.rawValue, $0 == script) } + [
            ("emoji", emoji),
            ("tone_display", showsTones), ("full_pinyin", !showsTones),
            ("charset_filter", hidesRareCharacters),
            ("user_predict_off", !predicts && !ranks),
            ("user_predict_reorder", ranks && !predicts),
            ("user_predict_post", predicts),
            ("abbrev", abbreviations),
            ("english", englishWords), ("english_chinese", translatesEnglish),
            // 万象会把提示拼进组字串，而组字串要原样显示在输入框里。
            ("super_tips", false),
        ]
    }

    /// 写在方案里的配置，必须在载入方案之前改。
    var flags: [(path: String, isOn: Bool)] {
        [
            ("translator/enable_user_dict", usesPersonalDictionary),
            ("wanxiang_english/enable_user_dict", usesPersonalDictionary),
            ("translator/contextual_suggestions", ranksByModel),
            ("translator/enable_correction", corrects),
            ("translator/enable_completion", completes),
            ("wanxiang_mixedcode/enable_completion", completesMixedWords),
            ("user_predict/enable_fallback_reorder", swapsOnRetype),
            // 由 scripts/user_predict.patch 添加，让联想和上下文调频同时生效。
            ("user_predict/reorder_with_post", ranksByPersonalContext),
        ]
    }

    var strings: [(path: String, value: String)] {
        [
            ("wanxiang_english/english_spacing", spacesEnglish ? "smart" : "off"),
            ("user_predict/max_context_length", String(maxContextLength)),
            ("user_predict/custom_classifiers", prioritizesClassifiers ? Self.classifiers : ""),
            // 翻译器只处理带有指定标签的输入，换成不存在的标签就不再提供候选。
            ("wanxiang_mixedcode/tag", mixedWords ? "abc" : "disabled"),
        ]
            // 联想词默认不参与简繁转换。
            + ["s2t", "s2hk", "s2tw"].map { ("\($0)/tags/@1", "wanxiang_predict") }
    }
}

/// 与电脑共用的设置。名称和取值与 rhyme-webdav 的 `settings` 一致，修改时两边都要检查。
extension WanxiangOptions {
    enum SyncKey {
        static let script = "script"
        static let emoji = "emoji"
        static let tones = "tone_display"
        static let rareCharacters = "charset_filter"
        static let personalContext = "user_predict"
        static let contextLength = "max_context_length"
        static let classifiers = "number_classifiers"
        static let model = "contextual_suggestions"
        static let swapsOnRetype = "fallback_reorder"
        static let correction = "correction"
        static let completion = "completion"
        static let mixedWords = "mixedcode"
        static let mixedCompletion = "mixedcode_completion"
        static let english = "english"
        static let translation = "english_chinese"
        static let spacing = "english_spacing"
    }

    private static let syncedFlags: [String: WritableKeyPath<WanxiangOptions, Bool>] = [
        SyncKey.emoji: \.emoji, SyncKey.tones: \.showsTones, SyncKey.rareCharacters: \.hidesRareCharacters,
        SyncKey.classifiers: \.prioritizesClassifiers, SyncKey.model: \.ranksByModel, SyncKey.swapsOnRetype: \.swapsOnRetype,
        SyncKey.correction: \.corrects, SyncKey.completion: \.completes,
        SyncKey.mixedWords: \.mixedWords, SyncKey.mixedCompletion: \.completesMixedWords,
        SyncKey.english: \.englishWords, SyncKey.translation: \.translatesEnglish,
    ]

    var syncValues: [String: String] {
        var values = Self.syncedFlags.mapValues { String(self[keyPath: $0]) }
        for item in Fuzzy.allCases { values[item.syncKey] = String(fuzzy.contains(item)) }
        values[SyncKey.script] = script.rawValue
        values[SyncKey.spacing] = spacesEnglish ? "smart" : "off"
        values[SyncKey.contextLength] = String(maxContextLength)
        // 电脑上的“弹出预测”与上下文调频互斥，手机可以同时打开，所以只同步调频。
        values[SyncKey.personalContext] = ranksByPersonalContext ? "reorder" : "off"
        return values
    }

    /// 写入其他设备的取值。手机不支持时返回 false，不做修改。
    @discardableResult
    mutating func apply(_ value: String, for key: String) -> Bool {
        switch key {
        case SyncKey.script:
            guard let new = Script(rawValue: value) else { return false }
            script = new
        case SyncKey.spacing:
            guard ["smart", "off"].contains(value) else { return false }
            spacesEnglish = value == "smart"
        case SyncKey.contextLength:
            guard let length = Int(value), Self.contextLengths.contains(length), String(length) == value else { return false }
            maxContextLength = length
        case SyncKey.personalContext:
            guard ["reorder", "off"].contains(value) else { return false }
            ranksByPersonalContext = value == "reorder"
        default:
            guard let isOn = Bool(value) else { return false }
            if let path = Self.syncedFlags[key] {
                self[keyPath: path] = isOn
            } else if let item = Fuzzy.allCases.first(where: { $0.syncKey == key }) {
                if isOn { fuzzy.insert(item) } else { fuzzy.remove(item) }
            } else {
                return false
            }
        }
        return true
    }
}

extension WanxiangOptions.Fuzzy {
    var syncKey: String {
        switch self {
        case .zZh: "fuzzy/z_zh"
        case .cCh: "fuzzy/c_ch"
        case .sSh: "fuzzy/s_sh"
        case .nL: "fuzzy/nl"
        case .hF: "fuzzy/hf"
        case .rL: "fuzzy/rl"
        case .rY: "fuzzy/ry"
        case .kG: "fuzzy/kg"
        case .enEng: "fuzzy/en_eng"
        case .inIng: "fuzzy/in_ing"
        }
    }
}
