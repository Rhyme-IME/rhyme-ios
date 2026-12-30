import CryptoKit
import Foundation
import Observation

/// 管理万象语法模型。
///
/// librime 按文件是否存在决定是否加载模型，所以开关就是把文件移入或移出用户目录，不需要重新部署。
@MainActor
@Observable
final class ModelStore {
    enum Failure: Error, LocalizedError {
        case assetMissing
        case badResponse(Int)
        case checksum
        case invalidFile

        var errorDescription: String? {
            switch self {
            case .assetMissing: "发布页中没有找到模型文件"
            case .badResponse(let code): "下载服务器返回错误 \(code)"
            case .checksum: "模型文件校验失败，已删除"
            case .invalidFile: "所选文件不是 Rime 语法模型"
            }
        }
    }

    enum Status: Equatable {
        case missing
        case downloading(Double)
        case verifying
        case ready
    }

    nonisolated static let fileName = "wanxiang-lts-zh-hans.gram"
    private static let release = URL(string: "https://api.github.com/repos/amzxyz/RIME-LMDG/releases/tags/LTS")!

    private(set) var status = Status.missing
    private(set) var isEnabled = false
    private(set) var errorMessage: String?

    @ObservationIgnored private let active: URL
    @ObservationIgnored private let parked: URL
    @ObservationIgnored private var task: Task<Void, Never>?

    init(storage: Storage) {
        active = storage.user.appending(component: Self.fileName)
        parked = storage.root.appending(components: "Models", Self.fileName)
        refresh()
    }

    func setEnabled(_ enabled: Bool) {
        perform {
            let (from, to) = enabled ? (parked, active) : (active, parked)
            guard FileManager.default.fileExists(atPath: from.path) else { return }
            try Self.move(from, to: to)
        }
    }

    func delete() {
        perform {
            for url in [active, parked] where FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    func download() {
        guard task == nil else { return }
        errorMessage = nil
        status = .downloading(0)
        task = Task {
            do {
                let asset = try await Self.findAsset()
                let file = try await fetch(asset)
                defer { try? FileManager.default.removeItem(at: file) }
                status = .verifying
                try await install(file, sha256: asset.sha256)
            } catch is CancellationError {
            } catch let error as URLError where error.code == .cancelled {
            } catch {
                errorMessage = error.localizedDescription
            }
            task = nil
            refresh()
        }
    }

    func cancel() {
        task?.cancel()
    }

    /// 导入通过其他途径下载的模型文件。
    func importFile(_ url: URL) {
        guard task == nil else { return }
        errorMessage = nil
        status = .verifying
        task = Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                try await install(url, sha256: nil)
            } catch {
                errorMessage = error.localizedDescription
            }
            task = nil
            refresh()
        }
    }

    private func perform(_ body: () throws -> Void) {
        do {
            errorMessage = nil
            try body()
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
    }

    private func refresh() {
        isEnabled = FileManager.default.fileExists(atPath: active.path)
        status = isEnabled || FileManager.default.fileExists(atPath: parked.path) ? .ready : .missing
    }

    private func fetch(_ asset: Asset) async throws -> URL {
        let progress = DownloadProgress { [weak self] fraction in
            Task { @MainActor in
                guard let self, case .downloading = self.status else { return }
                self.status = .downloading(fraction)
            }
        }
        let (file, response) = try await URLSession.shared.download(from: asset.url, delegate: progress)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.badResponse(code) }
        return file
    }

    /// 先在同一卷内准备好完整文件再改名，键盘不会读到写了一半的模型。
    private func install(_ source: URL, sha256: String?) async throws {
        let destination = active
        let staging = parked.appendingPathExtension("part")
        try await Task.detached(priority: .userInitiated) {
            defer { try? FileManager.default.removeItem(at: staging) }
            try Self.checkFormat(source)
            try FileManager.default.createDirectory(at: staging.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: staging)
            try FileManager.default.copyItem(at: source, to: staging)
            if let sha256, try Self.digest(staging) != sha256 { throw Failure.checksum }
            try Self.move(staging, to: destination)
        }.value
        try? FileManager.default.removeItem(at: parked)
    }

    private struct Asset {
        let url: URL
        let sha256: String?
    }

    private static func findAsset() async throws -> Asset {
        struct Release: Decodable {
            struct Item: Decodable {
                let name: String
                let digest: String?
                let browser_download_url: URL
            }
            let assets: [Item]
        }
        let (data, response) = try await URLSession.shared.data(from: release)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.badResponse(code) }
        guard let item = try JSONDecoder().decode(Release.self, from: data).assets.first(where: { $0.name == fileName })
        else { throw Failure.assetMissing }
        let digest = item.digest.flatMap { $0.hasPrefix("sha256:") ? String($0.dropFirst(7)) : nil }
        return Asset(url: item.browser_download_url, sha256: digest)
    }

    nonisolated private static func move(_ source: URL, to destination: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if files.fileExists(atPath: destination.path) { try files.removeItem(at: destination) }
        try files.moveItem(at: source, to: destination)
    }

    nonisolated private static func checkFormat(_ url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let magic = Data("Rime::Grammar/".utf8)
        guard try handle.read(upToCount: magic.count) == magic else { throw Failure.invalidFile }
    }

    nonisolated private static func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while try autoreleasepool(invoking: {
            guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { return false }
            hash.update(data: chunk)
            return true
        }) {}
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// async 版 download 不会回调进度方法，只能观察任务自带的 progress。
private final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let handler: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(handler: @escaping @Sendable (Double) -> Void) {
        self.handler = handler
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [handler] progress, _ in
            handler(progress.fractionCompleted)
        }
    }
}
