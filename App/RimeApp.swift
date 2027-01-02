import RimeSync
import SwiftUI
import UniformTypeIdentifiers

@main
struct RimeApp: App {
    @State private var sync: SyncService
    @State private var model: ModelStore
    private let storage: Storage

    init() {
        let storage = Storage.current()
        self.storage = storage
        _sync = State(initialValue: SyncService(storage: storage))
        _model = State(initialValue: ModelStore(storage: storage))
    }

    var body: some Scene {
        WindowGroup {
            RootView(storage: storage)
                .dismissesKeyboardOnTap()
                .environment(sync)
                .environment(model)
                .task {
                    if sync.isConfigured { await sync.sync() }
                }
        }
    }
}

/// 底部标签栏。“基础设置”和“万象设置”改的是同一个文件，所以设置由这里统一持有和保存。
struct RootView: View {
    let storage: Storage
    @Environment(SyncService.self) private var sync
    @State private var settings: KeyboardSettings

    init(storage: Storage) {
        self.storage = storage
        _settings = State(initialValue: KeyboardSettings.load(from: storage))
    }

    var body: some View {
        TabView {
            Tab("基础设置", systemImage: "keyboard") {
                NavigationStack { BasicView(settings: $settings, storage: storage) }
            }
            Tab("同步设置", systemImage: "arrow.triangle.2.circlepath") {
                NavigationStack { SyncView() }
            }
            Tab("万象设置", systemImage: "character.book.closed") {
                NavigationStack { WanxiangView(settings: $settings, storage: storage) }
            }
            Tab("关于", systemImage: "info.circle") {
                NavigationStack { AboutView(storage: storage) }
            }
        }
        .onChange(of: settings) { _, new in try? new.save(to: storage) }
        .onChange(of: sync.settingsRevision) { settings = KeyboardSettings.load(from: storage) }
    }
}

struct BasicView: View {
    @Binding var settings: KeyboardSettings
    let storage: Storage
    @Environment(\.openURL) private var openURL
    @State private var trial = ""
    /// 试震时要持有到震动结束。
    @State private var haptics: KeyHaptics?

    var body: some View {
        Form {
            if !storage.isShared {
                Section {
                    Label("签名中没有 App Group，键盘无法读取同步后的词库。重新签名时需要保留 App Group 权限。", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button("打开系统设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                TextField("试输入", text: $trial, axis: .vertical)
                    .accessibilityIdentifier("trial")
            } header: {
                Text("启用键盘")
            } footer: {
                Text("设置 → 通用 → 键盘 → 键盘 → 添加新键盘 → 韵。添加后点按“韵”，打开“允许完全访问”，否则键盘读不到同步的词库。")
            }

            Section("键盘布局") {
                Picker("中文键盘", selection: $settings.layout) {
                    Text("拼音 26 键").tag(KeyboardSettings.Layout.full)
                    Text("拼音 9 键").tag(KeyboardSettings.Layout.nine)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }

            Section {
                Toggle("按键震动", isOn: $settings.haptics)
                if settings.haptics {
                    LabeledContent("震动强度") {
                        Slider(value: hapticLevel, in: Double(KeyboardSettings.hapticLevels.lowerBound)...Double(KeyboardSettings.hapticLevels.upperBound), step: 1) {
                            Text("震动强度")
                        } minimumValueLabel: {
                            Text("弱")
                        } maximumValueLabel: {
                            Text("强")
                        }
                        .accessibilityValue("第 \(settings.hapticLevel) 档")
                    }
                }
            } header: {
                Text("反馈")
            } footer: {
                Text("需要打开“允许完全访问”。")
            }

            Section {
                Toggle("切换 App 时自动收起键盘", isOn: $settings.dismissOnAppSwitch)
            } header: {
                Text("实验功能")
            } footer: {
                Text("减少切换 App 后键盘顶部多出的留白，不保证完全消除。取消切换或打开控制中心时，键盘也可能收起。")
            }
        }
        .navigationTitle("基础设置")
    }

    private var hapticLevel: Binding<Double> {
        Binding {
            Double(settings.hapticLevel)
        } set: { value in
            let level = Int(value.rounded())
            // 拖动时会反复收到同一档的数值，只在换档时震动。
            guard level != settings.hapticLevel else { return }
            settings.hapticLevel = level
            let haptics = KeyHaptics(level: level)
            haptics.play()
            self.haptics = haptics
        }
    }
}

struct AboutView: View {
    let storage: Storage
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    var body: some View {
        Form {
            Section { LabeledContent("版本", value: version) }
            Section {
                NavigationLink("日志") { LogView(storage: storage) }
                NavigationLink("开源许可") { NoticesView() }
            }
        }
        .navigationTitle("关于")
    }
}

struct NoticesView: View {
    private let text = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    var body: some View {
        ScrollView {
            Text(text)
                .font(.footnote)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle("开源许可")
    }
}

struct SyncView: View {
    @Environment(SyncService.self) private var sync
    @Environment(\.scenePhase) private var scenePhase
    @State private var isRenaming = false
    @State private var newName = ""

    var body: some View {
        @Bindable var sync = sync
        Form {
            Section {
                TextField("https://example.com/dav", text: $sync.configuration.server)
                    .keyboardType(.URL)
                TextField("用户名", text: $sync.configuration.username)
                    .textContentType(.username)
                SecureField("密码", text: $sync.password)
                    .textContentType(.password)
            } header: {
                Text("WebDAV 服务器")
            } footer: {
                if sync.configuration.isPlainHTTP {
                    Text("HTTP 连接不加密，账号和词库以明文传输，只适合可信的局域网。")
                }
            }

            Section {
                LabeledContent("本机名称", value: sync.deviceName.isEmpty ? sync.configuration.deviceID : sync.deviceName)
                Button("修改本机名称") {
                    newName = sync.deviceName
                    isRenaming = true
                }
                .disabled(!sync.isConfigured)
                if sync.isRenaming {
                    HStack {
                        Text("正在保存名称")
                        Spacer()
                        ProgressView()
                    }
                }
                if let message = sync.renameError {
                    Text(message).foregroundStyle(.red)
                        .accessibilityIdentifier("rename-error")
                }
            } footer: {
                Text("只用于显示，与 rhyme-webdav 网页中的设备名称相同。")
            }

            Section {
                LabeledContent("同步目录") {
                    TextField("Rime/sync", text: $sync.configuration.directory)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("设备 ID") {
                    TextField("iphone", text: $sync.configuration.deviceID)
                        .multilineTextAlignment(.trailing)
                }
            } footer: {
                Text("对应 PC 端 installation.yaml 中的 sync_dir 和 installation_id。每台设备的 ID 必须不同，修改后服务器上会新建目录，原目录保留。")
            }

            Section {
                Button("立即同步") {
                    Task { await sync.sync() }
                }
                .disabled(!sync.isConfigured)
                status
            } footer: {
                Text("打开 App 时自动同步。PC 端需要先执行一次“用户资料同步”。")
            }

            Section {
                Toggle("同步万象设置", isOn: $sync.syncsSettings)
                    .disabled(!sync.isConfigured)
                if let message = sync.settingsError {
                    Text(message).foregroundStyle(.red)
                }
            } header: {
                Text("万象设置")
            } footer: {
                Text("与电脑共用模糊音、上下文调频等设置，以最后修改的为准，首次打开时采用电脑上的设置。电脑的 RimeSync 中也需要打开同名开关。")
            }

            Section {
                Toggle("同步剪贴板", isOn: $sync.syncsClipboard)
                    .disabled(!sync.isConfigured)
                if let message = sync.clipboardError {
                    Text(message).foregroundStyle(.red)
                } else if let report = sync.clipboardReport {
                    if let failure = report.failure {
                        Text("上次同步失败：\(failure)").foregroundStyle(.red)
                    } else {
                        LabeledContent("上次同步", value: report.date.formatted(date: .abbreviated, time: .shortened))
                    }
                }
            } header: {
                Text("剪贴板")
            } footer: {
                Text("“韵”键盘弹出期间，与其他设备互传新复制的文字。需要打开“允许完全访问”，并在系统设置的“韵”页面中把“从其他 App 粘贴”改为“允许”，否则系统会反复询问。实时取回需要新版 rhyme-webdav 服务端，其他服务每 5 秒检查一次。\n\n复制的密码和验证码也可能被上传。服务器以明文保存最新一条，关闭同步后仍然保留。打开期间，键盘会保存服务器账号。")
            }

            if sync.syncsClipboard {
                Section {
                    Link("下载快捷指令", destination: SyncCodeIntent.shortcut)
                    if let bundle = Bundle.main.bundleIdentifier, bundle != SyncCodeIntent.declaredBundle {
                        LabeledContent("当前包名", value: bundle)
                            .textSelection(.enabled)
                        Text("重新签名时包名已改变，下载的快捷指令可能找不到“韵”。需要在快捷指令中删除原动作，重新添加“韵”的“同步短信验证码”，并把“短信”设为“快捷指令输入”。")
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("短信验证码")
                } footer: {
                    Text("收到短信后自动上传验证码，不需要弹出键盘。需要 iOS 27。打开下载的文件，添加到“快捷指令”，确认自动化已打开、“运行前确认”已关闭，并在隐私设置中允许锁定时运行。\n\n没有验证码的短信不会上传。手机重启后需要先解锁一次。")
                }
            }
        }
        .onAppear { sync.refreshClipboardReport() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: sync.refreshClipboardReport()
            // 填完后直接回到桌面时不会触发 onDisappear。
            case .background: try? sync.saveConfiguration()
            default: break
            }
        }
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .disabled(sync.isRunning || sync.isRenaming)
        .navigationTitle("同步设置")
        .alert("修改本机名称", isPresented: $isRenaming) {
            TextField(sync.configuration.deviceID, text: $newName)
            Button("取消", role: .cancel) {}
            Button("保存") {
                Task { await sync.rename(newName) }
            }
        } message: {
            Text("最多 40 个字符。")
        }
        .onDisappear { try? sync.saveConfiguration() }
    }

    @ViewBuilder private var status: some View {
        switch sync.status {
        case .idle:
            EmptyView()
        case .running(let step):
            HStack {
                Text(step)
                Spacer()
                ProgressView()
            }
        case .finished(let date, let downloaded, let uploaded):
            LabeledContent("同步完成", value: date.formatted(date: .omitted, time: .shortened))
            LabeledContent("下载 / 上传", value: "\(downloaded) / \(uploaded) 个词库")
        case .failed(let message):
            Text(message).foregroundStyle(.red)
        }
    }
}

struct ModelView: View {
    @Environment(ModelStore.self) private var model
    @State private var isImporting = false

    var body: some View {
        Form {
            Section {
                switch model.status {
                case .missing:
                    Button("下载模型（约 384 MB）") { model.download() }
                    Button("从文件导入") { isImporting = true }
                case .downloading(let fraction):
                    ProgressView(value: fraction) {
                        Text("正在下载 \(fraction.formatted(.percent.precision(.fractionLength(0))))")
                    }
                    Button("取消下载", role: .cancel) { model.cancel() }
                case .verifying:
                    HStack {
                        Text("正在校验")
                        Spacer()
                        ProgressView()
                    }
                case .ready:
                    Toggle("使用语言模型", isOn: Binding { model.isEnabled } set: { model.setEnabled($0) })
                    Button("删除模型", role: .destructive) { model.delete() }
                }
                if let message = model.errorMessage {
                    Text(message).foregroundStyle(.red)
                }
            } footer: {
                Text("改善长句的候选排序，不影响个人词库。")
            }
        }
        .navigationTitle("语言模型")
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.data]) { result in
            if case .success(let url) = result { model.importFile(url) }
        }
    }
}
