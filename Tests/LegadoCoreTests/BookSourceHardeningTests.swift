import Foundation
import Testing
@testable import LegadoCore

private actor MockHardeningTransport: HTTPTransport {
    private var responses: [String: [HTTPResponse]]
    private(set) var recordedRequests: [URLRequest] = []

    init(responses: [String: [HTTPResponse]]) {
        self.responses = responses
    }

    func data(for request: URLRequest) async throws -> HTTPResponse {
        recordedRequests.append(request)
        let key = request.url?.path ?? ""
        if var queue = responses[key], !queue.isEmpty {
            let next = queue.removeFirst()
            if !queue.isEmpty { responses[key] = queue }
            return next
        }
        return HTTPResponse(data: Data(), statusCode: 404, headers: [:], finalURL: request.url ?? URL(string: "https://mock.invalid")!)
    }

    func requests() -> [URLRequest] { recordedRequests }
}

@Suite(.serialized)
struct BookSourceHardeningTests {
    // MARK: - 1. Persistent Cookies across SourceNetworkPolicy restarts

    @Test func persistentCookieSurvivesPolicyReinstantiation() async throws {
        let store = LegadoCookieStore()
        let url = URL(string: "https://persist-\(UUID().uuidString.prefix(8)).example.com/books")!
        defer { store.removeCookies(for: url.absoluteString) }

        let policy1 = SourceNetworkPolicy(persistentCookieStore: store)
        await policy1.setCookieHeader("sid=persisted_12345", sourceID: "https://persist.example.com", url: url)

        // Simulate app restart with a fresh SourceNetworkPolicy sharing the same persistent store
        let policy2 = SourceNetworkPolicy(persistentCookieStore: store)
        let restored = await policy2.cookieHeader(sourceID: "https://persist.example.com", url: url)
        #expect(restored.contains("sid=persisted_12345"))

        var source = BookSource(bookSourceUrl: "https://persist.example.com", bookSourceName: "登录持久化源")
        source.enabledCookieJar = true
        let transport = MockHardeningTransport(responses: [
            "/books": [HTTPResponse(data: Data("ok".utf8), statusCode: 200, headers: [:], finalURL: url)]
        ])
        let prepared = try LegadoURLBuilder().prepare(url.absoluteString)
        _ = try await policy2.execute(prepared, source: source, transport: transport, timeout: 5)
        let sentCookie = await transport.requests().first?.value(forHTTPHeaderField: "Cookie") ?? ""
        #expect(sentCookie.contains("sid=persisted_12345"))
    }

    // MARK: - 2. `loginCheckJs` runs on normal SourceNetworkPolicy requests and triggers retry

    @Test func loginCheckJsTriggersRetryWithRefreshedBodyOrSession() async throws {
        let url = URL(string: "https://authcheck.example.com/chapter")!
        let transport = MockHardeningTransport(responses: [
            "/chapter": [
                HTTPResponse(data: Data("NEED_LOGIN".utf8), statusCode: 200, headers: [:], finalURL: url),
                HTTPResponse(data: Data("UNLOCKED_CONTENT".utf8), statusCode: 200, headers: [:], finalURL: url)
            ]
        ])
        var source = BookSource(bookSourceUrl: "https://authcheck.example.com", bookSourceName: "登录校验源")
        source.loginCheckJs = """
        if (result.body.indexOf('NEED_LOGIN') >= 0) {
            java.put('retried', '1');
            java.initUrl();
        }
        result;
        """
        let policy = SourceNetworkPolicy()
        let prepared = try LegadoURLBuilder().prepare(url.absoluteString)
        let finalResponse = try await policy.execute(prepared, source: source, transport: transport, timeout: 5)

        #expect(finalResponse.decodedText == "UNLOCKED_CONTENT")
        #expect(await transport.requests().count == 2)
    }

    // MARK: - 3. `ruleContent.imageDecode` & `coverDecodeJs`

    @Test func imageDecodeAndCoverDecodeJsDecryptBinaryPayloads() async throws {
        let originalPNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x42, 0x43])
        let xorKey: UInt8 = 0x5A
        let encrypted = Data(originalPNG.map { $0 ^ xorKey })

        let imgURL = URL(string: "https://img.example.com/p1.enc")!
        let coverURL = URL(string: "https://img.example.com/cover.enc")!
        let transport = MockHardeningTransport(responses: [
            "/p1.enc": [HTTPResponse(data: encrypted, statusCode: 200, headers: [:], finalURL: imgURL)],
            "/cover.enc": [HTTPResponse(data: encrypted, statusCode: 200, headers: [:], finalURL: coverURL)]
        ])

        var source = BookSource(bookSourceUrl: "https://img.example.com", bookSourceName: "加密图源")
        let xorScript = "result.map(function(b) { return b ^ 90; })"
        var contentRule = ContentRule()
        contentRule.imageDecode = xorScript
        source.ruleContent = contentRule
        source.coverDecodeJs = xorScript

        let book = Book(bookUrl: "https://img.example.com/b/1", name: "加密漫画", author: "作者", origin: source.bookSourceUrl)
        let chapter = BookChapter(url: "https://img.example.com/b/1/c/1", title: "第一话", bookUrl: book.bookUrl, index: 0)
        let loader = ChapterImageLoader(transport: transport, policy: SourceNetworkPolicy())

        let decodedImg = try await loader.load(imgURL.absoluteString, source: source, book: book, chapter: chapter)
        #expect(decodedImg == originalPNG)

        let decodedCover = try await loader.loadCover(coverURL.absoluteString, source: source, book: book)
        #expect(decodedCover == originalPNG)
    }

    // MARK: - 4. Multi-Stage `BookSourceCheckService`

    @Test func bookSourceCheckServiceRunsFullChainUpdatesGroupsAndCustomKeyword() async throws {
        let base = "https://check.example.com"
        let searchHTML = """
        <html><body>
          <div class="item"><a href="/book/1" class="name">斗破苍穹</a><span class="author">天蚕土豆</span></div>
        </body></html>
        """
        let detailHTML = """
        <html><body>
          <h1 class="title">斗破苍穹</h1>
          <a class="toc" href="/book/1/toc">目录</a>
        </body></html>
        """
        let tocHTML = """
        <html><body>
          <ul class="chapters">
            <li><a href="/book/1/c1">第一章 陨落的天才</a></li>
            <li><a href="/book/1/c2">第二章 斗气大陆</a></li>
          </ul>
        </body></html>
        """
        let contentHTML = """
        <html><body><div id="content"><p>三十年河东，三十年河西。</p></div></body></html>
        """

        let transport = MockHardeningTransport(responses: [
            "/search": [HTTPResponse(data: Data(searchHTML.utf8), statusCode: 200, headers: [:], finalURL: URL(string: "\(base)/search?q=斗破")!)],
            "/book/1": [HTTPResponse(data: Data(detailHTML.utf8), statusCode: 200, headers: [:], finalURL: URL(string: "\(base)/book/1")!)],
            "/book/1/toc": [HTTPResponse(data: Data(tocHTML.utf8), statusCode: 200, headers: [:], finalURL: URL(string: "\(base)/book/1/toc")!)],
            "/book/1/c1": [HTTPResponse(data: Data(contentHTML.utf8), statusCode: 200, headers: [:], finalURL: URL(string: "\(base)/book/1/c1")!)]
        ])

        var source = BookSource(bookSourceUrl: base, bookSourceName: "完整校验源")
        source.bookSourceGroup = "精选,搜索失效"
        source.searchUrl = "/search?q={{key}}"
        source.ruleSearch = SearchRule(checkKeyWord: "斗破", bookList: ".item", name: ".name@text", author: ".author@text", bookUrl: ".name@href")
        var bookInfo = BookInfoRule()
        bookInfo.name = ".title@text"
        bookInfo.tocUrl = ".toc@href"
        source.ruleBookInfo = bookInfo
        var toc = TocRule()
        toc.chapterList = ".chapters li a"
        toc.chapterName = "text"
        toc.chapterUrl = "href"
        source.ruleToc = toc
        var content = ContentRule()
        content.content = "#content@html"
        source.ruleContent = content

        let policy = SourceNetworkPolicy()
        let checker = BookSourceCheckService(
            searchService: BookSearchService(transport: transport, networkPolicy: policy),
            exploreService: BookExploreService(transport: transport, networkPolicy: policy),
            bookService: NetworkBookService(transport: transport, networkPolicy: policy)
        )

        let result = await checker.checkSource(source, options: .init(keyword: "默认词", checkExplore: false))
        #expect(result.passed == true)
        #expect(result.invalidGroups.isEmpty)
        #expect(result.updatedSource.bookSourceGroup == "精选") // Stale "搜索失效" removed!
        #expect(result.respondTimeMs > 0)
        // Verify custom checkKeyWord ("斗破") was used instead of fallback ("默认词")
        let searchReq = await transport.requests().first?.url?.absoluteString ?? ""
        #expect(searchReq.removingPercentEncoding?.contains("q=斗破") == true)

        // Now test failure tagging when content is empty
        let emptyContentTransport = MockHardeningTransport(responses: [
            "/search": [HTTPResponse(data: Data(searchHTML.utf8), statusCode: 200, headers: [:], finalURL: URL(string: "\(base)/search?q=斗破")!)],
            "/book/1": [HTTPResponse(data: Data(detailHTML.utf8), statusCode: 200, headers: [:], finalURL: URL(string: "\(base)/book/1")!)],
            "/book/1/toc": [HTTPResponse(data: Data(tocHTML.utf8), statusCode: 200, headers: [:], finalURL: URL(string: "\(base)/book/1/toc")!)],
            "/book/1/c1": [HTTPResponse(data: Data("<html><body><div id='content'></div></body></html>".utf8), statusCode: 200, headers: [:], finalURL: URL(string: "\(base)/book/1/c1")!)]
        ])
        let failChecker = BookSourceCheckService(
            searchService: BookSearchService(transport: emptyContentTransport, networkPolicy: SourceNetworkPolicy()),
            exploreService: BookExploreService(transport: emptyContentTransport, networkPolicy: SourceNetworkPolicy()),
            bookService: NetworkBookService(transport: emptyContentTransport, networkPolicy: SourceNetworkPolicy())
        )
        let failResult = await failChecker.checkSource(source, options: .init(keyword: "默认词", checkExplore: false))
        #expect(failResult.passed == false)
        #expect(failResult.invalidGroups == ["搜索正文失效"])
        #expect(failResult.updatedSource.bookSourceGroup == "精选,搜索正文失效")
    }
}
