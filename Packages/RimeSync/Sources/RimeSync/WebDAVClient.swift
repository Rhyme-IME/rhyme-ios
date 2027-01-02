import Foundation

public enum WebDAVError: Error, Equatable, LocalizedError {
    case unauthorized
    case notFound(String)
    case status(Int, String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .unauthorized: "WebDAV 用户名或密码错误，或该账号没有访问权限"
        case .notFound(let path): "WebDAV 上不存在：\(path)"
        case .status(let code, let path): "WebDAV 返回错误 \(code)：\(path)"
        case .invalidResponse: "服务器返回的内容不是有效的 WebDAV 响应"
        }
    }
}

public struct WebDAVItem: Equatable, Sendable {
    public let name: String
    public let isDirectory: Bool
    /// 内容版本。优先使用 ETag，服务器不提供时退回到修改时间加大小。
    public let version: String
}

/// 同步所需的最小 WebDAV 客户端。不提供删除接口，避免误删其他设备的数据。
public struct WebDAVClient: Sendable {
    private let root: URL
    private let authorization: String
    private let session: URLSession
    private let timeout: TimeInterval

    public init(root: URL, username: String, password: String, session: URLSession = .shared, timeout: TimeInterval = 60) {
        self.root = root
        self.timeout = timeout
        self.authorization = "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
        self.session = session
    }

    public func list(_ path: [String]) async throws -> [WebDAVItem] {
        let url = url(path, isDirectory: true)
        var request = request("PROPFIND", url)
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getetag/><d:getlastmodified/><d:getcontentlength/></d:prop></d:propfind>
        """.utf8)
        let data = try await send(request, accepting: [207])
        return try MultistatusParser.parse(data, base: url)
    }

    public func download(_ path: [String]) async throws -> Data {
        try await send(request("GET", url(path, isDirectory: false)), accepting: [200])
    }

    struct Change {
        /// 与 `version` 相同或文件不存在时为 nil。
        var data: Data?
        var version: String?
        /// 服务器支持等待更新。
        var waits: Bool
    }

    /// 下载与 `version` 不同的内容。服务器不提供 ETag 时每次都会下载。
    ///
    /// - Parameter wait: 没有变化时，请求服务器最多等待这么多秒，有更新就立即返回。
    ///   只有 rhyme-webdav 支持，其他服务器会忽略并立即返回。
    func download(_ path: [String], ifChangedFrom version: String?, wait: Int?) async throws -> Change {
        var request = request("GET", url(path, isDirectory: false))
        if let version { request.setValue(version, forHTTPHeaderField: "If-None-Match") }
        if let wait {
            request.setValue("wait=\(wait)", forHTTPHeaderField: "Prefer")
            request.timeoutInterval += TimeInterval(wait)
        }
        let (data, response) = try await respond(to: request, accepting: [200, 304, 404])
        let waits = response.value(forHTTPHeaderField: "Preference-Applied") != nil
        switch response.statusCode {
        case 304: return Change(data: nil, version: version, waits: waits)
        case 404: return Change(data: nil, version: nil, waits: waits)
        default: return Change(data: data, version: response.value(forHTTPHeaderField: "ETag"), waits: waits)
        }
    }

    public func upload(_ data: Data, to path: [String]) async throws {
        var request = request("PUT", url(path, isDirectory: false))
        request.httpBody = data
        _ = try await send(request, accepting: [200, 201, 204])
    }

    /// 目录已存在时服务器返回 405，视为成功。
    public func makeDirectory(_ path: [String]) async throws {
        _ = try await send(request("MKCOL", url(path, isDirectory: true)), accepting: [201, 405])
    }

    /// 目录地址必须以斜杠结尾：部分服务器会重定向，而重定向会丢掉 PROPFIND 方法和认证信息。
    private func url(_ path: [String], isDirectory: Bool) -> URL {
        var url = root
        for (index, component) in path.enumerated() {
            url.append(component: component, directoryHint: isDirectory || index < path.count - 1 ? .isDirectory : .notDirectory)
        }
        if isDirectory, path.isEmpty, !url.absoluteString.hasSuffix("/") {
            url.append(path: "", directoryHint: .isDirectory)
        }
        return url
    }

    private func request(_ method: String, _ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        return request
    }

    private func send(_ request: URLRequest, accepting codes: Set<Int>) async throws -> Data {
        try await respond(to: request, accepting: codes).0
    }

    private func respond(to request: URLRequest, accepting codes: Set<Int>) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw WebDAVError.invalidResponse }
        let status = response.statusCode
        if codes.contains(status) { return (data, response) }
        let path = request.url?.path(percentEncoded: false) ?? ""
        switch status {
        case 401, 403: throw WebDAVError.unauthorized
        case 404: throw WebDAVError.notFound(path)
        default: throw WebDAVError.status(status, path)
        }
    }
}

final class MultistatusParser: NSObject, XMLParserDelegate {
    private struct Entry {
        var href = ""
        var isDirectory = false
        var etag = ""
        var modified = ""
        var length = ""
    }

    private var entries: [Entry] = []
    private var current: Entry?
    private var text = ""
    private var sawRoot = false

    static func parse(_ data: Data, base: URL) throws -> [WebDAVItem] {
        let delegate = MultistatusParser()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        guard parser.parse(), delegate.sawRoot else { throw WebDAVError.invalidResponse }

        let own = base.pathComponents
        return delegate.entries.compactMap { entry in
            // href 可能是完整地址，也可能只是路径。
            guard let url = URL(string: entry.href, relativeTo: base) else { return nil }
            let components = url.absoluteURL.pathComponents
            guard components.count == own.count + 1, let name = components.last else { return nil }
            // Apache 对刚写入的文件先返回弱 ETag（W/ 前缀），约 1 秒后变成强 ETag，按同一版本处理。
            let etag = entry.etag.hasPrefix("W/") ? String(entry.etag.dropFirst(2)) : entry.etag
            let version = etag.isEmpty ? "\(entry.modified)|\(entry.length)" : etag
            return WebDAVItem(name: name, isDirectory: entry.isDirectory, version: version)
        }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        guard namespaceURI == "DAV:" else { return }
        text = ""
        switch name {
        case "multistatus": sawRoot = true
        case "response": current = Entry()
        case "collection": current?.isDirectory = true
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard namespaceURI == "DAV:" else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "href": current?.href = value
        case "getetag": if !value.isEmpty { current?.etag = value }
        case "getlastmodified": if !value.isEmpty { current?.modified = value }
        case "getcontentlength": if !value.isEmpty { current?.length = value }
        case "response":
            if let current { entries.append(current) }
            current = nil
        default: break
        }
        text = ""
    }
}
