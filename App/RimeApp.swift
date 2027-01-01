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
            NavigationStack {
                SettingsView(storage: storage)
            }
            .dismissesKeyboardOnTap()
            .environment(sync)
            .environment(model)
            .task {
                if sync.isConfigured { await sync.sync() }
            }
        }
    }
}

struct SettingsView: View {
    let storage: Storage
    @Environment(SyncService.self) private var sync
    @Environment(\.openURL) private var openURL
    @State private var settings: KeyboardSettings
    @State private var trial = ""
    /// 试震时要持有到震动结束。
    @State private var haptics: KeyHaptics?

    init(storage: Storage) {
        self.storage = storage
        _settings = State(initialValue: KeyboardSettings.load(from: storage))
    }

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
                Text("路径：设置 → 通用 → 键盘 → 键盘 → 添加新键盘 → Rime。添加后点按 Rime，打开“允许完全访问”。未打开时，键盘读不到同步的词库。")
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
                Text("需要打开“允许完全访问”。更改在下次弹出键盘时生效。震动强度共 5 档，调节时会按所选强度震动一次。")
            }

            Section {
                NavigationLink("万象设置") { WanxiangView(settings: $settings) }
            }

            Section("词库与模型") {
                NavigationLink {
                    SyncView()
                } label: {
                    LabeledContent("WebDAV 同步", value: sync.isConfigured ? "已设置" : "未设置")
                }
                NavigationLink("语言模型") { ModelView() }
            }

            Section {
                Toggle("切换 App 时自动收起键盘", isOn: $settings.dismissOnAppSwitch)
            } header: {
                Text("实验功能")
            } footer: {
                Text("用于避免键盘未收起就切换 App 后，键盘顶部多出留白。下次弹出键盘时生效。底边上滑或 App 失去活跃状态时会尝试收起键盘。取消切换或打开控制中心也可能触发，返回后可能需要重新点按输入框。此功能不保证消除顶部留白。")
            }

            Section {
                NavigationLink("开源许可") { NoticesView() }
            }
        }
        .navigationTitle("Rime")
        .onChange(of: settings) { _, new in try? new.save(to: storage) }
        .onChange(of: sync.settingsRevision) { settings = KeyboardSettings.load(from: storage) }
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
                Text("服务器")
            } footer: {
                if sync.configuration.isPlainHTTP {
                    Text("HTTP 连接不加密，账号和词库会以明文传输，只适合在可信的局域网中使用。")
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
                Text("只用于显示，与 rime-webdav 网页中的设备名称相同。在网页中修改后，本机下次同步时更新。")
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
                Text("同步目录对应 PC 端 installation.yaml 中的 sync_dir。设备 ID 对应 installation_id，每台设备必须不同。修改设备 ID 后，服务器上会新建一个目录，原目录仍然保留。")
            }

            Section {
                Button("立即同步") {
                    Task { await sync.sync() }
                }
                .disabled(!sync.isConfigured)
                status
            } footer: {
                Text("打开 App 时会自动同步。PC 端需要先执行一次“用户资料同步”，词库才会出现在同步目录中。")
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
                Text("与电脑共用模糊音、上下文调频等设置，以最后修改的为准。首次打开时，本机的对应选项会改为电脑上的设置。电脑的 RimeSync 中也需要打开同名开关。")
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
                if sync.syncsClipboard {
                    NavigationLink("同步记录") { ClipboardLogView() }
                }
            } header: {
                Text("剪贴板")
            } footer: {
                Text("Rime 键盘弹出期间，实时上传本机新复制的文字，并取回其他设备最新复制的文字，取回后可直接粘贴。键盘收起后停止。实时取回需要新版 rime-webdav 服务端，连接其他 WebDAV 服务时每 5 秒检查一次。需要打开“允许完全访问”。系统询问是否允许粘贴时，需要选择允许；可在系统设置的 Rime 页面中把“从其他 App 粘贴”改为“允许”。\n\n服务器上只保留最新一条，以明文存放。复制的密码和验证码也可能被上传。打开后，键盘会保存服务器账号并连接该服务器；关闭后，键盘中的账号随即删除，服务器上的最后一条仍然保留。")
            }

            if sync.syncsClipboard {
                Section {
                    Link("下载快捷指令", destination: SyncCodeIntent.shortcut)
                    if let bundle = Bundle.main.bundleIdentifier, bundle != SyncCodeIntent.declaredBundle {
                        LabeledContent("当前包名", value: bundle)
                            .textSelection(.enabled)
                        Text("重新签名时包名已改变，下载的快捷指令可能找不到 Rime。需要在快捷指令中删除原动作，重新添加 Rime 的“同步短信验证码”，并把“短信”设为“快捷指令输入”。")
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("短信验证码")
                } footer: {
                    Text("收到短信时取出验证码并上传，其他设备可直接粘贴，不需要弹出键盘。下载后打开文件，添加到“快捷指令”即可，触发条件已包含在内，需要 iOS 27。添加后在快捷指令中确认自动化已打开、“运行前确认”已关闭，并在隐私设置中允许锁定时运行。\n\n没有找到验证码的短信不会上传。手机重启后需要先解锁一次。")
                }
            }
        }
        .onAppear { sync.refreshClipboardReport() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { sync.refreshClipboardReport() }
        }
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .disabled(sync.isRunning || sync.isRenaming)
        .navigationTitle("WebDAV 同步")
        .alert("修改本机名称", isPresented: $isRenaming) {
            TextField(sync.configuration.deviceID, text: $newName)
            Button("取消", role: .cancel) {}
            Button("保存") {
                Task { await sync.rename(newName) }
            }
        } message: {
            Text("最多 40 个字符。留空时显示设备 ID。")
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

struct ClipboardLogView: View {
    @Environment(SyncService.self) private var sync
    @Environment(\.scenePhase) private var scenePhase
    @State private var entries: [ClipboardLog.Entry] = []

    var body: some View {
        List {
            Section {
                if entries.isEmpty {
                    Text("没有记录").foregroundStyle(.secondary)
                }
                ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.text).foregroundStyle(entry.isFailure ? .red : .primary)
                        Text(Self.time(entry)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("只记录时间、方向和结果，不包含剪贴板内容。关闭“同步剪贴板”后删除。")
            }
        }
        .navigationTitle("同步记录")
        .toolbar {
            ShareLink(item: entries.map { Self.time($0) + "  " + $0.text }.joined(separator: "\n"))
                .disabled(entries.isEmpty)
        }
        .onAppear { entries = sync.clipboardLog() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { entries = sync.clipboardLog() }
        }
    }

    private static func time(_ entry: ClipboardLog.Entry) -> String {
        entry.date.formatted(.verbatim("\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)", timeZone: .current, calendar: .current))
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
                Text("万象语法模型用于改善长句的候选排序。开关在下次弹出键盘时生效，不影响个人词库。")
            }
        }
        .navigationTitle("语言模型")
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.data]) { result in
            if case .success(let url) = result { model.importFile(url) }
        }
    }
}
