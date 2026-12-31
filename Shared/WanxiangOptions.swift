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
    /// 没有下载语法模型时不起作用。
    var ranksByModel = true
    var swapsOnRetype = false

    // 输入
    var fuzzy: Set<Fuzzy> = []
    var corrects = false
    var completes = true
    /// 仅 9 键有效。
    var abbreviations = true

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
            ("user_predict/enable_fallback_reorder", swapsOnRetype),
            // 由 scripts/user_predict.patch 添加，让联想和上下文调频同时生效。
            ("user_predict/reorder_with_post", ranksByPersonalContext),
        ]
    }

    var strings: [(path: String, value: String)] {
        [("wanxiang_english/english_spacing", spacesEnglish ? "smart" : "off")]
            // 联想词默认不参与简繁转换。
            + ["s2t", "s2hk", "s2tw"].map { ("\($0)/tags/@1", "wanxiang_predict") }
    }
}
