import Foundation

public struct ResolvedAudioStream: Equatable, Sendable {
    public let url: URL
    public let headers: [String: String]
    public let title: String

    public init(url: URL, headers: [String: String], title: String) {
        self.url = url
        self.headers = headers
        self.title = title
    }
}

public enum AudioBookError: Error, LocalizedError, Equatable {
    case missingSource
    case emptyAudioURL
    case invalidAudioURL(String)

    public var errorDescription: String? {
        switch self {
        case .missingSource: "未找到对应的听书书源"
        case .emptyAudioURL: "未能解析出有效的音频播放地址"
        case .invalidAudioURL(let raw): "音频地址无效：\(raw)"
        }
    }
}

public struct AudioBookService: Sendable {
    private let networkBookService: NetworkBookService
    private let urlBuilder: LegadoURLBuilder
    private let networkPolicy: SourceNetworkPolicy

    public init(
        networkBookService: NetworkBookService = .init(),
        urlBuilder: LegadoURLBuilder = .init(),
        networkPolicy: SourceNetworkPolicy = .shared
    ) {
        self.networkBookService = networkBookService
        self.urlBuilder = urlBuilder
        self.networkPolicy = networkPolicy
    }

    public func resolveStream(
        book: Book,
        chapter: BookChapter,
        source: BookSource
    ) async throws -> ResolvedAudioStream {
        let rawAudioAddress: String
        let hasContentRule = !(source.ruleContent?.content?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if hasContentRule {
            let report = await networkBookService.loadContent(
                book: book,
                chapter: chapter,
                source: source,
                maxPages: 1
            )
            let candidate = Self.extractURLCandidate(from: report.content)
            if !candidate.isEmpty {
                rawAudioAddress = candidate
            } else if let errorDiag = report.diagnostics.first(where: { $0.severity == .error }) {
                throw AudioBookError.invalidAudioURL(errorDiag.message)
            } else {
                throw AudioBookError.emptyAudioURL
            }
        } else {
            let trimmed = chapter.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw AudioBookError.emptyAudioURL }
            rawAudioAddress = trimmed
        }

        let baseURL = URL(string: chapter.baseUrl.isEmpty ? source.bookSourceUrl : chapter.baseUrl)
        let defaultHeaders = (try? BookSourceHeaderResolver().resolve(source)) ?? [:]
        var variables = decodeVariables(book.variable)
        variables.merge(decodeVariables(chapter.variable)) { _, local in local }
        let mergedVariables = variables

        let prepared = try await RuleExecutionWorker.run {
            try urlBuilder.prepare(
                rawAudioAddress,
                context: .init(variables: mergedVariables, source: source, book: book, chapter: chapter),
                baseURL: baseURL,
                defaultHeaders: defaultHeaders
            )
        }
        guard let scheme = prepared.url.scheme?.lowercased(),
              ["http", "https", "file"].contains(scheme) else {
            throw AudioBookError.invalidAudioURL(prepared.url.absoluteString)
        }

        var headers = prepared.headers
        if source.enabledCookieJar == true,
           headers.keys.allSatisfy({ $0.caseInsensitiveCompare("Cookie") != .orderedSame }) {
            let cookie = await networkPolicy.cookieHeader(sourceID: source.id, url: prepared.url)
            if !cookie.isEmpty {
                headers["Cookie"] = cookie
            }
        }
        if headers.keys.allSatisfy({ $0.caseInsensitiveCompare("Referer") != .orderedSame }),
           let chapterURL = URL(string: chapter.url),
           ["http", "https"].contains(chapterURL.scheme?.lowercased() ?? "") {
            headers["Referer"] = chapterURL.absoluteString
        }

        return ResolvedAudioStream(url: prepared.url, headers: headers, title: chapter.title)
    }

    public static func extractURLCandidate(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lines = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let direct = lines.first(where: { line in
            let lower = line.lowercased()
            return lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("//")
        }) {
            return direct
        }
        // Check for <audio src="..."> or <source src="...">
        if let regex = try? NSRegularExpression(pattern: #"(?is)<(?:audio|source)\b[^>]*?\bsrc\s*=\s*["']([^"']+)["']"#),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let range = Range(match.range(at: 1), in: trimmed) {
            return String(trimmed[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return lines.first ?? ""
    }

    private func decodeVariables(_ raw: String?) -> [String: String] {
        guard let raw, let data = raw.data(using: .utf8),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return dict
    }
}
