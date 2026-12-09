import Foundation

public struct WebDAVConfiguration: Codable, Equatable, Sendable {
    public static let defaultURL = "https://dav.jianguoyun.com/dav/"

    public var url: String
    public var account: String
    public var password: String
    public var subDirectory: String
    public var deviceName: String
    public var syncBookProgress: Bool
    public var onlyLatestBackup: Bool
    public var autoBackup: Bool
    public var ignoreLocalBook: Bool

    public init(
        url: String = WebDAVConfiguration.defaultURL,
        account: String = "",
        password: String = "",
        subDirectory: String = "legado",
        deviceName: String = "",
        syncBookProgress: Bool = false,
        onlyLatestBackup: Bool = false,
        autoBackup: Bool = false,
        ignoreLocalBook: Bool = false
    ) {
        self.url = url
        self.account = account
        self.password = password
        self.subDirectory = subDirectory
        self.deviceName = deviceName
        self.syncBookProgress = syncBookProgress
        self.onlyLatestBackup = onlyLatestBackup
        self.autoBackup = autoBackup
        self.ignoreLocalBook = ignoreLocalBook
    }

    public var isConfigured: Bool {
        !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
            && !normalizedBaseURL.isEmpty
    }

    public var normalizedBaseURL: String {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        var base = trimmed.isEmpty ? Self.defaultURL : trimmed
        if base.lowercased().hasPrefix("davs://") {
            base = "https://" + base.dropFirst("davs://".count)
        } else if base.lowercased().hasPrefix("dav://") {
            base = "http://" + base.dropFirst("dav://".count)
        }
        if !base.hasSuffix("/") { base += "/" }
        return base
    }

    public var rootURL: String {
        var result = normalizedBaseURL
        let dir = subDirectory
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !dir.isEmpty {
            let encoded = dir.split(separator: "/").map {
                String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0)
            }.joined(separator: "/")
            result += encoded + "/"
        }
        return result
    }

    public var bookProgressURL: String { rootURL + "bookProgress/" }
    public var booksURL: String { rootURL + "books/" }
    public var backgroundURL: String { rootURL + "background/" }

    public var authorization: WebDAVAuthorization? {
        guard isConfigured else { return nil }
        return WebDAVAuthorization(username: account.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
    }
}

public struct WebDAVAuthorization: Equatable, Sendable {
    public let username: String
    public let password: String

    public init(username: String, password: String) {
        self.username = username
        self.password = password
    }

    public var headerValue: String {
        let raw = "\(username):\(password)"
        return "Basic \(Data(raw.utf8).base64EncodedString())"
    }
}

public struct WebDAVFile: Codable, Hashable, Identifiable, Sendable {
    public let url: String
    public let displayName: String
    public let pathName: String
    public let size: Int64
    public let contentType: String
    public let resourceType: String
    public let lastModified: Int64

    public var id: String { url }

    public var isDirectory: Bool {
        contentType.lowercased() == "httpd/unix-directory"
            || resourceType.lowercased().contains("collection")
    }

    public init(
        url: String,
        displayName: String,
        pathName: String = "",
        size: Int64 = 0,
        contentType: String = "",
        resourceType: String = "",
        lastModified: Int64 = 0
    ) {
        self.url = url
        self.displayName = displayName
        self.pathName = pathName
        self.size = size
        self.contentType = contentType
        self.resourceType = resourceType
        self.lastModified = lastModified
    }
}

public enum WebDAVError: Error, LocalizedError, Equatable {
    case unconfigured
    case invalidURL(String)
    case unauthorized
    case notFound(String)
    case httpError(Int, String)

    public var errorDescription: String? {
        switch self {
        case .unconfigured: "WebDAV 尚未配置账号或密码"
        case .invalidURL(let value): "WebDAV 地址无效：\(value)"
        case .unauthorized: "WebDAV 认证失败，请检查账号和应用密码"
        case .notFound(let path): "远程路径不存在：\(path)"
        case .httpError(let code, let detail):
            detail.isEmpty ? "WebDAV 请求失败（HTTP \(code)）" : "WebDAV 请求失败（HTTP \(code)）：\(detail)"
        }
    }
}

public struct WebDAVClient: Sendable {
    private static let propfindDirectoryBody = """
        <?xml version="1.0" encoding="utf-8"?>
        <a:propfind xmlns:a="DAV:">
            <a:prop>
                <a:displayname/>
                <a:resourcetype/>
                <a:getcontentlength/>
                <a:getcontenttype/>
                <a:creationdate/>
                <a:getlastmodified/>
            </a:prop>
        </a:propfind>
        """

    private static let propfindExistsBody = """
        <?xml version="1.0" encoding="utf-8"?>
        <propfind xmlns="DAV:">
            <prop>
                <resourcetype/>
            </prop>
        </propfind>
        """

    private let transport: any HTTPTransport

    public init(transport: any HTTPTransport = URLSessionHTTPTransport.shared) {
        self.transport = transport
    }

    public func check(url rawURL: String, authorization: WebDAVAuthorization) async throws {
        let request = try makeRequest(
            url: rawURL,
            method: "PROPFIND",
            authorization: authorization,
            headers: ["Depth": "0", "Content-Type": "application/xml; charset=utf-8"],
            body: Data(Self.propfindExistsBody.utf8)
        )
        let response = try await transport.data(for: request)
        if response.statusCode == 401 || response.statusCode == 403 {
            throw WebDAVError.unauthorized
        }
        guard (200...299).contains(response.statusCode) || response.statusCode == 404 else {
            throw Self.error(from: response, path: rawURL)
        }
    }

    public func exists(url rawURL: String, authorization: WebDAVAuthorization) async throws -> Bool {
        let request = try makeRequest(
            url: rawURL,
            method: "PROPFIND",
            authorization: authorization,
            headers: ["Depth": "0", "Content-Type": "application/xml; charset=utf-8"],
            body: Data(Self.propfindExistsBody.utf8)
        )
        let response = try await transport.data(for: request)
        if response.statusCode == 401 || response.statusCode == 403 {
            throw WebDAVError.unauthorized
        }
        if response.statusCode == 404 { return false }
        return (200...299).contains(response.statusCode)
    }

    public func makeDirectory(url rawURL: String, authorization: WebDAVAuthorization) async throws {
        let dirURL = rawURL.hasSuffix("/") ? rawURL : rawURL + "/"
        if try await exists(url: dirURL, authorization: authorization) { return }
        let request = try makeRequest(url: dirURL, method: "MKCOL", authorization: authorization)
        let response = try await transport.data(for: request)
        if response.statusCode == 401 || response.statusCode == 403 {
            throw WebDAVError.unauthorized
        }
        // 405 Method Not Allowed is returned by some servers when the directory already exists.
        guard (200...299).contains(response.statusCode) || response.statusCode == 405 else {
            throw Self.error(from: response, path: dirURL)
        }
    }

    public func ensureDirectoryTree(from baseURL: String, to targetURL: String, authorization: WebDAVAuthorization) async throws {
        let normalizedBase = normalizeScheme(baseURL).hasSuffix("/") ? normalizeScheme(baseURL) : normalizeScheme(baseURL) + "/"
        let normalizedTarget = normalizeScheme(targetURL).hasSuffix("/") ? normalizeScheme(targetURL) : normalizeScheme(targetURL) + "/"
        guard normalizedTarget.hasPrefix(normalizedBase) else {
            try await makeDirectory(url: normalizedTarget, authorization: authorization)
            return
        }
        let remainder = String(normalizedTarget.dropFirst(normalizedBase.count))
        let segments = remainder.split(separator: "/").map(String.init)
        var current = normalizedBase
        for segment in segments {
            current += segment + "/"
            try await makeDirectory(url: current, authorization: authorization)
        }
    }

    public func listFiles(url rawURL: String, authorization: WebDAVAuthorization) async throws -> [WebDAVFile] {
        let normalized = normalizeScheme(rawURL)
        let request = try makeRequest(
            url: normalized,
            method: "PROPFIND",
            authorization: authorization,
            headers: ["Depth": "1", "Content-Type": "application/xml; charset=utf-8"],
            body: Data(Self.propfindDirectoryBody.utf8)
        )
        let response = try await transport.data(for: request)
        try validate(response, path: normalized)
        let parsed = WebDAVXMLParser.parse(data: response.data, requestURL: normalized)
        let selfKey = canonicalComparePath(normalized)
        return parsed.filter { canonicalComparePath($0.url) != selfKey }
    }

    public func download(url rawURL: String, authorization: WebDAVAuthorization) async throws -> Data {
        let request = try makeRequest(url: rawURL, method: "GET", authorization: authorization)
        let response = try await transport.data(for: request)
        try validate(response, path: rawURL)
        return response.data
    }

    public func upload(
        data: Data,
        to rawURL: String,
        contentType: String = "application/octet-stream",
        authorization: WebDAVAuthorization
    ) async throws {
        let request = try makeRequest(
            url: rawURL,
            method: "PUT",
            authorization: authorization,
            headers: ["Content-Type": contentType],
            body: data
        )
        let response = try await transport.data(for: request)
        try validate(response, path: rawURL)
    }

    public func delete(url rawURL: String, authorization: WebDAVAuthorization) async throws {
        let request = try makeRequest(url: rawURL, method: "DELETE", authorization: authorization)
        let response = try await transport.data(for: request)
        try validate(response, path: rawURL)
    }

    private func makeRequest(
        url rawURL: String,
        method: String,
        authorization: WebDAVAuthorization,
        headers: [String: String] = [:],
        body: Data? = nil
    ) throws -> URLRequest {
        let normalized = normalizeScheme(rawURL)
        guard let url = URL(string: normalized) else {
            throw WebDAVError.invalidURL(rawURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(authorization.headerValue, forHTTPHeaderField: "Authorization")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = body
        return request
    }

    private func normalizeScheme(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("davs://") {
            return "https://" + trimmed.dropFirst("davs://".count)
        }
        if trimmed.lowercased().hasPrefix("dav://") {
            return "http://" + trimmed.dropFirst("dav://".count)
        }
        return trimmed
    }

    private func validate(_ response: HTTPResponse, path: String) throws {
        guard (200...299).contains(response.statusCode) else {
            throw Self.error(from: response, path: path)
        }
    }

    private static func error(from response: HTTPResponse, path: String) -> WebDAVError {
        if response.statusCode == 401 || response.statusCode == 403 {
            return .unauthorized
        }
        if response.statusCode == 404 {
            return .notFound(path)
        }
        let detail = String(data: response.data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let shortened = detail.count > 200 ? String(detail.prefix(200)) : detail
        return .httpError(response.statusCode, shortened)
    }

    private func canonicalComparePath(_ rawURL: String) -> String {
        guard let components = URLComponents(string: rawURL) else {
            return rawURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        }
        let host = (components.host ?? "").lowercased()
        let path = (components.path.removingPercentEncoding ?? components.path)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return "\(host)/\(path)"
    }
}

private final class WebDAVXMLParser: NSObject, XMLParserDelegate {
    private let baseOrigin: String
    private var results: [WebDAVFile] = []
    private var inResponse = false
    private var inResourceType = false
    private var currentElement = ""
    private var currentText = ""

    private var href = ""
    private var displayName = ""
    private var contentType = ""
    private var resourceType = ""
    private var contentLength: Int64 = 0
    private var lastModified: Int64 = 0

    static func parse(data: Data, requestURL: String) -> [WebDAVFile] {
        guard let url = URL(string: requestURL), let scheme = url.scheme, let host = url.host else {
            return []
        }
        let port = url.port.map { ":\($0)" } ?? ""
        let origin = "\(scheme)://\(host)\(port)"
        let delegate = WebDAVXMLParser(baseOrigin: origin)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.parse()
        return delegate.results
    }

    private init(baseOrigin: String) {
        self.baseOrigin = baseOrigin
    }

    private func localName(_ elementName: String) -> String {
        if let colon = elementName.lastIndex(of: ":") {
            return String(elementName[elementName.index(after: colon)...]).lowercased()
        }
        return elementName.lowercased()
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = localName(elementName)
        if name == "response" {
            inResponse = true
            inResourceType = false
            href = ""
            displayName = ""
            contentType = ""
            resourceType = ""
            contentLength = 0
            lastModified = 0
        } else if inResponse {
            if name == "resourcetype" {
                inResourceType = true
            } else if inResourceType {
                if !resourceType.isEmpty { resourceType += "," }
                resourceType += name
            }
            currentElement = name
            currentText = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inResponse else { return }
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = localName(elementName)
        if name == "resourcetype" {
            inResourceType = false
        } else if inResponse {
            let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "href":
                if href.isEmpty { href = trimmed }
            case "displayname":
                if displayName.isEmpty { displayName = trimmed }
            case "getcontenttype":
                if contentType.isEmpty { contentType = trimmed }
            case "getcontentlength":
                if let parsed = Int64(trimmed) { contentLength = parsed }
            case "getlastmodified":
                if let parsed = Self.parseDateMillis(trimmed) { lastModified = parsed }
            case "response":
                finalizeEntry()
                inResponse = false
            default:
                break
            }
            currentElement = ""
            currentText = ""
        }
    }

    private func finalizeEntry() {
        guard !href.isEmpty else { return }
        let decodedHref = href.removingPercentEncoding ?? href
        let trimmedPath = decodedHref.hasSuffix("/") ? String(decodedHref.dropLast()) : decodedHref
        let fallbackName = trimmedPath.split(separator: "/").last.map(String.init) ?? trimmedPath
        let resolvedDisplayName = displayName.isEmpty
            ? fallbackName
            : (displayName.removingPercentEncoding ?? displayName)
        let isDir = contentType.lowercased() == "httpd/unix-directory"
            || resourceType.lowercased().contains("collection")
        var fullURL: String
        if href.lowercased().hasPrefix("http://") || href.lowercased().hasPrefix("https://") {
            fullURL = href
        } else if href.hasPrefix("/") {
            fullURL = baseOrigin + href
        } else {
            fullURL = baseOrigin + "/" + href
        }
        if isDir && !fullURL.hasSuffix("/") {
            fullURL += "/"
        }
        results.append(WebDAVFile(
            url: fullURL,
            displayName: resolvedDisplayName,
            pathName: decodedHref,
            size: contentLength,
            contentType: contentType,
            resourceType: resourceType,
            lastModified: lastModified
        ))
    }

    private static func parseDateMillis(_ raw: String) -> Int64? {
        let rfc1123 = DateFormatter()
        rfc1123.locale = Locale(identifier: "en_US_POSIX")
        rfc1123.timeZone = TimeZone(secondsFromGMT: 0)
        for format in [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "EEEE, dd-MMM-yy HH:mm:ss zzz",
            "EEE MMM d HH:mm:ss yyyy"
        ] {
            rfc1123.dateFormat = format
            if let date = rfc1123.date(from: raw) {
                return Int64(date.timeIntervalSince1970 * 1_000)
            }
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: raw) {
            return Int64(date.timeIntervalSince1970 * 1_000)
        }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: raw) {
            return Int64(date.timeIntervalSince1970 * 1_000)
        }
        return nil
    }
}
