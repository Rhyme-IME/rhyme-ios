import AppIntents
import Foundation
import RimeSync

/// 供快捷指令的“信息”自动化调用：从短信中取出验证码，上传后由其他设备复制。
///
/// iOS 不允许 App 读取短信，只能由快捷指令把正文交进来。后台 App 也不能写剪贴板，
/// 所以把验证码作为结果返回，需要复制到本机时由快捷指令完成。
struct SyncCodeIntent: AppIntent {
    /// `scripts/build-shortcut.sh` 生成的快捷指令按这个包名查找动作。
    static let declaredBundle = "dev.sor85.rime"
    static let shortcut = URL(string: "https://raw.githubusercontent.com/Sor85/rime-ios/main/Shortcuts/sync-sms-code.shortcut")!

    enum Failure: Error, CustomLocalizedStringResourceConvertible {
        case disabled

        var localizedStringResource: LocalizedStringResource { "需要先在 Rime 的“WebDAV 同步”中打开“同步剪贴板”" }
    }

    static let title: LocalizedStringResource = "同步短信验证码"
    static let description = IntentDescription("找出短信中的验证码，上传到同步目录，供其他设备粘贴。没有验证码时不上传。")
    static let openAppWhenRun = false
    /// 收到短信时手机通常锁着。
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "短信", inputConnectionBehavior: .connectToPreviousIntentResult)
    var message: String

    static var parameterSummary: some ParameterSummary { Summary("同步\(\.$message)中的验证码") }

    func perform() async throws -> some IntentResult & ReturnsValue<String?> {
        guard let code = VerificationCode.find(in: message) else { return .result(value: nil) }
        let storage = Storage.current()
        guard let group = storage.group, let access = ClipboardAccess.load(group: group) else { throw Failure.disabled }
        let log = ClipboardLog(url: storage.clipboardLog)
        do {
            try await access.sync(clipboard: SystemClipboard(), stateURL: storage.clipboardState).send(code)
            log.add("手机 → 服务器：已上传短信验证码")
        } catch {
            log.add("短信验证码上传失败：\(error.localizedDescription)", isFailure: true)
            throw error
        }
        return .result(value: code)
    }
}
