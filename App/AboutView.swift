import SwiftUI

struct AboutView: View {
    let storage: Storage
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    var body: some View {
        Page(startsWithTitle: false) {
            VStack(spacing: 6) {
                Logo(size: 66)
                    .shadow(color: Theme.primary.opacity(0.25), radius: 10, y: 6)
                    .padding(.bottom, 8)
                Text("韵输入法").font(.title2.bold())
                Text("Rime 引擎 · 万象拼音").font(.footnote).foregroundStyle(Theme.muted)
                Text("Rhyme for iOS · \(version)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 8)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 10)
            .padding(.vertical, 24)
            .background(alignment: .bottom) {
                Waves()
                    .stroke(Theme.wave.opacity(0.28), lineWidth: 0.75)
                    .frame(height: 110)
                    .accessibilityHidden(true)
            }
            .background(RadialGradient(colors: [Theme.sub, Theme.soft], center: UnitPoint(x: 0.5, y: 0.15), startRadius: 0, endRadius: 210))
            .clipShape(.rect(cornerRadius: Metrics.cornerRadius, style: .continuous))
            .cardSpacing()

            Card("项目与支持") {
                link("源代码", "chevron.left.forwardslash.chevron.right", "https://github.com/Rhyme-IME/rhyme-ios")
                link("同步服务端", "server.rack", "https://github.com/Rhyme-IME/rhyme-webdav")
                link("反馈问题", "exclamationmark.bubble", "https://github.com/Rhyme-IME/rhyme-ios/issues")
            }

            Card("应用信息") {
                NavigationLink { LogView(storage: storage) } label: { JumpLabel(title: "日志", systemImage: "doc.text") }
                NavigationLink { NoticesView() } label: { JumpLabel(title: "开源许可", systemImage: "book", value: "GPL-3.0") }
            }

            Text("© 2026 Sor85 · GPL-3.0 许可")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity)
        }
        .tabTitle("关于")
    }

    private func link(_ title: String, _ symbol: String, _ url: String) -> some View {
        Link(destination: URL(string: url)!) { JumpLabel(title: title, systemImage: symbol, isExternal: true) }
    }
}

/// 一组从左到右起伏的细线。
private struct Waves: Shape {
    func path(in rect: CGRect) -> Path {
        // 坐标取自 440 × 100 的画布，随实际大小缩放。
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x / 440 * rect.width, y: rect.minY + y / 100 * rect.height)
        }
        var path = Path()
        for index in 0..<15 {
            let i = CGFloat(index)
            let middle = 72 + i * 3, control = 114 + i * 4
            path.move(to: point(-5, 8 + i * 5))
            path.addQuadCurve(to: point(220, middle), control: point(110, control))
            path.addQuadCurve(to: point(450, 18 + i * 6), control: point(330, 2 * middle - control))
        }
        return path
    }
}

struct NoticesView: View {
    private let text = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    var body: some View {
        Page {
            Card("韵 · GPL-3.0") {
                link("项目许可", "https://github.com/Rhyme-IME/rhyme-ios/blob/HEAD/LICENSE")
            }
            Card("第三方声明") {
                link("Rime 引擎", "https://github.com/rime/librime")
                link("万象拼音", "https://github.com/amzxyz/rime_wanxiang")
                Text(text)
                    .font(.caption)
                    .textSelection(.enabled)
                    .padding(.vertical, 6)
            }
        }
        .pageTitle("开源许可")
    }

    private func link(_ title: String, _ url: String) -> some View {
        Link(destination: URL(string: url)!) { JumpLabel(title: title, isExternal: true) }
    }
}
