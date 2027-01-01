import Foundation

/// 从短信正文中找出验证码。
public enum VerificationCode {
    private static let keyword = try! NSRegularExpression(
        pattern: "[验驗][证證][代]?[码碼]|[校检檢][验驗][码碼]|[动動][态態](?:[码碼]|密[码碼]|口令)|(?:授权|授權|确认|確認|安全|登录|登錄|登入|一次性)(?:[码碼]|密[码碼])|(?<![a-z])(?:verification|passcode|code|otp|pin)(?![a-z])",
        options: .caseInsensitive
    )
    /// 4 到 8 位字母数字，或中间有空格、连字符的 6 位数字。排除金额、网址、日期、卡号尾号等更长内容的一部分。
    private static let candidate = try! NSRegularExpression(
        pattern: "(?<![A-Za-z0-9./*_=&?+¥$￥-]|G-|[尾末][号號]|[尾末][号號][为為是 ])(?:G-)?([0-9]{3}[ -][0-9]{3}|[A-Za-z0-9]{4,8})(?![A-Za-z0-9/*_=@]|[.:-][A-Za-z0-9]|\\s?[元年%])"
    )
    private static let breaks = Set("，。；！？,.;!?\n")

    /// 没有提到验证码，或找不到像验证码的内容时返回 nil。
    public static func find(in message: String) -> String? {
        let text = message as NSString
        let all = NSRange(location: 0, length: text.length)
        let keywords = keyword.matches(in: message, range: all).map(\.range)
        guard !keywords.isEmpty else { return nil }

        var best: (code: String, distance: Int)?
        for match in candidate.matches(in: message, range: all) {
            let code = text.substring(with: match.range(at: 1)).filter { $0 != " " && $0 != "-" }
            guard code.contains(where: \.isNumber) else { continue }
            for word in keywords {
                let isAfter = match.range.location >= word.upperBound
                let gap = isAfter ? NSRange(location: word.upperBound, length: match.range.location - word.upperBound)
                    : NSRange(location: match.range.upperBound, length: max(0, word.location - match.range.upperBound))
                // 隔着标点的内容多半是客服电话等其他信息。验证码通常写在“验证码”之后。
                let distance = gap.length + text.substring(with: gap).filter(breaks.contains).count * 10 + (isAfter ? 0 : 8)
                if distance < best?.distance ?? .max { best = (code, distance) }
            }
        }
        return best?.code
    }
}
