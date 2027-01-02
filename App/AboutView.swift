import SwiftUI

struct AboutView: View {
    let storage: Storage
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    Image("Logo")
                        .resizable()
                        .frame(width: 96, height: 96)
                        .clipShape(.rect(cornerRadius: 22, style: .continuous))
                        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                        .padding(.bottom, 10)
                        .accessibilityHidden(true)
                    Text("韵").font(.title.bold())
                    Text("Rhyme \(version)").font(.subheadline).foregroundStyle(.secondary)
                    Text("Rime 引擎 · 万象拼音").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .listRowBackground(Color.clear)
            }

            Section {
                link("源代码", "chevron.left.forwardslash.chevron.right", "https://github.com/Rhyme-IME/rhyme-ios")
                link("同步服务端", "server.rack", "https://github.com/Rhyme-IME/rhyme-webdav")
                link("反馈问题", "exclamationmark.bubble", "https://github.com/Rhyme-IME/rhyme-ios/issues")
            }

            Section {
                NavigationLink { LogView(storage: storage) } label: { Label("日志", systemImage: "list.bullet.rectangle") }
                NavigationLink { NoticesView() } label: { Label("开源许可", systemImage: "doc.text") }
            } footer: {
                Text("© 2026 Sor85 · MIT 许可")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 16)
            }
        }
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func link(_ title: String, _ symbol: String, _ url: String) -> some View {
        Link(destination: URL(string: url)!) {
            HStack {
                Label { Text(title).foregroundStyle(Color.primary) } icon: { Image(systemName: symbol) }
                Spacer()
                Image(systemName: "arrow.up.right").font(.footnote).foregroundStyle(.tertiary)
            }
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
