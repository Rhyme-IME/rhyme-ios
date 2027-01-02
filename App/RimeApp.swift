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
        }
        .backgroundTask(.appRefresh(SyncService.refreshTask)) { await sync.refreshInBackground() }
    }
}

/// 底部标签栏。“基础设置”和“万象设置”改的是同一个文件，所以设置由这里统一持有和保存。
struct RootView: View {
    let storage: Storage
    @Environment(SyncService.self) private var sync
    @Environment(\.scenePhase) private var scenePhase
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
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: Task { await sync.syncOnActivation() }
            case .background: sync.scheduleRefresh()
            default: break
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
            }

            Section {
                Button("立即同步") {
                    Task { await sync.sync() }
                }
                .disabled(!sync.isConfigured)
                status
                Toggle("自动同步", isOn: $sync.syncsAutomatically)
            } footer: {
                Text(!sync.syncsAutomatically || UIApplication.shared.backgroundRefreshStatus == .available
                    ? "打开 App 时同步，并约每小时在后台同步一次，具体时间由 iOS 决定。"
                    : "系统的“后台 App 刷新”已关闭，目前只在打开 App 时同步。")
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
                Text("与电脑共用模糊音、上下文调频等设置，以最后修改的为准。电脑的 RimeSync 中也需要打开同名开关。")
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
                Text("“韵”键盘弹出期间与其他设备互传文字，需要“允许完全访问”。内容以明文保存在服务器上，包括复制的密码。")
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
                    Text("收到短信后自动上传验证码。需要 iOS 27，并在快捷指令中关闭“运行前确认”。")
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
            if let date = sync.lastSync {
                LabeledContent("上次同步", value: date.formatted(date: .abbreviated, time: .shortened))
            }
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
