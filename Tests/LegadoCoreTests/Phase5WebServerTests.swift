import Foundation
import Testing
@testable import LegadoCore

private struct TestReturnData<T: Decodable>: Decodable {
    let isSuccess: Bool
    let errorMsg: String
    let data: T?
}

struct Phase5WebServerTests {
    @Test func webReaderServerServesBookshelfChaptersContentProgressAndUploadOverHTTP() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("phase5-web-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("legado.sqlite3")
        let localDir = root.appendingPathComponent("LocalBooks", isDirectory: true)
        let cacheDir = root.appendingPathComponent("Cache", isDirectory: true)
        let db = try LegadoDatabase(url: dbURL)

        let tocRule = TxtTocRule(id: 1, name: "标准章节", rule: #"(?m)^第[一二三四五六七八九十\d]+章.*$"#)
        let server = WebReaderServer(dependencies: .init(
            database: db,
            localBooksDirectory: localDir,
            chapterCache: ChapterContentCache(directory: cacheDir),
            localBookService: LocalBookService(tocRules: [tocRule])
        ))
        let port = try await server.start(port: 0)
        defer { server.stop() }
        #expect(port > 0)

        let base = "http://127.0.0.1:\(port)"
        let session = URLSession(configuration: .ephemeral)

        // 1. GET / serves the built-in Desktop Web Reader HTML
        let (indexData, indexResp) = try await session.data(from: URL(string: "\(base)/")!)
        #expect((indexResp as? HTTPURLResponse)?.statusCode == 200)
        let html = String(data: indexData, encoding: .utf8) ?? ""
        #expect(html.contains("幻彩希阅读"))
        #expect(html.contains("/getBookshelf"))
        #expect(indexData.count > 100_000)

        // 2. POST /addLocalBook uploads a TXT book via multipart/form-data
        let boundary = "----LegadoTestBoundary999"
        var multipart = Data()
        let filler = String(repeating: "正文内容示例。", count: 160)
        let txtBody = "第一章 初遇\n\(filler)\n\n第二章 重逢\n局域网电脑端阅读体验流畅完整。\n\(filler)\n\n第三章 尾声\n\(filler)"
        multipart.append(Data("--\(boundary)\r\n".utf8))
        multipart.append(Data("Content-Disposition: form-data; name=\"fileName\"\r\n\r\n".utf8))
        multipart.append(Data("局域网测试书.txt\r\n".utf8))
        multipart.append(Data("--\(boundary)\r\n".utf8))
        multipart.append(Data("Content-Disposition: form-data; name=\"fileData\"; filename=\"局域网测试书.txt\"\r\n".utf8))
        multipart.append(Data("Content-Type: text/plain\r\n\r\n".utf8))
        multipart.append(Data(txtBody.utf8))
        multipart.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var uploadReq = URLRequest(url: URL(string: "\(base)/addLocalBook")!)
        uploadReq.httpMethod = "POST"
        uploadReq.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        uploadReq.httpBody = multipart
        let (uploadData, _) = try await session.data(for: uploadReq)
        let uploadResult = try JSONDecoder().decode(TestReturnData<Bool>.self, from: uploadData)
        #expect(uploadResult.isSuccess == true)
        #expect(uploadResult.data == true)

        // 3. GET /getBookshelf returns the uploaded book
        let (shelfData, _) = try await session.data(from: URL(string: "\(base)/getBookshelf")!)
        let shelfResult = try JSONDecoder().decode(TestReturnData<[Book]>.self, from: shelfData)
        #expect(shelfResult.isSuccess == true)
        let book = try #require(shelfResult.data?.first)
        #expect(book.name == "局域网测试书")

        // 4. GET /getChapterList returns chapters
        let encodedURL = book.bookUrl.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        let (tocData, _) = try await session.data(from: URL(string: "\(base)/getChapterList?url=\(encodedURL)")!)
        let tocResult = try JSONDecoder().decode(TestReturnData<[BookChapter]>.self, from: tocData)
        #expect(tocResult.isSuccess == true)
        let chapters = try #require(tocResult.data)
        #expect(chapters.count >= 2)

        // 5. GET /getBookContent reads chapter 1 text
        let (contentData, _) = try await session.data(from: URL(string: "\(base)/getBookContent?url=\(encodedURL)&index=1")!)
        let contentResult = try JSONDecoder().decode(TestReturnData<String>.self, from: contentData)
        #expect(contentResult.isSuccess == true)
        #expect(contentResult.data?.contains("局域网电脑端阅读体验流畅完整") == true)

        // 6. POST /saveBookProgress persists progress back to SQLite
        var progressReq = URLRequest(url: URL(string: "\(base)/saveBookProgress")!)
        progressReq.httpMethod = "POST"
        progressReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let progressJSON: [String: Any] = [
            "bookUrl": book.bookUrl,
            "name": book.name,
            "author": book.author,
            "durChapterIndex": 1,
            "durChapterPos": 12,
            "durChapterTitle": chapters[1].title,
            "durChapterTime": Int64(1_700_000_000_000)
        ]
        progressReq.httpBody = try JSONSerialization.data(withJSONObject: progressJSON)
        let (progRespData, _) = try await session.data(for: progressReq)
        let progResult = try JSONDecoder().decode(TestReturnData<String>.self, from: progRespData)
        #expect(progResult.isSuccess == true)

        let persistedBooks = try await SQLiteBookRepository(database: db).load()
        #expect(persistedBooks.first?.durChapterIndex == 1)
        #expect(persistedBooks.first?.durChapterPos == 12)

        // 7. POST /saveReadConfig & GET /getReadConfig round-trip
        var cfgReq = URLRequest(url: URL(string: "\(base)/saveReadConfig")!)
        cfgReq.httpMethod = "POST"
        cfgReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        cfgReq.httpBody = Data(#"{"theme":"dark","fontSize":22}"#.utf8)
        let (_, _) = try await session.data(for: cfgReq)

        let (cfgReadData, _) = try await session.data(from: URL(string: "\(base)/getReadConfig")!)
        let cfgRead = try JSONDecoder().decode(TestReturnData<String>.self, from: cfgReadData)
        #expect(cfgRead.isSuccess == true)
        #expect(cfgRead.data?.contains("\"dark\"") == true)

        // 8. POST /deleteBook removes book from bookshelf
        var delReq = URLRequest(url: URL(string: "\(base)/deleteBook")!)
        delReq.httpMethod = "POST"
        delReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        delReq.httpBody = try JSONEncoder().encode(book)
        let (delData, _) = try await session.data(for: delReq)
        let delResult = try JSONDecoder().decode(TestReturnData<String>.self, from: delData)
        #expect(delResult.isSuccess == true)
        #expect((try await SQLiteBookRepository(database: db).load()).isEmpty)
    }
}
