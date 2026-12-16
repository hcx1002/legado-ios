import Foundation
import Testing
@testable import LegadoCore

private actor ComicTransport: HTTPTransport {
    var requests: [URLRequest] = []
    let pages: [String: HTTPResponse]
    init(pages: [String: HTTPResponse] = [:]) { self.pages = pages }
    func data(for request: URLRequest) async throws -> HTTPResponse {
        requests.append(request)
        let url = try #require(request.url)
        return pages[url.absoluteString] ?? .init(data: Data([0x89, 0x50, 0x4e, 0x47]), statusCode: 200, headers: [:], finalURL: url)
    }
}

struct ChapterImageTests {
    let base = URL(string: "https://comic.invalid/chapter/1")!

    // Rule shapes from https://gist.github.com/cxfksword/486d85e7e0c1e28eb78ae0fbcfa55d1f.
    // The fixture contains only synthetic URLs and generated data.
    @Test(arguments: [
        #"<img src="/pages/01.jpg">"#,
        #"<img src='/placeholder.gif' data-original='/pages/01.jpg'>"#,
        #"<img data-src='/pages/01.jpg'>"#,
        #"<mip-img data-echo='/pages/01.jpg'>"#,
        #"<IMG alt='a > b' SRC=/pages/01.jpg>"#,
        #"<img data-srcset='/pages/01.jpg 600w, /pages/02.jpg 1200w'>"#,
        #"<img src=\"/pages/01.jpg\">"#
    ]) func recognizesImageMarkup(markup: String) throws {
        let blocks = ChapterImageParser().blocks(in: markup, baseURL: base)
        #expect(blocks.map(\.content) == [.image("https://comic.invalid/pages/01.jpg")])
    }

    @Test func legacyUnescapedHeaderJSONSurvivesFormattingAndParsing() throws {
        let html = #"<img src="/pages/01.jpg,{"headers":{"Referer":"https://comic.invalid/chapter/1","X-Token":"a > b"}}">"#
        let formatted = ChapterHTMLFormatter().format(html, baseURL: base)
        let blocks = ChapterImageParser().blocks(in: formatted, baseURL: base)
        let image = try #require(blocks.first)
        guard case .image(let address) = image.content else { Issue.record("Missing image"); return }
        let request = try LegadoURLBuilder().prepare(address)
        #expect(request.url.absoluteString == "https://comic.invalid/pages/01.jpg")
        #expect(request.headers["Referer"] == base.absoluteString)
        #expect(request.headers["X-Token"] == "a > b")
    }

    @Test func mixedTextRangesRetainOriginalOffsetsAndNormalizeIsIdempotent() {
        let content = "序言😀\n<img src='/pages/01.jpg?x=1&amp;y=2'>\n后记\nhttps://comic.invalid/pages/02.png"
        let parser = ChapterImageParser()
        let blocks = parser.blocks(in: content, baseURL: base)
        #expect(blocks.count == 4)
        #expect(blocks.map(\.content) == [.text("序言😀"), .image("https://comic.invalid/pages/01.jpg?x=1&y=2"), .text("后记"), .image("https://comic.invalid/pages/02.png")])
        #expect((content as NSString).substring(with: blocks[1].range) == "<img src='/pages/01.jpg?x=1&amp;y=2'>")
        let normalized = parser.normalize(content, baseURL: base, allowBareURLs: false)
        #expect(parser.normalize(normalized, baseURL: base, allowBareURLs: false) == normalized)
    }

    @Test func bareURLsRequireImageTypeOrImageExtensionAndNeverConsumeProse() {
        let parser = ChapterImageParser()
        let content = "访问 https://comic.invalid/help\nhttps://comic.invalid/image?id=1\n/pages/02\npages/03.png"
        let normal = parser.blocks(in: content, baseURL: base)
        let comic = parser.blocks(in: content, baseURL: base, allowBareURLs: true)
        #expect(normal.filter { if case .image = $0.content { return true }; return false }.count == 1)
        #expect(comic.filter { if case .image = $0.content { return true }; return false }.count == 3)
        #expect(comic.first?.content == .text("访问 https://comic.invalid/help"))
        #expect(parser.blocks(in: "<img src='javascript:bad()'><img src='file:///tmp/a.jpg'>", baseURL: base).isEmpty)
    }

    @Test(arguments: [0, 2, 3]) func ruleOutputAndNextPageUseEachFinalURL(type: Int) async throws {
        var source = BookSource(bookSourceUrl: "https://comic.invalid", bookSourceName: "漫画测试")
        source.bookSourceType = type
        var rule = ContentRule()
        rule.content = ".page@img@data-original"
        rule.nextContentUrl = ".next@href"
        rule.imageStyle = "FULL"
        source.ruleContent = rule
        let second = "https://comic.invalid/redirected/next"
        let transport = ComicTransport(pages: [
            base.absoluteString: .init(data: Data("<div class='page'><img data-original='01'></div><a class='next' href='next'>下一页</a>".utf8), statusCode: 200, headers: [:], finalURL: URL(string: "https://comic.invalid/redirected/first")!),
            second: .init(data: Data("<div class='page'><img data-original='/pages/02.jpg'></div>".utf8), statusCode: 200, headers: [:], finalURL: URL(string: second)!)
        ])
        // A relative extensionless address is deliberately emitted as ./01.
        rule.content = ".page@img@data-original\n@js:result == '01' ? './01' : result"
        source.ruleContent = rule
        let book = Book(bookUrl: "https://comic.invalid/book", name: "测试漫画", origin: source.id)
        let chapter = BookChapter(url: base.absoluteString, title: "第一话", bookUrl: book.bookUrl, index: 0)
        let report = await NetworkBookService(transport: transport).loadContent(book: book, chapter: chapter, source: source)
        #expect(report.diagnostics.isEmpty)
        #expect(ChapterImageParser().blocks(in: report.content, baseURL: base).map(\.content) == [
            .image("https://comic.invalid/redirected/01"), .image("https://comic.invalid/pages/02.jpg")
        ])
    }

    @Test(arguments: [
        ".page@img@data-original\n@js:result.split('\\n').map(x=>'<img src=\\\"'+x+'\\\">').join('\\n')",
        ".page@img@html",
        "$.results..contents[*].url\n@js:result.split('\\n').map(x=>'<img src=\"'+x+','+JSON.stringify({headers:{Referer:baseUrl}})+'\">').join('\\n')"
    ]) func importsPublicRuleShapesAndLoadsImageChapters(rule: String) async throws {
        let document: [String: Any] = ["bookSourceUrl": "https://comic.invalid", "bookSourceName": "合成漫画源", "bookSourceType": 0,
            "ruleContent": ["content": rule, "imageStyle": "FULL"]]
        let imported = try BookSourceImporter().inspect(JSONSerialization.data(withJSONObject: document))
        #expect(imported.rejected.isEmpty)
        let source = try #require(imported.sources.first)
        let response = rule.hasPrefix("$.")
            ? #"{"results":[{"contents":[{"url":"/01.jpg"},{"url":"/02.jpg"}]}]}"#
            : "<div class='page'><img data-original='/01.jpg'><img data-original='/02.jpg'></div>"
        let transport = ComicTransport(pages: [base.absoluteString:
            .init(data: Data(response.utf8), statusCode: 200, headers: [:], finalURL: base)])
        let book = Book(bookUrl: "https://comic.invalid/book", name: "漫画", origin: source.id)
        let chapter = BookChapter(url: base.absoluteString, title: "第一话", bookUrl: book.bookUrl, index: 0)
        let report = await NetworkBookService(transport: transport).loadContent(book: book, chapter: chapter, source: source)
        #expect(report.diagnostics.isEmpty)
        let blocks = ChapterImageParser().blocks(in: report.content, baseURL: base)
        #expect(blocks.count == 2)
        for (index, block) in blocks.enumerated() {
            guard case .image(let address) = block.content else { Issue.record("Not an image"); continue }
            let request = try LegadoURLBuilder().prepare(address)
            #expect(request.url.absoluteString == "https://comic.invalid/0\(index + 1).jpg")
            if rule.hasPrefix("$.") { #expect(request.headers["Referer"] == base.absoluteString) }
        }
    }

    @Test func htmlWrapperDoesNotBecomeAnExtraImage() {
        let parser = ChapterImageParser()
        let html = "<div>\n<img data-original='/page.jpg'>\n</div>"
        let normalized = parser.normalize(html, baseURL: base, allowBareURLs: true)
        #expect(parser.blocks(in: normalized, baseURL: base, allowBareURLs: true).map(\.content) == [.image("https://comic.invalid/page.jpg")])
    }

    @Test func imageRequestsUseSourceHeadersCookiesAndImageOverrides() async throws {
        var source = BookSource(bookSourceUrl: "https://comic.invalid", bookSourceName: "漫画测试")
        source.header = #"{"User-Agent":"Comic Test","Referer":"https://comic.invalid/source","X-Source":"yes"}"#
        source.enabledCookieJar = true
        let policy = SourceNetworkPolicy()
        await policy.setCookieHeader("session=fixture", sourceID: source.id, url: base)
        let transport = ComicTransport()
        let loader = ChapterImageLoader(transport: transport, policy: policy)
        let book = Book(bookUrl: "https://comic.invalid/book", name: "测试漫画", origin: source.id)
        let chapter = BookChapter(url: base.absoluteString, title: "第一话", bookUrl: book.bookUrl, index: 0)
        _ = try await loader.load(#"/pages/01.jpg, {"headers":{"referer":"https://comic.invalid/override"}}"#, source: source, book: book, chapter: chapter)
        let request = try #require(await transport.requests.first)
        #expect(request.url?.absoluteString == "https://comic.invalid/pages/01.jpg")
        #expect(request.value(forHTTPHeaderField: "Referer") == "https://comic.invalid/override")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Comic Test")
        #expect(request.value(forHTTPHeaderField: "X-Source") == "yes")
        #expect(request.value(forHTTPHeaderField: "Cookie")?.contains("session=fixture") == true)
    }

    @Test func defaultRefererAndDataImages() async throws {
        let source = BookSource(bookSourceUrl: "https://comic.invalid", bookSourceName: "漫画测试")
        let book = Book(bookUrl: "https://comic.invalid/book", name: "测试漫画", origin: source.id)
        let chapter = BookChapter(url: base.absoluteString, title: "第一话", bookUrl: book.bookUrl, index: 0)
        let transport = ComicTransport()
        let loader = ChapterImageLoader(transport: transport, policy: SourceNetworkPolicy())
        _ = try await loader.load("/page.jpg", source: source, book: book, chapter: chapter)
        #expect(await transport.requests.first?.value(forHTTPHeaderField: "Referer") == base.absoluteString)
        let data = try await loader.load("data:image/png;base64,iVBORw==", source: source, book: book, chapter: chapter)
        #expect(data == Data([0x89, 0x50, 0x4e, 0x47]))
        #expect(await transport.requests.count == 1)
    }

    @Test func interactiveSVGCommentCardsPreserveQueryParamsAndStripOptions() async throws {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="1000" height="108"><text x="10" y="60">神评论</text></svg>"#
        let encodedSVG = Data(svg.utf8).base64EncodedString()
        let markup = """
        正文段落。
        <img src="data:image/svg+xml;base64,\(encodedSVG),{&quot;js&quot;:&quot;showCmt('http://example.test/review?item_id=123&amp;para=23&amp;source=番茄','番茄','段评')&quot;,&quot;style&quot;:&quot;FULL&quot;}">
        下一段。
        """
        let tags = ChapterImageParser().imageTags(in: markup)
        #expect(tags.count == 1)
        let descriptor = try #require(tags.first?.descriptor)
        #expect(descriptor.style == "FULL")
        #expect(descriptor.clickJS == "showCmt('http://example.test/review?item_id=123&para=23&source=番茄','番茄','段评')")
        #expect(descriptor.url == "data:image/svg+xml;base64,\(encodedSVG)")

        let decoded = try #require(ChapterImageParser.decodeDataURI(descriptor.rawAddress))
        #expect(decoded.mimeType == "image/svg+xml")
        #expect(String(data: decoded.data, encoding: .utf8) == svg)
    }

    @Test func backslashEscapedAndEntityJSONOptionsDoNotSwallowChapterBody() throws {
        let html = """
        <p>第一段正文。<img src="data:image/svg+xml;base64,PHN2Zy8+,{\\"click\\":\\"showCmt(1)\\",\\"style\\":\\"TEXT\\"}"></p>
        <p>第二段正文完整保留。</p>
        <p>第三段正文也必须完整保留。</p>
        <img src="https://comic.invalid/end.png,{\\"click\\":\\"showEnd({id:9})\\",\\"style\\":\\"FULL\\",\\"width\\":\\"80%\\"}">
        """
        let formatted = ChapterHTMLFormatter().format(html, baseURL: base)
        #expect(formatted.contains("第一段正文。"))
        #expect(formatted.contains("第二段正文完整保留。"))
        #expect(formatted.contains("第三段正文也必须完整保留。"))
        // Inline TEXT image stays attached to its paragraph instead of being split onto its own paragraph.
        let firstLine = try #require(formatted.components(separatedBy: .newlines).first)
        #expect(firstLine.hasPrefix("第一段正文。<img "))

        let tags = ChapterImageParser().imageTags(in: formatted, baseURL: base)
        #expect(tags.count == 2)
        #expect(tags[0].descriptor.style == "TEXT")
        #expect(tags[0].descriptor.clickJS == "showCmt(1)")
        #expect(tags[1].descriptor.style == "FULL")
        #expect(tags[1].descriptor.width == "80%")
        #expect(tags[1].descriptor.clickJS == "showEnd({id:9})")
    }

    @Test func htmlEntityOptionsWithBracesInClickJSKeepAllParagraphsAndImages() throws {
        let content = """
        第一段正文。
        <img src="https://comic.invalid/mid.png,{&quot;click&quot;:&quot;open({a:1})&quot;,&quot;style&quot;:&quot;DEFAULT&quot;}">
        中间正文段落。
        <img src="https://comic.invalid/end.png,{&quot;click&quot;:&quot;openEnd({b:2})&quot;,&quot;style&quot;:&quot;FULL&quot;}">
        """
        let blocks = ChapterImageParser().blocks(in: content, baseURL: base)
        #expect(blocks.count == 4)
        #expect(blocks[0].content == .text("第一段正文。"))
        #expect(blocks[2].content == .text("中间正文段落。"))
        let tags = ChapterImageParser().imageTags(in: content, baseURL: base)
        #expect(tags.count == 2)
        #expect(tags[0].descriptor.clickJS == "open({a:1})")
        #expect(tags[1].descriptor.clickJS == "openEnd({b:2})")
    }

    @Test func inlineNativeCommentTagsConvertToClickableInlineSVGBadges() throws {
        let html = """
        <div rs-native>第一段正文内容。<comment count="23" onPress="java.showReadingBrowser('https://comic.invalid/get_para_review?item_id=1&amp;para=0','番茄段评')"></div>
        <div rs-native>第二段没有段评。</div>
        <div rs-native>第三段有大量段评。<comment count="128" onPress="java.showReadingBrowser('https://comic.invalid/get_para_review?item_id=1&amp;para=2','番茄段评')"></div>
        """
        let formatted = ChapterHTMLFormatter().format(html, baseURL: base)
        let lines = formatted.components(separatedBy: .newlines).filter { !$0.isEmpty }
        #expect(lines.count == 3)
        #expect(lines[0].hasPrefix("第一段正文内容。<img "))
        #expect(lines[1] == "第二段没有段评。")
        #expect(lines[2].hasPrefix("第三段有大量段评。<img "))

        let tags = ChapterImageParser().imageTags(in: formatted, baseURL: base)
        #expect(tags.count == 2)
        #expect(tags[0].descriptor.style == "TEXT")
        #expect(tags[0].descriptor.clickJS == "java.showReadingBrowser('https://comic.invalid/get_para_review?item_id=1&para=0','番茄段评')")
        let svg0 = try #require(ChapterImageParser.decodeDataURI(tags[0].descriptor.rawAddress))
        #expect(String(data: svg0.data, encoding: .utf8)?.contains(">23<") == true)

        #expect(tags[1].descriptor.style == "TEXT")
        let svg1 = try #require(ChapterImageParser.decodeDataURI(tags[1].descriptor.rawAddress))
        #expect(String(data: svg1.data, encoding: .utf8)?.contains(">99+<") == true)
    }

    @Test func formattingMoreThanTenInlineCommentsNeverCollidesMarkerPrefixes() throws {
        let paragraphs = (0..<25).map { idx in
            "<div rs-native>第\(idx)段。<comment count=\"\(idx + 10)\" onPress=\"java.showReadingBrowser('https://comic.invalid/review?para=\(idx)','段评')\"></div>"
        }.joined(separator: "\n")
        let formatted = ChapterHTMLFormatter().format(paragraphs, baseURL: base)
        let lines = formatted.components(separatedBy: .newlines).filter { !$0.isEmpty }
        #expect(lines.count == 25)
        for (idx, line) in lines.enumerated() {
            #expect(line.hasPrefix("第\(idx)段。<img "))
            // No trailing leftover digit such as ">1" from prefix collision between _1 and _11.
            #expect(line.hasSuffix("\">"))
            let tags = ChapterImageParser().imageTags(in: line, baseURL: base)
            #expect(tags.count == 1)
            #expect(tags[0].descriptor.clickJS == "java.showReadingBrowser('https://comic.invalid/review?para=\(idx)','段评')")
            let svg = try #require(ChapterImageParser.decodeDataURI(tags[0].descriptor.rawAddress))
            #expect(String(data: svg.data, encoding: .utf8)?.contains(">\(idx + 10)<") == true)
        }
    }
}
