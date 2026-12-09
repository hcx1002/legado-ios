import Foundation

public struct BookSourceCheckOptions: Sendable, Equatable {
    public var keyword: String
    public var timeoutSeconds: TimeInterval
    public var checkSearch: Bool
    public var checkExplore: Bool
    public var checkInfo: Bool
    public var checkToc: Bool
    public var checkContent: Bool
    public var maxConcurrent: Int

    public init(
        keyword: String = "我的",
        timeoutSeconds: TimeInterval = 30,
        checkSearch: Bool = true,
        checkExplore: Bool = false,
        checkInfo: Bool = true,
        checkToc: Bool = true,
        checkContent: Bool = true,
        maxConcurrent: Int = 8
    ) {
        self.keyword = keyword
        self.timeoutSeconds = timeoutSeconds
        self.checkSearch = checkSearch
        self.checkExplore = checkExplore
        self.checkInfo = checkInfo
        self.checkToc = checkToc
        self.checkContent = checkContent
        self.maxConcurrent = max(1, maxConcurrent)
    }
}

public struct BookSourceCheckResult: Sendable, Equatable {
    public let sourceID: String
    public let passed: Bool
    public let respondTimeMs: Int64
    public let invalidGroups: [String]
    public let summary: String
    public let updatedSource: BookSource

    public init(
        sourceID: String,
        passed: Bool,
        respondTimeMs: Int64,
        invalidGroups: [String],
        summary: String,
        updatedSource: BookSource
    ) {
        self.sourceID = sourceID
        self.passed = passed
        self.respondTimeMs = respondTimeMs
        self.invalidGroups = invalidGroups
        self.summary = summary
        self.updatedSource = updatedSource
    }
}

/// Multi-stage book source validator modeled after Android `CheckSourceService.kt`.
/// Validates search (honoring per-source `ruleSearch.checkKeyWord`), explore, book info,
/// TOC, and chapter content, updates `respondTime`, and tags invalid groups cleanly.
public struct BookSourceCheckService: Sendable {
    public static let invalidGroupTags: [String] = [
        "校验超时",
        "网站失效",
        "js失效",
        "搜索失效",
        "搜索目录失效",
        "搜索正文失效",
        "发现失效",
        "发现目录失效",
        "发现正文失效",
        "搜索链接规则为空",
        "发现规则为空"
    ]

    private let searchService: BookSearchService
    private let exploreService: BookExploreService
    private let bookService: NetworkBookService

    public init(
        searchService: BookSearchService = .init(),
        exploreService: BookExploreService = .init(),
        bookService: NetworkBookService = .init()
    ) {
        self.searchService = searchService
        self.exploreService = exploreService
        self.bookService = bookService
    }

    public func checkAll(
        sources: [BookSource],
        options: BookSourceCheckOptions = .init()
    ) -> AsyncStream<BookSourceCheckResult> {
        AsyncStream { continuation in
            let runner = Task {
                let limit = max(1, options.maxConcurrent)
                await withTaskGroup(of: BookSourceCheckResult.self) { group in
                    var nextIndex = 0
                    while nextIndex < min(limit, sources.count) {
                        let source = sources[nextIndex]
                        nextIndex += 1
                        group.addTask {
                            await self.checkSource(source, options: options)
                        }
                    }
                    while let result = await group.next() {
                        continuation.yield(result)
                        if Task.isCancelled {
                            group.cancelAll()
                            break
                        }
                        if nextIndex < sources.count {
                            let source = sources[nextIndex]
                            nextIndex += 1
                            group.addTask {
                                await self.checkSource(source, options: options)
                            }
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in runner.cancel() }
        }
    }

    public func checkSource(
        _ original: BookSource,
        options: BookSourceCheckOptions = .init()
    ) async -> BookSourceCheckResult {
        let startedAt = Date()
        let timeoutNs = UInt64(max(options.timeoutSeconds, 3) * 1_000_000_000)

        let outcome: (invalidTags: [String], detail: String) = await withTaskGroup(
            of: (invalidTags: [String], detail: String)?.self
        ) { group in
            group.addTask {
                await self.runStages(for: original, options: options)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: timeoutNs)
                return (["校验超时"], "校验超时（>\(Int(options.timeoutSeconds))秒）")
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? (["校验超时"], "校验已取消")
        }

        let elapsedMs = max(1, Int64(Date().timeIntervalSince(startedAt) * 1000))
        var updated = original
        updated.respondTime = elapsedMs
        updated.bookSourceGroup = Self.applyingInvalidTags(outcome.invalidTags, to: original.bookSourceGroup)

        let passed = outcome.invalidTags.isEmpty
        let summary = passed
            ? "通过 · \(elapsedMs)ms\(outcome.detail.isEmpty ? "" : " · \(outcome.detail)")"
            : "\(outcome.invalidTags.joined(separator: "/")) · \(outcome.detail)"

        return BookSourceCheckResult(
            sourceID: original.id,
            passed: passed,
            respondTimeMs: elapsedMs,
            invalidGroups: outcome.invalidTags,
            summary: summary,
            updatedSource: updated
        )
    }

    private func runStages(
        for source: BookSource,
        options: BookSourceCheckOptions
    ) async -> (invalidTags: [String], detail: String) {
        var tags: [String] = []
        var notes: [String] = []
        var working = source
        working.enabled = true

        if options.checkSearch {
            let effectiveKeyword = Self.resolvedCheckKeyword(for: working, fallback: options.keyword)
            let hasSearchURL = !(working.searchUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            if !hasSearchURL {
                tags.append("搜索链接规则为空")
                notes.append("无搜索规则")
            } else {
                let outcome = await searchService.search(keyword: effectiveKeyword, page: 1, source: working)
                if outcome.books.isEmpty {
                    let diagMsg = outcome.diagnostics.first(where: { $0.severity == .error })?.message ?? "无搜索结果"
                    tags.append(Self.classifyErrorTag(diagnostics: outcome.diagnostics, fallback: "搜索失效"))
                    notes.append("搜索(\(effectiveKeyword))：\(diagMsg)")
                } else {
                    notes.append("搜索 \(outcome.books.count) 本")
                    let sample = outcome.books[0]
                    let chainResult = await checkBookChain(
                        searchBook: sample,
                        source: working,
                        prefix: "搜索",
                        options: options
                    )
                    tags.append(contentsOf: chainResult.tags)
                    if !chainResult.note.isEmpty { notes.append(chainResult.note) }
                }
            }
        }

        if options.checkExplore,
           !(working.exploreUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            let kindsReport = await exploreService.kinds(for: working)
            if let firstKind = kindsReport.kinds.first(where: { $0.navigableURL != nil }) {
                let exploreOutcome = await exploreService.explore(source: working, kind: firstKind, page: 1)
                if exploreOutcome.books.isEmpty {
                    let diagMsg = exploreOutcome.diagnostics.first(where: { $0.severity == .error })?.message ?? "发现无结果"
                    tags.append(Self.classifyErrorTag(diagnostics: exploreOutcome.diagnostics, fallback: "发现失效"))
                    notes.append("发现：\(diagMsg)")
                } else {
                    notes.append("发现 \(exploreOutcome.books.count) 本")
                    if !options.checkSearch || tags.contains("搜索失效") {
                        let chainResult = await checkBookChain(
                            searchBook: exploreOutcome.books[0],
                            source: working,
                            prefix: "发现",
                            options: options
                        )
                        tags.append(contentsOf: chainResult.tags)
                        if !chainResult.note.isEmpty { notes.append(chainResult.note) }
                    }
                }
            } else {
                tags.append("发现规则为空")
                notes.append("无有效发现分类")
            }
        }

        var uniqueTags: [String] = []
        for tag in tags where !uniqueTags.contains(tag) {
            uniqueTags.append(tag)
        }
        return (uniqueTags, notes.joined(separator: "；"))
    }

    private func checkBookChain(
        searchBook: SearchBook,
        source: BookSource,
        prefix: String,
        options: BookSourceCheckOptions
    ) async -> (tags: [String], note: String) {
        guard options.checkInfo || options.checkToc || options.checkContent else {
            return ([], "")
        }

        var book: Book
        if options.checkInfo {
            let detail = await bookService.loadDetail(searchBook: searchBook, source: source)
            book = detail.book
        } else {
            book = Book(
                bookUrl: searchBook.bookURL,
                name: searchBook.name,
                author: searchBook.author,
                origin: source.bookSourceUrl
            )
            book.originName = source.bookSourceName
            book.tocUrl = searchBook.bookURL
        }

        guard options.checkToc || options.checkContent else {
            return ([], "详情正常")
        }

        let tocReport = await bookService.loadChapters(book: book, source: source)
        let readableChapters = tocReport.chapters.filter { !$0.isVolume }
        guard let firstChapter = readableChapters.first else {
            let msg = tocReport.diagnostics.first(where: { $0.severity == .error })?.message ?? "目录为空"
            return ([Self.classifyErrorTag(diagnostics: tocReport.diagnostics, fallback: "\(prefix)目录失效")], "目录：\(msg)")
        }

        guard options.checkContent else {
            return ([], "目录 \(readableChapters.count) 章")
        }

        // Audio sources with empty ruleContent.content use direct chapter audio URLs.
        if source.bookSourceType == 1,
           (source.ruleContent?.content?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            return ([], "目录 \(readableChapters.count) 集")
        }

        let nextURL = readableChapters.count > 1 ? readableChapters[1].url : nil
        let contentReport = await bookService.loadContent(
            book: book,
            chapter: firstChapter,
            source: source,
            nextChapterURL: nextURL,
            maxPages: 1
        )
        let cleaned = contentReport.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            let msg = contentReport.diagnostics.first(where: { $0.severity == .error })?.message ?? "正文为空"
            return ([Self.classifyErrorTag(diagnostics: contentReport.diagnostics, fallback: "\(prefix)正文失效")], "正文：\(msg)")
        }
        return ([], "目录 \(readableChapters.count) 章 · 正文正常")
    }

    public static func resolvedCheckKeyword(for source: BookSource, fallback: String) -> String {
        if let custom = source.ruleSearch?.checkKeyWord?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        return fallback.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func applyingInvalidTags(_ newTags: [String], to existingGroup: String?) -> String? {
        let invalidSet = Set(invalidGroupTags)
        var groups = (existingGroup ?? "")
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == ";" || $0 == "；" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !invalidSet.contains($0) }

        for tag in newTags where !groups.contains(tag) {
            groups.append(tag)
        }
        return groups.isEmpty ? nil : groups.joined(separator: ",")
    }

    private static func classifyErrorTag(diagnostics: [RuleDiagnostic], fallback: String) -> String {
        for diag in diagnostics where diag.severity == .error {
            let code = diag.code.lowercased()
            let msg = diag.message.lowercased()
            if code.contains("js") || msg.contains("javascript") || msg.contains("referenceerror") || msg.contains("syntaxerror") {
                return "js失效"
            }
            if msg.contains("timed out") || msg.contains("超时") {
                return "校验超时"
            }
        }
        return fallback
    }
}
