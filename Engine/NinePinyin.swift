import Foundation

/// 9 键的拼音筛选：把输入串中的数字换成选定音节的字母，引擎就只给出对应读音的候选。
///
/// 例如 `64426` 选 `ni` 后变成 `ni426`。万象的 9 键方案接受字母和数字混合的输入，
/// 但不接受单个声母，所以只提供完整音节。
enum NinePinyin {
    /// 当前位置可选的音节，长的在前。
    static func choices(input: String, preedit: String) -> [String] {
        guard let range = pendingDigits(input: input, preedit: preedit) else { return [] }
        let digits = input[range]
        return syllables
            .filter { digits.hasPrefix($0.code) }
            .sorted { ($1.text.count, $0.text) < ($0.text.count, $1.text) }
            .map(\.text)
    }

    static func applying(_ syllable: String, input: String, preedit: String) -> String? {
        let code = code(syllable)
        guard let range = pendingDigits(input: input, preedit: preedit), input[range].hasPrefix(code) else { return nil }
        let head = input[..<range.lowerBound]
        let tail = input[input.index(range.lowerBound, offsetBy: code.count)...]
        return head + (needsDelimiter(head.last, syllable) ? "'" : "") + syllable + tail
    }

    /// 退格前把末尾已选定的字母还原成数字，否则会留下半个音节，后续按键无法与它组合。
    static func revertingLetters(input: String, preedit: String) -> String? {
        guard input.last?.isLetter == true, let start = unconfirmedStart(input: input, preedit: preedit) else { return nil }
        var lower = input.endIndex
        while lower > start {
            let previous = input.index(before: lower)
            guard input[previous].isLetter || input[previous] == "'" else { break }
            lower = previous
        }
        return input[..<lower] + String(input[lower...].map { digit($0) ?? $0 })
    }

    private static func needsDelimiter(_ previous: Character?, _ syllable: String) -> Bool {
        guard let previous, previous.isLetter, let first = syllable.first else { return false }
        return "aoe".contains(first) || (previous == "n" && first == "g") || (previous == "e" && first == "r")
    }

    private static func pendingDigits(input: String, preedit: String) -> Range<String.Index>? {
        guard let start = unconfirmedStart(input: input, preedit: preedit),
              let lower = input[start...].firstIndex(where: \.isNumber) else { return nil }
        return lower..<(input[lower...].firstIndex { !$0.isNumber } ?? input.endIndex)
    }

    /// 已经选过字的部分在组字串里是汉字，剩余部分是拼音，由此推算输入串中未选字的起点。
    private static func unconfirmedStart(input: String, preedit: String) -> String.Index? {
        // 打开声调显示时，组字串里的拼音带声调符号。
        let preedit = preedit.folding(options: .diacriticInsensitive, locale: nil)
        guard let lastWord = preedit.lastIndex(where: { !$0.isASCII }) else { return input.startIndex }
        let rest = code(String(preedit[preedit.index(after: lastWord)...].filter(\.isLetter)))
        var remaining = Array(rest)
        var index = input.endIndex
        while let expected = remaining.last, index > input.startIndex {
            index = input.index(before: index)
            if input[index] == "'" { continue }
            guard (digit(input[index]) ?? input[index]) == expected else { return nil }
            remaining.removeLast()
        }
        return remaining.isEmpty && index < input.endIndex ? index : nil
    }

    private static func code(_ text: String) -> String { String(text.map { digit($0) ?? $0 }) }

    private static func digit(_ character: Character) -> Character? {
        guard let value = character.asciiValue, (97...122).contains(value) else { return nil }
        return keypad[Int(value) - 97]
    }

    private static let keypad = Array("22233344455566677778889999")

    /// 取自万象单字表的全部读音，去掉没有韵母的 m、n、ng、hm。
    private static let syllables: [(text: String, code: String)] = """
    a ai an ang ao ba bai ban bang bao bei ben beng bi bian biang biao bie bin bing bo bu ca cai can cang cao ce
    cei cen ceng cha chai chan chang chao che chen cheng chi chong chou chu chua chuai chuan chuang chui chun
    chuo ci cong cou cu cuan cui cun cuo da dai dan dang dao de dei den deng di dia dian diao die ding diu dong
    dou du duan dui dun duo e ei en eng er fa fan fang fei fen feng fiao fo fou fu ga gai gan gang gao ge gei
    gen geng gong gou gu gua guai guan guang gui gun guo ha hai han hang hao he hei hen heng hong hou hu hua
    huai huan huang hui hun huo ji jia jian jiang jiao jie jin jing jiong jiu ju juan jue jun ka kai kan kang
    kao ke kei ken keng kong kou ku kua kuai kuan kuang kui kun kuo la lai lan lang lao le lei leng li lia lian
    liang liao lie lin ling liu lo long lou lu luan lun luo lv lve ma mai man mang mao me mei men meng mi mian
    miao mie min ming miu mo mou mu na nai nan nang nao ne nei nen neng ni nian niang niao nie nin ning niu nong
    nou nu nuan nun nuo nv nve o ou pa pai pan pang pao pei pen peng pi pian piao pie pin ping po pou pu qi qia
    qian qiang qiao qie qin qing qiong qiu qu quan que qun ran rang rao re ren reng ri rong rou ru rua ruan rui
    run ruo sa sai san sang sao se sen seng sha shai shan shang shao she shei shen sheng shi shou shu shua shuai
    shuan shuang shui shun shuo si song sou su suan sui sun suo ta tai tan tang tao te tei teng ti tian tiao tie
    ting tong tou tu tuan tui tun tuo wa wai wan wang wei wen weng wo wu xi xia xian xiang xiao xie xin xing
    xiong xiu xu xuan xue xun ya yan yang yao ye yi yin ying yo yong you yu yuan yue yun za zai zan zang zao ze
    zei zen zeng zha zhai zhan zhang zhao zhe zhei zhen zheng zhi zhong zhou zhu zhua zhuai zhuan zhuang zhui
    zhun zhuo zi zong zou zu zuan zui zun zuo
    """.split(whereSeparator: \.isWhitespace).map { (String($0), code(String($0))) }
}
