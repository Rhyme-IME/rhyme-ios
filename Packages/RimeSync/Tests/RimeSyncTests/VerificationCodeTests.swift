import Testing
@testable import RimeSync

struct VerificationCodeTests {
    @Test(arguments: [
        ("【淘宝】您的验证码是 123456，5分钟内有效，请勿泄露。", "123456"),
        ("【某银行】尾号1234的客户，您的动态密码为 567890，客服 95588。", "567890"),
        ("【微博】8421（登录验证码），请勿告诉他人。", "8421"),
        ("345678为您的登录验证码，5分钟内有效，客服95588", "345678"),
        ("【商城】订单12345的验证码是678901", "678901"),
        ("【支付】您正在支付1280.50元，校验码：334455。", "334455"),
        ("【某云】验证码：A7K9Q2，2026年12月31日前有效", "A7K9Q2"),
        ("【Apple】你的 Apple 账户代码为：112233。请勿与他人共享。验证码 112233", "112233"),
        ("G-204815 is your Google verification code.", "204815"),
        ("Your Example code is 123 456. Don't share it.", "123456"),
        ("123-456 is your WhatsApp code", "123456"),
        ("Your code: 7788\nhttps://example.com/a1b2c3d4", "7788"),
        ("您的驗證碼為 908172，請於 10 分鐘內輸入", "908172"),
        ("Your verification code is 246810.\n\n@example.com #246810", "246810"),
    ])
    func 识别验证码(message: String, code: String) {
        #expect(VerificationCode.find(in: message) == code)
    }

    @Test(arguments: [
        "", "晚上 1830 在老地方见", "【快递】包裹已到，请凭 12345 取件", "验证码已发送至尾号1234的手机",
        "请勿把验证码告诉任何人，客服不会索要", "您的验证码请在 https://example.com/v/83921 查看",
        "本次消费 1280元，如有疑问请勿提供验证码",
    ])
    func 没有验证码时不猜测(message: String) {
        #expect(VerificationCode.find(in: message) == nil)
    }
}
