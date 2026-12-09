import Foundation

public struct BookContentSearchMatch: Identifiable, Equatable, Sendable {
    public let chapterIndex: Int
    public let chapterTitle: String
    public let position: Int
    public let snippet: String

    public var id: String { "\(chapterIndex):\(position)" }

    public init(chapterIndex: Int, chapterTitle: String, position: Int, snippet: String) {
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.position = position
        self.snippet = snippet
    }
}

public struct BookContentSearchReport: Equatable, Sendable {
    public let matches: [BookContentSearchMatch]
    public let searchedChapters: Int
    public let totalChapters: Int
    public let truncated: Bool

    public init(matches: [BookContentSearchMatch], searchedChapters: Int, totalChapters: Int, truncated: Bool) {
        self.matches = matches
        self.searchedChapters = searchedChapters
        self.totalChapters = totalChapters
        self.truncated = truncated
    }
}

public struct BookContentSearchService: Sendable {
    private let chapterCache: ChapterContentCache
    private let localService: LocalBookService

    public init(
        chapterCache: ChapterContentCache = .live(),
        localService: LocalBookService = .live()
    ) {
        self.chapterCache = chapterCache
        self.localService = localService
    }

    public func search(
        query rawQuery: String,
        book: Book,
        chapters: [BookChapter],
        source: BookSource?,
        rules: [ReplaceRule] = [],
        chineseConvertMode: ChineseConvertMode = .off,
        currentChapterIndex: Int? = nil,
        currentChapterContent: String? = nil,
        maxMatches: Int = 500
    ) async -> BookContentSearchReport {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !chapters.isEmpty else {
            return BookContentSearchReport(matches: [], searchedChapters: 0, totalChapters: chapters.count, truncated: false)
        }

        let sanitizer = ContentSanitizer()
        let activeRules = (book.readConfig?.useReplaceRule ?? true) ? rules : []
        var matches: [BookContentSearchMatch] = []
        var searched = 0
        var truncated = false

        for chapter in chapters {
            if Task.isCancelled { break }
            if chapter.isVolume { continue }

            let text: String?
            let chapterTitle: String
            if let currentChapterIndex, chapter.index == currentChapterIndex, let currentChapterContent {
                text = currentChapterContent
                chapterTitle = chapter.title
            } else if source != nil {
                if let cached = try? await chapterCache.load(bookURL: book.bookUrl, chapterURL: chapter.url) {
                    let combined = cached.supplementalContent.map { $0.isEmpty ? cached.content : cached.content + "\n" + $0 } ?? cached.content
                    let processed = sanitizer.process(
                        book: book,
                        chapter: chapter,
                        content: combined,
                        rules: activeRules,
                        chineseConvertMode: chineseConvertMode
                    )
                    text = processed.content
                    chapterTitle = processed.title
                } else {
                    text = nil
                    chapterTitle = chapter.title
                }
            } else {
                if let loaded = try? localService.loadContent(book: book, chapter: chapter) {
                    let processed = sanitizer.process(
                        book: book,
                        chapter: chapter,
                        content: loaded.content,
                        rules: activeRules,
                        chineseConvertMode: chineseConvertMode
                    )
                    text = processed.content
                    chapterTitle = processed.title
                } else {
                    text = nil
                    chapterTitle = chapter.title
                }
            }

            guard let content = text, !content.isEmpty else { continue }
            searched += 1

            var searchStart = content.startIndex
            while searchStart < content.endIndex,
                  let range = content.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: searchStart..<content.endIndex) {
                let utf16Pos = content.utf16.distance(from: content.utf16.startIndex, to: range.lowerBound.samePosition(in: content.utf16) ?? content.utf16.startIndex)
                let snippet = Self.makeSnippet(in: content, match: range)
                matches.append(BookContentSearchMatch(
                    chapterIndex: chapter.index,
                    chapterTitle: chapterTitle,
                    position: utf16Pos,
                    snippet: snippet
                ))
                if matches.count >= maxMatches {
                    truncated = true
                    break
                }
                searchStart = range.upperBound
            }
            if truncated { break }
        }

        return BookContentSearchReport(
            matches: matches,
            searchedChapters: searched,
            totalChapters: chapters.filter { !$0.isVolume }.count,
            truncated: truncated
        )
    }

    private static func makeSnippet(in content: String, match: Range<String.Index>, contextRadius: Int = 36) -> String {
        let lower = content.index(match.lowerBound, offsetBy: -contextRadius, limitedBy: content.startIndex) ?? content.startIndex
        let upper = content.index(match.upperBound, offsetBy: contextRadius, limitedBy: content.endIndex) ?? content.endIndex
        let raw = String(content[lower..<upper])
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = lower > content.startIndex ? "…" : ""
        let suffix = upper < content.endIndex ? "…" : ""
        return "\(prefix)\(raw)\(suffix)"
    }
}
