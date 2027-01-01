import SwiftUI
import UniformTypeIdentifiers

@main
struct RimeApp: App {
    @State private var sync: SyncService
    @State private var model: ModelStore
    private let storage: Storage

    init() {
        let storage = Storage.current()
        #if GAP_LAB && targetEnvironment(simulator)
        if let mode = ProcessInfo.processInfo.environment["GAP_MODE"], storage.isShared {
            var settings = KeyboardSettings.load(from: storage)
            settings.dismissOnAppSwitch = mode.hasPrefix("on")
            try? settings.save(to: storage)
            try? Data(mode.utf8).write(to: storage.root.appending(component: "gap-mode"), options: .atomic)
        }
        #endif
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
            } header: {
                Text("反馈")
            } footer: {
                Text("需要打开“允许完全访问”。更改在下次弹出键盘时生效。")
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
                Text("下次弹出键盘时生效。底边上滑或 App 失去活跃状态时会尝试收起键盘。取消切换或打开控制中心也可能触发，返回后可能需要重新点按输入框。此功能不保证消除顶部留白。")
            }

            Section {
                NavigationLink("开源许可") { NoticesView() }
            }
        }
        .navigationTitle("Rime")
        .onChange(of: settings) { _, new in try? new.save(to: storage) }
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
