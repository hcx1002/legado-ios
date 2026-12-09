import CoreGraphics
import Foundation
import Testing
import ZIPFoundation
@testable import LegadoCore

private struct MockAudioHTTPTransport: HTTPTransport {
    let body: String
    func data(for request: URLRequest) async throws -> HTTPResponse {
        HTTPResponse(
            data: Data(body.utf8),
            statusCode: 200,
            headers: ["Content-Type": "text/html; charset=utf-8"],
            finalURL: request.url ?? URL(string: "https://audio.example.com")!
        )
    }
}

struct Phase4FeaturesTests {
    // MARK: - Local PDF Support

    @Test func localBookServiceOpensPDFGeneratesChaptersAndThumbnail() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phase4-pdf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appendingPathComponent("测试文档.pdf")
        try Self.writeSyntheticPDF(to: pdfURL, pageCount: 3)

        #expect(LocalBookService.supports(pdfURL))

        let service = LocalBookService()
        let report = try service.openFile(at: pdfURL)
        #expect(report.book.name == "测试文档")
        #expect(report.book.origin == "local")
        #expect(report.book.wordCount == "3 页")
        #expect(report.chapters.count == 3)
        #expect(report.chapters[0].title == "第 1 页")
        #expect(report.chapters[2].start == 2)

        let reloadedChapters = try service.loadChapters(book: report.book)
        #expect(reloadedChapters.chapters.count == 3)

        let thumb = try service.loadCover(at: pdfURL)
        #expect(thumb != nil)
        #expect((thumb?.count ?? 0) > 100)
    }

    // MARK: - Local CBZ / ZIP Comic & Packed Novel Archive Support

    @Test func comicArchiveCBZOpensAsComicAndLoadsImagesViaChapterImageLoader() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phase4-cbz-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let cbzURL = dir.appendingPathComponent("测试漫画.cbz")
        let png1 = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01])
        let png2 = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x02])
        let png3 = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x03])

        let archive = try Archive(url: cbzURL, accessMode: .create)
        for (path, payload) in [
            ("__MACOSX/._ignore.png", png1),
            ("vol1/001.png", png1),
            ("vol1/002.png", png2),
            ("vol2/001.png", png3)
        ] {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(payload.count), provider: { pos, size in
                payload.subdata(in: Int(pos)..<(Int(pos) + size))
            })
        }

        #expect(try ComicArchiveBook.classify(url: cbzURL) == .comicArchive(imageCount: 3))

        let service = LocalBookService()
        let report = try service.openFile(at: cbzURL)
        #expect(report.book.type == 2)
        #expect(report.chapters.count == 2)
        #expect(report.chapters[0].title == "vol1")
        #expect(report.chapters[1].title == "vol2")

        let ch0Content = try service.loadContent(book: report.book, chapter: report.chapters[0])
        let blocks = ChapterImageParser().blocks(in: ch0Content.content, baseURL: nil)
        #expect(blocks.count == 2)
        guard case .image(let firstAddr) = blocks[0].content else {
            Issue.record("Expected image block for CBZ chapter")
            return
        }
        let loadedBytes = try await ChapterImageLoader().load(
            firstAddr,
            source: BookSource(bookSourceUrl: "local", bookSourceName: "本地"),
            book: report.book,
            chapter: report.chapters[0]
        )
        #expect(loadedBytes == png1)
    }

    @Test func zipContainingTXTClassifiesAsBookArchiveAndExtracts() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phase4-zip-txt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let zipURL = dir.appendingPathComponent("packed.zip")
        let archive = try Archive(url: zipURL, accessMode: .create)
        let txt = Data("第一章 启程\n这是压缩包里的小说正文。".utf8)
        try archive.addEntry(with: "folder/测试小说.txt", type: .file, uncompressedSize: Int64(txt.count), provider: { pos, size in
            txt.subdata(in: Int(pos)..<(Int(pos) + size))
        })

        let classification = try ComicArchiveBook.classify(url: zipURL)
        #expect(classification == .bookArchive(entryPaths: ["folder/测试小说.txt"]))

        let extractDir = dir.appendingPathComponent("extracted", isDirectory: true)
        let extracted = try ComicArchiveBook.extractInnerBooks(from: zipURL, into: extractDir)
        #expect(extracted.count == 1)
        let report = try LocalBookService().openFile(at: extracted[0])
        #expect(report.book.name == "测试小说")
        #expect(report.chapters.count >= 1)
    }

    // MARK: - Audio Book Stream Resolution (`bookSourceType == 1`)

    @Test func audioBookServiceResolvesDirectAndRuleExtractedStreams() async throws {
        // 1. Direct chapter audio URL (no ruleContent.content)
        var directSource = BookSource(bookSourceUrl: "https://audio.example.com", bookSourceName: "直链听书")
        directSource.bookSourceType = 1
        directSource.header = #"{"X-Audio-Client":"legado-ios"}"#
        let book = Book(bookUrl: "https://audio.example.com/b/1", name: "有声测试", author: "播讲", origin: directSource.bookSourceUrl)
        let directChapter = BookChapter(url: "https://cdn.example.com/ep1.mp3", title: "第一集", bookUrl: book.bookUrl, index: 0)

        let directStream = try await AudioBookService().resolveStream(book: book, chapter: directChapter, source: directSource)
        #expect(directStream.url.absoluteString == "https://cdn.example.com/ep1.mp3")
        #expect(directStream.headers["X-Audio-Client"] == "legado-ios")

        // 2. Rule-extracted audio URL from chapter HTML
        var ruleSource = BookSource(bookSourceUrl: "https://audio.example.com", bookSourceName: "规则听书")
        ruleSource.bookSourceType = 1
        var contentRule = ContentRule()
        contentRule.content = "audio@src"
        ruleSource.ruleContent = contentRule
        let html = #"<html><body><audio src="https://stream.example.com/track-2.m4a"></audio></body></html>"#
        let ruleService = AudioBookService(networkBookService: NetworkBookService(transport: MockAudioHTTPTransport(body: html)))
        let ruleChapter = BookChapter(url: "https://audio.example.com/ep/2", title: "第二集", bookUrl: book.bookUrl, index: 1)

        let ruleStream = try await ruleService.resolveStream(book: book, chapter: ruleChapter, source: ruleSource)
        #expect(ruleStream.url.absoluteString == "https://stream.example.com/track-2.m4a")
        #expect(ruleStream.headers["Referer"] == "https://audio.example.com/ep/2")
    }

    // MARK: - Helpers

    private static func writeSyntheticPDF(to url: URL, pageCount: Int) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 300, height: 400)
        guard let context = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else {
            throw LocalBookError.emptyFile
        }
        for _ in 0..<pageCount {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1))
            context.fill(mediaBox)
            context.endPDFPage()
        }
        context.closePDF()
    }
}
