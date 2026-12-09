import Foundation
import Testing
@testable import LegadoCore

struct Phase2FeaturesTests {
    @Test func chineseConverterTransformsTextAndPreservesImageMarkup() throws {
        let traditional = "閱讀讓人成長，書籍是人類進步的階梯。"
        let simplified = ChineseConverter.toSimplified(traditional)
        #expect(simplified.contains("阅读"))
        #expect(simplified.contains("书籍"))
        #expect(simplified.contains("阶梯"))

        let backToTraditional = ChineseConverter.toTraditional("阅读让人成长")
        #expect(backToTraditional.contains("閱讀"))

        let book = Book(bookUrl: "https://book.test/tc", name: "測試", author: "作者", origin: "https://src.test")
        let chapter = BookChapter(url: "https://book.test/tc/1", title: "第一章 閱讀開始", bookUrl: book.bookUrl, index: 0)
        let body = "這是繁體內容。\n<img src=\"https://img.test/繁體路徑.png\">\n繼續閱讀。"
        let report = ContentSanitizer().process(
            book: book,
            chapter: chapter,
            content: body,
            rules: [],
            chineseConvertMode: .traditionalToSimplified
        )
        #expect(report.title.contains("阅读开始"))
        #expect(report.content.contains("这是繁体内容"))
        #expect(report.content.contains("<img src=\"https://img.test/繁體路徑.png\">"))

        let context = RuleExecutionContext()
        let jsSimplified = try JavaScriptRuleEvaluator().evaluate(
            script: "java.t2s('閱讀書籍')",
            result: .string(""),
            executionContext: context
        ).value.stringValue ?? ""
        #expect(jsSimplified.contains("阅读"))
        let jsTraditional = try JavaScriptRuleEvaluator().evaluate(
            script: "java.s2t('阅读')",
            result: .string(""),
            executionContext: context
        ).value.stringValue ?? ""
        #expect(jsTraditional.contains("閱讀"))
    }

    @Test func dictRuleServicePersistenceBackupAndLookupWorkEndToEnd() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let db = try LegadoDatabase(url: tempDir.appendingPathComponent("dict.sqlite3"))
        let defaults = try await db.loadDictRules(initialDefaults: DictRule.builtInDefaults)
        #expect(defaults.count == DictRule.builtInDefaults.count)

        let customRule = DictRule(
            name: "测试词典",
            urlRule: "https://dict.test/search?q={{key}}",
            showRule: ".definition@text",
            enabled: true,
            sortNumber: 99
        )
        let merged = DictRuleImporter().merge([customRule], into: defaults)
        try await db.replaceDictRules(merged)
        #expect(try await db.loadDictRules().contains(where: { $0.name == "测试词典" }))

        let transport = MockDictTransport(html: "<html><body><div class='definition'>明月：皎洁的月亮。</div></body></html>")
        let service = DictRuleService(transport: transport)
        let result = try await service.lookup(word: "明月", rule: customRule)
        #expect(result.word == "明月")
        #expect(result.plainText.contains("皎洁的月亮"))

        let backupService = BackupService(database: db, replaceRuleRepository: InMemoryReplaceRuleRepository())
        let (zipData, backupReport) = try await backupService.createBackupArchive()
        #expect(backupReport.dictRules == merged.count)

        let db2 = try LegadoDatabase(url: tempDir.appendingPathComponent("dict2.sqlite3"))
        let restoreService = BackupService(database: db2, replaceRuleRepository: InMemoryReplaceRuleRepository())
        let restoreReport = try await restoreService.restoreBackupArchive(zipData)
        #expect(restoreReport.dictRules == merged.count)
        #expect(try await db2.loadDictRules().contains(where: { $0.name == "测试词典" }))
    }

    @Test func fullBookContentSearchFindsMatchesAcrossCachedNetworkChapters() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let cache = ChapterContentCache(directory: tempDir)
        let source = BookSource(bookSourceUrl: "https://src.test", bookSourceName: "测试书源")
        let book = Book(bookUrl: "https://book.test/1", name: "测试书", author: "作者", origin: source.bookSourceUrl)
        let chapters = [
            BookChapter(url: "https://book.test/1/c1", title: "第一章 初遇", bookUrl: book.bookUrl, index: 0),
            BookChapter(url: "https://book.test/1/c2", title: "第二章 旅途", bookUrl: book.bookUrl, index: 1),
            BookChapter(url: "https://book.test/1/c3", title: "第三章 未缓存", bookUrl: book.bookUrl, index: 2)
        ]

        try await cache.save(CachedChapterContent(bookURL: book.bookUrl, chapterURL: chapters[0].url, title: chapters[0].title, content: "星光落在青石板上，少年举起青铜剑。"))
        try await cache.save(CachedChapterContent(bookURL: book.bookUrl, chapterURL: chapters[1].url, title: chapters[1].title, content: "长夜将至，星光再次照亮前路。"))

        let service = BookContentSearchService(chapterCache: cache)
        let report = await service.search(
            query: "星光",
            book: book,
            chapters: chapters,
            source: source
        )
        #expect(report.searchedChapters == 2)
        #expect(report.totalChapters == 3)
        #expect(report.matches.count == 2)
        #expect(report.matches[0].chapterIndex == 0)
        #expect(report.matches[0].snippet.contains("青石板"))
        #expect(report.matches[1].chapterIndex == 1)
        #expect(report.matches[1].snippet.contains("照亮前路"))
    }

    @Test func epubExporterProducesValidEPUBReadableByEPUBBook() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let cache = ChapterContentCache(directory: tempDir.appendingPathComponent("cache", isDirectory: true))
        let exporter = BookFileExporter(directory: tempDir.appendingPathComponent("exports", isDirectory: true), cache: cache)
        let source = BookSource(bookSourceUrl: "https://src.test", bookSourceName: "测试书源")
        let book = Book(bookUrl: "https://book.test/epub", name: "沧海录", author: "南风", origin: source.bookSourceUrl)
        let chapters = [
            BookChapter(url: "https://book.test/epub/1", title: "第一章 启程", bookUrl: book.bookUrl, index: 0),
            BookChapter(url: "https://book.test/epub/2", title: "第二章 归来", bookUrl: book.bookUrl, index: 1)
        ]

        try await cache.save(CachedChapterContent(bookURL: book.bookUrl, chapterURL: chapters[0].url, title: chapters[0].title, content: "风起于青萍之末。\n浪成于微澜之间。"))
        try await cache.save(CachedChapterContent(bookURL: book.bookUrl, chapterURL: chapters[1].url, title: chapters[1].title, content: "山高水长 & 星河万里。"))

        let exported = try await exporter.exportEPUB(book, chapters: chapters)
        #expect(exported.url.pathExtension == "epub")
        #expect(exported.cachedChapters == 2)
        #expect(exported.totalChapters == 2)
        #expect(!exported.isPartial)

        let localService = LocalBookService()
        let imported = try localService.openFile(at: exported.url)
        #expect(imported.book.name == "沧海录")
        #expect(imported.book.author == "南风")
        #expect(imported.chapters.count == 2)
        #expect(imported.chapters[0].title == "第一章 启程")
        let ch1Text = try localService.loadContent(book: imported.book, chapter: imported.chapters[0]).content
        #expect(ch1Text.contains("风起于青萍之末"))
        let ch2Text = try localService.loadContent(book: imported.book, chapter: imported.chapters[1]).content
        #expect(ch2Text.contains("山高水长 & 星河万里"))
    }
}

private struct MockDictTransport: HTTPTransport {
    let html: String
    func data(for request: URLRequest) async throws -> HTTPResponse {
        HTTPResponse(data: Data(html.utf8), statusCode: 200, headers: ["Content-Type": "text/html; charset=utf-8"], finalURL: request.url!)
    }
}
