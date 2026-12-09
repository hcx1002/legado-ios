import Foundation

public enum LegadoDeepLinkRoute: Equatable, Sendable {
    case bookSource(src: String)
    case rssSource(src: String)
    case replaceRule(src: String)
    case txtTocRule(src: String)
    case httpTTS(src: String)
    case dictRule(src: String)
    case theme(src: String)
    case readConfig(src: String)
    case addToBookshelf(src: String)
    case auto(src: String)

    public var src: String {
        switch self {
        case .bookSource(let src), .rssSource(let src), .replaceRule(let src),
             .txtTocRule(let src), .httpTTS(let src), .dictRule(let src),
             .theme(let src), .readConfig(let src), .addToBookshelf(let src), .auto(let src):
            return src
        }
    }
}

public enum RuleImportInput: Sendable, Equatable {
    case json(String)
    case remote(URL, withoutUserAgent: Bool)

    public static func parseDeepLink(_ url: URL) -> LegadoDeepLinkRoute? {
        guard ["legado", "yuedu"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        guard let rawSrc = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name.lowercased() == "src" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !rawSrc.isEmpty else {
            return nil
        }
        let host = url.host?.lowercased() ?? ""
        let path = url.path.lowercased()
        if host == "import" {
            switch path {
            case "/booksource": return .bookSource(src: rawSrc)
            case "/rsssource": return .rssSource(src: rawSrc)
            case "/replacerule": return .replaceRule(src: rawSrc)
            case "/texttocrule", "/txtrule": return .txtTocRule(src: rawSrc)
            case "/httptts": return .httpTTS(src: rawSrc)
            case "/dictrule": return .dictRule(src: rawSrc)
            case "/theme": return .theme(src: rawSrc)
            case "/readconfig": return .readConfig(src: rawSrc)
            case "/addtobookshelf": return .addToBookshelf(src: rawSrc)
            case "/auto", "/importonline", "", "/": return .auto(src: rawSrc)
            default: return .auto(src: rawSrc)
            }
        }
        if path == "/importonline" {
            switch host {
            case "booksource": return .bookSource(src: rawSrc)
            case "rsssource": return .rssSource(src: rawSrc)
            case "replace": return .replaceRule(src: rawSrc)
            default: return .auto(src: rawSrc)
            }
        }
        return nil
    }

    public static func parse(_ input: String, kind: String = "bookSource") throws -> Self {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("{"), value.hasSuffix("}") { return .json(value) }
        if value.hasPrefix("["), value.hasSuffix("]"), (try? JSONValue.decode(data: Data(value.utf8))) != nil {
            return .json(value)
        }
        if ShareCodeCodec.containsShareCode(value), let decoded = ShareCodeCodec.decode(value) {
            if let codeType = decoded.type, codeType.deepLinkKind.lowercased() != kind.lowercased() {
                throw BookSourceImportError.invalidDocument("口令类型不匹配，当前口令为\(codeType.displayName)")
            }
            return try parse(decoded.url, kind: kind)
        }
        if let start = value.range(of: "]("), value.hasSuffix(")") {
            value = String(value[start.upperBound..<value.index(before: value.endIndex)])
        }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "*`<> \n\r\t"))
        if let url = URL(string: value), ["legado", "yuedu"].contains(url.scheme?.lowercased() ?? "") {
            guard isDeepLink(url, for: kind),
                  let src = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name.lowercased() == "src" })?.value,
                  !["legado", "yuedu"].contains(URL(string: src.trimmingCharacters(in: .whitespacesAndNewlines))?.scheme?.lowercased() ?? "") else {
                throw BookSourceImportError.invalidDocument("二维码或深链类型不匹配，需要 \(kind)")
            }
            return try parse(src, kind: kind)
        }
        let marker = "#requestWithoutUA"
        let withoutUA = value.hasSuffix(marker)
        if withoutUA { value = String(value.dropLast(marker.count)) }
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host?.isEmpty == false else {
            throw BookSourceImportError.invalidDocument("请输入 JSON、HTTP(S) 地址、分享口令或 Legado 导入二维码")
        }
        return .remote(url, withoutUserAgent: withoutUA)
    }

    /// The generic Android import routes are resolved in the existing source
    /// preview, which checks the downloaded JSON type before presenting it.
    public static func isDeepLink(_ url: URL, for kind: String) -> Bool {
        guard ["legado", "yuedu"].contains(url.scheme?.lowercased() ?? "") else { return false }
        let host = url.host?.lowercased()
        let path = url.path.lowercased()
        let kind = kind.lowercased()
        if host == "import" {
            if path == "/" + kind { return true }
            if kind == "texttocrule", path == "/txtrule" { return true }
            return kind == "booksource" && ["/auto", "/importonline"].contains(path)
        }
        guard path == "/importonline" else { return false }
        switch kind {
        case "booksource": return host == "booksource"
        case "rsssource": return host == "rsssource"
        case "replacerule": return host == "replace"
        default: return false
        }
    }

    public func request() -> URLRequest? {
        guard case .remote(let url, let withoutUA) = self else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        if withoutUA { request.setValue("null", forHTTPHeaderField: "User-Agent") }
        return request
    }
}
