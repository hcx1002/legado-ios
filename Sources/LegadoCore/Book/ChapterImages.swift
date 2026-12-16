import Foundation
import SwiftSoup

public struct ChapterContentBlock: Equatable, Sendable, Identifiable {
    public enum Content: Equatable, Sendable {
        case text(String)
        case image(String)
    }

    public var id: Int { range.location }
    public let range: NSRange
    public let content: Content
}

public struct ChapterImageDescriptor: Equatable, Sendable {
    public let rawAddress: String
    public let url: String
    public let clickJS: String?
    public let style: String?
    public let width: String?
    public let rawOptions: String?

    public init(rawAddress: String, url: String, clickJS: String? = nil, style: String? = nil, width: String? = nil, rawOptions: String? = nil) {
        self.rawAddress = rawAddress
        self.url = url
        self.clickJS = clickJS
        self.style = style
        self.width = width
        self.rawOptions = rawOptions
    }
}

/// Keeps image request options intact, including older sources that embed
/// unescaped JSON quotes inside an img src attribute.
public struct ChapterImageParser: Sendable {
    public init() {}

    public static func parseAddress(_ rawAddress: String) -> ChapterImageDescriptor {
        let trimmed = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let expression = try? NSRegularExpression(pattern: #",\s*(?=\{)"#) else {
            return .init(rawAddress: trimmed, url: trimmed)
        }
        let matches = expression.matches(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed))
        for match in matches {
            guard let commaRange = Range(match.range, in: trimmed) else { continue }
            let jsonCandidate = String(trimmed[commaRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard jsonCandidate.hasPrefix("{"), jsonCandidate.hasSuffix("}") else { continue }
            if let dict = parseOptionsObject(jsonCandidate) {
                let urlPart = String(trimmed[..<commaRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let click = nonEmptyString(dict["click"]) ?? nonEmptyString(dict["js"])
                let style = nonEmptyString(dict["style"])
                let width = nonEmptyString(dict["width"])
                return .init(rawAddress: trimmed, url: urlPart, clickJS: click, style: style, width: width, rawOptions: jsonCandidate)
            }
        }
        return .init(rawAddress: trimmed, url: trimmed)
    }

    public static func decodeDataURI(_ rawAddress: String) -> (mimeType: String?, data: Data)? {
        let pure = parseAddress(rawAddress).url
        guard pure.lowercased().hasPrefix("data:"),
              let comma = pure.firstIndex(of: ",") else { return nil }
        let meta = String(pure[pure.index(pure.startIndex, offsetBy: 5)..<comma])
        let body = String(pure[pure.index(after: comma)...])
        let parts = meta.split(separator: ";").map(String.init)
        let mime = parts.first.flatMap { $0.isEmpty ? nil : $0 }
        let isBase64 = parts.contains { $0.caseInsensitiveCompare("base64") == .orderedSame }
        if isBase64 {
            guard let decoded = Data(base64Encoded: body, options: .ignoreUnknownCharacters) else { return nil }
            return (mime, decoded)
        }
        let unescaped = body.removingPercentEncoding ?? body
        return (mime, Data(unescaped.utf8))
    }

    private static func parseOptionsObject(_ json: String) -> [String: Any]? {
        let candidates: [String]
        if json.contains("\\\"") {
            candidates = [json, json.replacingOccurrences(of: "\\\"", with: "\"")]
        } else {
            candidates = [json]
        }
        for candidate in candidates {
            if let data = candidate.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return dict
            }
            if let value = try? LegadoURLBuilder.decodeLenientJSON(candidate),
               case .object(let map) = value {
                return map.mapValues { $0.stringValue }
            }
        }
        return nil
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        if let text = value as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let number = value as? NSNumber {
            return number.stringValue
        }
        return nil
    }

    public func imageTags(in content: String, baseURL: URL? = nil) -> [(range: Range<String.Index>, descriptor: ChapterImageDescriptor)] {
        var result: [(Range<String.Index>, ChapterImageDescriptor)] = []
        for range in ChapterImageMarkup.ranges(in: content) {
            if let source = imageSource(in: String(content[range])),
               let address = resolve(source, baseURL: baseURL) {
                result.append((range, Self.parseAddress(address)))
            }
        }
        return result
    }

    public func blocks(in content: String, baseURL: URL?, allowBareURLs: Bool = false) -> [ChapterContentBlock] {
        var blocks: [ChapterContentBlock] = []
        var cursor = content.startIndex
        for range in ChapterImageMarkup.ranges(in: content) {
            appendText(content[cursor..<range.lowerBound], in: content, baseURL: baseURL,
                       allowBareURLs: allowBareURLs, to: &blocks)
            if let source = imageSource(in: String(content[range])), let address = resolve(source, baseURL: baseURL) {
                blocks.append(.init(range: NSRange(range, in: content), content: .image(address)))
            }
            cursor = range.upperBound
        }
        appendText(content[cursor...], in: content, baseURL: baseURL, allowBareURLs: allowBareURLs, to: &blocks)
        return blocks
    }

    public func normalize(_ content: String, baseURL: URL, allowBareURLs: Bool) -> String {
        let blocks = blocks(in: content, baseURL: baseURL, allowBareURLs: allowBareURLs)
        guard blocks.contains(where: { if case .image = $0.content { return true }; return false }) else { return content }
        var result = content as NSString
        for block in blocks.reversed() {
            if case .image(let address) = block.content {
                result = result.replacingCharacters(in: block.range, with: Self.markup(for: address)) as NSString
            }
        }
        return result as String
    }

    func imageSource(in rawMarkup: String) -> String? {
        let markup = rawMarkup.replacingOccurrences(of: "=\\\"", with: "=\"")
            .replacingOccurrences(of: "\\\">", with: "\">")
        for name in ["data-src", "data-original", "data-echo", "data-url", "src", "data-srcset", "srcset"] {
            let pattern = #"(?is)(?:\s)"# + name + #"\s*=\s*(["'])(.*?)\1(?=\s+[\w:-]+(?:\s*=|\s|/?>)|\s*/?>)"#
            var value: String?
            if let expression = try? NSRegularExpression(pattern: pattern),
               let match = expression.firstMatch(in: markup, range: NSRange(markup.startIndex..., in: markup)),
               let range = Range(match.range(at: 2), in: markup) {
                // Attribute values must follow HTML5 attribute entity rules so query
                // parameters like &para=23 are never corrupted into ¶=23.
                value = try? Parser.unescapeEntities(String(markup[range]), true)
            } else if let element = try? SwiftSoup.parseBodyFragment(markup).select("img,mip-img").first() {
                value = try? element.attr(name)
            }
            if var value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if name.hasSuffix("srcset") {
                    value = String(value.split(separator: ",").first?.split(whereSeparator: { $0.isWhitespace }).first ?? "")
                }
                return value
            }
        }
        return nil
    }

    static func markup(for address: String) -> String {
        "<img src=\"" + address.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;") + "\">"
    }

    private func resolve(_ value: String, baseURL: URL?) -> String? {
        if value.lowercased().hasPrefix("\(ComicArchiveBook.entryURLScheme)://") {
            return value
        }
        let address = baseURL.map { LegadoURLBuilder.resolve(value, against: $0) } ?? value
        // Request options are interpreted by LegadoURLBuilder when loading.
        let scheme = address.prefix(while: { $0 != ":" }).lowercased()
        guard ["http", "https", "data", ComicArchiveBook.entryURLScheme].contains(scheme) else { return nil }
        if scheme == "data", !address.lowercased().hasPrefix("data:image/") { return nil }
        return address
    }

    private func appendText(_ substring: Substring, in content: String, baseURL: URL?, allowBareURLs: Bool,
                            to blocks: inout [ChapterContentBlock]) {
        var start = substring.startIndex
        while start < substring.endIndex {
            let end = substring[start...].firstIndex(of: "\n") ?? substring.endIndex
            let line = String(substring[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty {
                let range = NSRange(start..<end, in: content)
                // Only complete URL lines become images. Prose containing a
                // web address remains prose, even in a mixed image chapter.
                let urlPart = line.range(of: #",\s*(?=\{)"#, options: .regularExpression).map { String(line[..<$0.lowerBound]) } ?? line
                let imageExtension = URL(string: urlPart)?.pathExtension.lowercased()
                let looksLikeImage = imageExtension.map { ["png", "jpg", "jpeg", "webp", "gif", "avif", "bmp"].contains($0) } ?? false
                if !urlPart.contains(where: { $0.isWhitespace || $0 == "<" || $0 == ">" }), (allowBareURLs || looksLikeImage),
                   let address = resolve(line, baseURL: baseURL),
                   line.hasPrefix("http://") || line.hasPrefix("https://") || line.hasPrefix("//")
                    || line.hasPrefix("/") || line.hasPrefix("data:image/") || looksLikeImage
                    || (allowBareURLs && urlPart.contains("/")) {
                    blocks.append(.init(range: range, content: .image(address)))
                } else if let text = MetadataTextSanitizer().clean(line) {
                    blocks.append(.init(range: range, content: .text(text)))
                }
            }
            start = end < substring.endIndex ? substring.index(after: end) : end
        }
    }
}

public enum ChapterImageError: Error, LocalizedError {
    case unsupportedURL, unsupportedDecode, emptyImage
    case decodeFailed(String)
    public var errorDescription: String? {
        switch self {
        case .unsupportedURL: "图片地址不受支持"
        case .unsupportedDecode: "此书源的图片解码脚本暂不支持"
        case .emptyImage: "图片内容为空"
        case .decodeFailed(let detail): "图片解密失败：\(detail)"
        }
    }
}

public enum ImageDecodeService {
    public static func decode(
        data: Data,
        src: String,
        script rawScript: String,
        source: BookSource,
        book: Book? = nil,
        chapter: BookChapter? = nil
    ) async throws -> Data {
        let trimmed = rawScript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return data }

        var script = trimmed
        if script.lowercased().hasPrefix("@js:") {
            script = String(script.dropFirst(4))
        } else if script.lowercased().hasPrefix("<js>"), script.lowercased().hasSuffix("</js>") {
            script = String(script.dropFirst(4).dropLast(5))
        }

        let b64 = data.base64EncodedString()
        let srcLiteral = jsonString(src)
        let scriptLiteral = jsonString(script)
        let wrapped = """
        var src = \(srcLiteral);
        result = __legadoBase64DecodeBytes(String(result || ""));
        var __legadoDecodeOut = (function () {
          var __script = \(scriptLiteral);
          try {
            return eval(__script);
          } catch (e) {
            if (e instanceof SyntaxError && /\\breturn\\b/.test(__script)) {
              return (new Function("src", "result", __script))(src, result);
            }
            throw e;
          }
        })();
        (function (out) {
          if (out == null) return "";
          if (typeof out === "string") return out;
          if (Array.isArray(out) || (typeof ArrayBuffer !== "undefined" && ArrayBuffer.isView(out))) {
            return "b64:" + __legadoBase64EncodeBytes(Array.from(out));
          }
          return String(out);
        })(__legadoDecodeOut);
        """

        let evaluator = JavaScriptRuleEvaluator(
            maximumResultLength: max(32 * 1_024 * 1_024, b64.utf8.count * 2 + 65_536)
        )
        let evaluated = try await evaluator.evaluateAsync(
            script: wrapped,
            result: .string(b64),
            executionContext: .init(
                baseURL: src,
                source: source,
                book: book,
                chapter: chapter
            )
        )
        let output = evaluated.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !output.isEmpty else {
            throw ChapterImageError.decodeFailed("脚本返回空数据")
        }
        if output.hasPrefix("b64:") {
            let payload = String(output.dropFirst(4))
            if let decoded = Data(base64Encoded: payload, options: .ignoreUnknownCharacters), !decoded.isEmpty {
                return decoded
            }
        }
        if let (_, payload) = ChapterImageParser.decodeDataURI(output), !payload.isEmpty {
            return payload
        }
        if let hex = decodeHex(output), !hex.isEmpty {
            return hex
        }
        if let decoded = Data(base64Encoded: output, options: .ignoreUnknownCharacters), !decoded.isEmpty {
            return decoded
        }
        throw ChapterImageError.decodeFailed("无法将脚本返回值解析为图片字节")
    }

    private static func jsonString(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let text = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return text
    }

    private static func decodeHex(_ raw: String) -> Data? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count >= 8, s.count.isMultiple(of: 2),
              s.allSatisfy({ $0.isHexDigit }) else { return nil }
        var bytes = Data()
        bytes.reserveCapacity(s.count / 2)
        var idx = s.startIndex
        while idx < s.endIndex {
            let next = s.index(idx, offsetBy: 2)
            guard let byte = UInt8(s[idx..<next], radix: 16) else { return nil }
            bytes.append(byte)
            idx = next
        }
        return bytes
    }
}

public struct ChapterImageLoader: Sendable {
    private let transport: any HTTPTransport
    private let policy: SourceNetworkPolicy

    public init(transport: any HTTPTransport = URLSessionHTTPTransport.shared, policy: SourceNetworkPolicy = .shared) {
        self.transport = transport
        self.policy = policy
    }

    public func load(_ address: String, source: BookSource, book: Book, chapter: BookChapter) async throws -> Data {
        if let entryPath = ComicArchiveBook.decodeEntryPath(from: address),
           let archiveURL = URL(string: book.bookUrl), archiveURL.isFileURL {
            let data = try ComicArchiveBook(url: archiveURL).loadImageData(entryPath: entryPath)
            guard !data.isEmpty else { throw ChapterImageError.emptyImage }
            return data
        }
        let rawData: Data
        let resolvedSrc: String
        if let (_, payload) = ChapterImageParser.decodeDataURI(address) {
            guard !payload.isEmpty else { throw ChapterImageError.emptyImage }
            rawData = payload
            resolvedSrc = address
        } else {
            let request = try await prepareRequest(address, source: source, book: book, chapter: chapter)
            let response = try await policy.execute(request, source: source, transport: transport, timeout: 30)
            guard !response.data.isEmpty else { throw ChapterImageError.emptyImage }
            rawData = response.data
            resolvedSrc = response.finalURL.absoluteString
        }
        if let decodeScript = source.ruleContent?.imageDecode?.trimmingCharacters(in: .whitespacesAndNewlines),
           !decodeScript.isEmpty {
            return try await ImageDecodeService.decode(
                data: rawData,
                src: resolvedSrc,
                script: decodeScript,
                source: source,
                book: book,
                chapter: chapter
            )
        }
        return rawData
    }

    public func loadCover(_ address: String, source: BookSource, book: Book? = nil) async throws -> Data {
        let rawData: Data
        let resolvedSrc: String
        if let (_, payload) = ChapterImageParser.decodeDataURI(address) {
            guard !payload.isEmpty else { throw ChapterImageError.emptyImage }
            rawData = payload
            resolvedSrc = address
        } else {
            let headers = (try? BookSourceHeaderResolver().resolve(source)) ?? [:]
            var prepared = try await RuleExecutionWorker.run {
                try LegadoURLBuilder().prepare(
                    address,
                    context: .init(source: source, book: book),
                    baseURL: URL(string: source.bookSourceUrl),
                    defaultHeaders: headers
                )
            }
            prepared.responseType = nil
            prepared.bodyJavaScript = nil
            guard ["http", "https", "data"].contains(prepared.url.scheme?.lowercased() ?? "") else {
                throw ChapterImageError.unsupportedURL
            }
            let response = try await policy.execute(prepared, source: source, transport: transport, timeout: 20)
            guard !response.data.isEmpty else { throw ChapterImageError.emptyImage }
            rawData = response.data
            resolvedSrc = response.finalURL.absoluteString
        }
        if let decodeScript = source.coverDecodeJs?.trimmingCharacters(in: .whitespacesAndNewlines),
           !decodeScript.isEmpty {
            return try await ImageDecodeService.decode(
                data: rawData,
                src: resolvedSrc,
                script: decodeScript,
                source: source,
                book: book
            )
        }
        return rawData
    }

    private func prepareRequest(_ address: String, source: BookSource, book: Book, chapter: BookChapter) async throws -> PreparedRequest {
        var request = try await RuleExecutionWorker.run {
            let headers = try BookSourceHeaderResolver().resolve(source)
            var variables = (book.variable.flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) }) ?? [:]
            variables.merge((chapter.variable.flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) }) ?? [:]) { _, value in value }
            var request = try LegadoURLBuilder().prepare(address,
                context: .init(variables: variables, source: source, book: book, chapter: chapter),
                baseURL: URL(string: chapter.baseUrl.isEmpty ? chapter.url : chapter.baseUrl), defaultHeaders: headers)
            // Rule-engine binary responses are normally converted to hex text.
            // The native image decoder needs the original response bytes.
            request.responseType = nil
            request.bodyJavaScript = nil
            return request
        }
        guard ["http", "https", "data"].contains(request.url.scheme?.lowercased() ?? "") else {
            throw ChapterImageError.unsupportedURL
        }
        // The source or per-image options can override the chapter Referer.
        if request.headers.keys.allSatisfy({ $0.caseInsensitiveCompare("Referer") != .orderedSame }),
           let chapterURL = URL(string: chapter.url), ["http", "https"].contains(chapterURL.scheme?.lowercased() ?? "") {
            request.headers["Referer"] = chapterURL.absoluteString
        }
        return request
    }
}
