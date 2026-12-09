import CommonCrypto
import CryptoKit
import Foundation
import Testing
import ZIPFoundation
@testable import LegadoCore

struct WebDAVBackupTests {
    @Test func webDAVClientListsFilesUploadsDownloadsAndDeletes() async throws {
        let server = MockWebDAVTransport()
        let client = WebDAVClient(transport: server)
        let auth = WebDAVAuthorization(username: "alice", password: "secret")

        try await client.check(url: "https://dav.example.com/dav/", authorization: auth)
        try await client.ensureDirectoryTree(
            from: "https://dav.example.com/dav/",
            to: "https://dav.example.com/dav/legado/books/",
            authorization: auth
        )
        #expect(try await client.exists(url: "https://dav.example.com/dav/legado/books/", authorization: auth))

        let payload = Data("hello world".utf8)
        try await client.upload(
            data: payload,
            to: "https://dav.example.com/dav/legado/books/sample.txt",
            contentType: "text/plain",
            authorization: auth
        )
        let files = try await client.listFiles(url: "https://dav.example.com/dav/legado/books/", authorization: auth)
        #expect(files.count == 1)
        #expect(files[0].displayName == "sample.txt")
        #expect(files[0].size == Int64(payload.count))
        #expect(!files[0].isDirectory)

        let downloaded = try await client.download(url: files[0].url, authorization: auth)
        #expect(downloaded == payload)

        try await client.delete(url: files[0].url, authorization: auth)
        let afterDelete = try await client.listFiles(url: "https://dav.example.com/dav/legado/books/", authorization: auth)
        #expect(afterDelete.isEmpty)
    }

    @Test func webDAVClientRejectsInvalidCredentials() async throws {
        let server = MockWebDAVTransport(expectedAuth: WebDAVAuthorization(username: "alice", password: "correct").headerValue)
        let client = WebDAVClient(transport: server)
        let wrongAuth = WebDAVAuthorization(username: "alice", password: "wrong")

        await #expect(throws: WebDAVError.unauthorized) {
            try await client.check(url: "https://dav.example.com/dav/", authorization: wrongAuth)
        }
    }

    @Test func backupAndRestoreRoundTripPreservesDatabaseAndRules() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let db1 = try LegadoDatabase(url: tempDir.appendingPathComponent("src.sqlite3"))
        let rulesRepo1 = FileReplaceRuleRepository(fileURL: tempDir.appendingPathComponent("rules1.json"))
        let defaults1 = UserDefaults(suiteName: "backup.src.\(UUID().uuidString)")!
        let settingsStore1 = ApplicationSettingsStore(defaults: defaults1)

        var book = Book(bookUrl: "https://book.test/1", name: "雪中悍刀行", author: "烽火戏诸侯", origin: "https://src.test")
        book.durChapterIndex = 5
        book.durChapterPos = 320
        try await db1.replaceBooks([book])
        try await db1.replaceBookSources([BookSource(bookSourceUrl: "https://src.test", bookSourceName: "测试书源")])
        try await db1.replaceBookGroups([BookGroup(groupId: 1, groupName: "玄幻", order: 1)])
        var bookmark = Bookmark(time: 1000, bookName: "雪中悍刀行", bookAuthor: "烽火戏诸侯")
        bookmark.chapterIndex = 5
        bookmark.chapterName = "第五章"
        bookmark.bookText = "原文"
        bookmark.content = "笔记"
        try await db1.replaceBookmarks([bookmark])
        try await db1.replaceRssSources([RssSource(sourceUrl: "https://rss.test", sourceName: "测试订阅")])
        try await db1.replaceRssStars([RssStar(article: RssArticle(origin: "https://rss.test", title: "文章一", link: "https://rss.test/a"))])
        try await db1.replaceReadRecords([ReadRecord(deviceId: "dev1", bookName: "雪中悍刀行", readTime: 60_000)])
        _ = try await db1.recordSearchKeyword("雪中", at: 2000)
        try await db1.replaceRuleSubs([RuleSub(id: 9, name: "订阅规则", url: "https://sub.test/rules.json")])
        try await db1.replaceTxtTocRules([TxtTocRule(id: 7, name: "章回", rule: "^第.+章")])
        try await db1.replaceHttpTTS([HttpTTS(id: 3, name: "在线语音", url: "https://tts.test/speak")])
        try await db1.replaceKeyboardAssists([KeyboardAssist(type: 0, key: "js", value: "<js></js>", serialNo: 0)])
        var server = Server(id: 4, name: "备用网盘")
        server.config = #"{"url":"https://dav.other.test/","username":"u","password":"p"}"#
        try await db1.replaceServers([server])
        try await rulesRepo1.save([ReplaceRule(id: 1, name: "去广告", pattern: "广告", replacement: "")])
        var customSettings = ApplicationSettings()
        customSettings.prefetchChapters = 9
        try settingsStore1.save(customSettings)

        let backupService1 = BackupService(database: db1, replaceRuleRepository: rulesRepo1, settingsStore: settingsStore1)
        let (archiveData, report) = try await backupService1.createBackupArchive()
        #expect(report.books == 1)
        #expect(report.bookSources == 1)
        #expect(report.rssSources == 1)
        #expect(report.replaceRules == 1)
        #expect(report.servers == 1)
        #expect(report.archiveBytes == archiveData.count)

        let db2 = try LegadoDatabase(url: tempDir.appendingPathComponent("dst.sqlite3"))
        let rulesRepo2 = FileReplaceRuleRepository(fileURL: tempDir.appendingPathComponent("rules2.json"))
        let defaults2 = UserDefaults(suiteName: "backup.dst.\(UUID().uuidString)")!
        let settingsStore2 = ApplicationSettingsStore(defaults: defaults2)
        let backupService2 = BackupService(database: db2, replaceRuleRepository: rulesRepo2, settingsStore: settingsStore2)

        let restored = try await backupService2.restoreBackupArchive(archiveData)
        #expect(restored.books == 1)
        #expect(restored.bookSources == 1)
        #expect(restored.bookGroups == 1)
        #expect(restored.bookmarks == 1)
        #expect(restored.rssSources == 1)
        #expect(restored.rssStars == 1)
        #expect(restored.replaceRules == 1)
        #expect(restored.readRecords == 1)
        #expect(restored.searchKeywords == 1)
        #expect(restored.ruleSubs == 1)
        #expect(restored.txtTocRules == 1)
        #expect(restored.httpTTS == 1)
        #expect(restored.keyboardAssists == 1)
        #expect(restored.servers == 1)
        #expect(restored.restoredSettings)
        #expect(restored.warnings.isEmpty)

        #expect(try await db2.loadBooks().first?.durChapterIndex == 5)
        #expect(try await db2.loadBookSources().first?.bookSourceName == "测试书源")
        #expect(try await db2.loadServers().first?.webDAVConfig?.username == "u")
        #expect(try await rulesRepo2.load().first?.name == "去广告")
        #expect(settingsStore2.settings.prefetchChapters == 9)
    }

    @Test func restoreDecryptsAndroidAESEncryptedServersJSON() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let serversJSON = #"[{"id":42,"name":"坚果云备份","type":"WEBDAV","config":"{\"url\":\"https://dav.jianguoyun.com/dav/\",\"username\":\"u\",\"password\":\"p\"}","sortNumber":0}]"#
        let encryptedBase64 = try encryptAndroidBackupAES(Data(serversJSON.utf8), password: "")
        let zipURL = tempDir.appendingPathComponent("android-backup.zip")
        let archive = try Archive(url: zipURL, accessMode: .create)
        let content = Data(encryptedBase64.utf8)
        try archive.addEntry(with: "servers.json", type: .file, uncompressedSize: Int64(content.count)) { pos, size in
            content.subdata(in: Int(pos)..<min(Int(pos) + size, content.count))
        }

        let db = try LegadoDatabase(url: tempDir.appendingPathComponent("android-restore.sqlite3"))
        let service = BackupService(database: db, replaceRuleRepository: InMemoryReplaceRuleRepository())
        let report = try await service.restoreBackupArchive(try Data(contentsOf: zipURL))
        #expect(report.servers == 1)
        #expect(report.warnings.isEmpty)
        let servers = try await db.loadServers()
        #expect(servers.first?.name == "坚果云备份")
    }

    @Test func webDAVBackupRestoreAndBookProgressSyncWorkEndToEnd() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let mockTransport = MockWebDAVTransport()
        let config = WebDAVConfiguration(
            url: "https://dav.example.com/dav/",
            account: "alice",
            password: "secret",
            subDirectory: "legado",
            deviceName: "iPhone",
            syncBookProgress: true,
            autoBackup: true
        )

        let db1 = try LegadoDatabase(url: tempDir.appendingPathComponent("dev1.sqlite3"))
        var book1 = Book(bookUrl: "https://book.test/sync", name: "诡秘之主", author: "爱潜水的乌贼", origin: "https://src.test")
        book1.durChapterIndex = 12
        book1.durChapterPos = 450
        book1.durChapterTitle = "第12章"
        book1.durChapterTime = 50_000
        try await db1.replaceBooks([book1])

        let service1 = BackupService(
            database: db1,
            replaceRuleRepository: InMemoryReplaceRuleRepository(),
            client: WebDAVClient(transport: mockTransport)
        )
        let uploaded = try await service1.backupToWebDAV(config: config)
        #expect(uploaded.fileName.hasPrefix("backup"))
        #expect(uploaded.fileName.contains("iPhone"))

        try await service1.uploadBookProgress(book1, config: config)

        let db2 = try LegadoDatabase(url: tempDir.appendingPathComponent("dev2.sqlite3"))
        var book2 = Book(bookUrl: "https://book.test/sync", name: "诡秘之主", author: "爱潜水的乌贼", origin: "https://src.test")
        book2.durChapterIndex = 3
        book2.durChapterPos = 10
        book2.syncTime = 0
        try await db2.replaceBooks([book2])

        let service2 = BackupService(
            database: db2,
            replaceRuleRepository: InMemoryReplaceRuleRepository(),
            client: WebDAVClient(transport: mockTransport)
        )
        let backups = try await service2.listWebDAVBackups(config: config)
        #expect(backups.count == 1)

        let syncReport = try await service2.syncAllBookProgress(config: config)
        #expect(syncReport.updatedBooks.count == 1)
        let syncedBooks = try await db2.loadBooks()
        #expect(syncedBooks.first?.durChapterIndex == 12)
        #expect(syncedBooks.first?.durChapterPos == 450)
        #expect(syncedBooks.first?.durChapterTitle == "第12章")

        let remoteBooksService = RemoteBookService(client: WebDAVClient(transport: mockTransport))
        let sampleFile = tempDir.appendingPathComponent("novel.txt")
        try Data("第一章 开始\n正文内容".utf8).write(to: sampleFile)
        let auth = try #require(config.authorization)
        _ = try await remoteBooksService.upload(localFileURL: sampleFile, fileName: "novel.txt", toDirectory: config.booksURL, authorization: auth)
        let remoteList = try await remoteBooksService.listBooks(at: config.booksURL, authorization: auth)
        #expect(remoteList.map(\.filename) == ["novel.txt"])
        let downloadedURL = try await remoteBooksService.download(remoteList[0], authorization: auth)
        #expect(try String(contentsOf: downloadedURL, encoding: .utf8).contains("第一章"))
    }
}

private func encryptAndroidBackupAES(_ data: Data, password: String) throws -> String {
    let digest = Insecure.MD5.hash(data: Data(password.utf8))
    let hex = digest.map { String(format: "%02x", $0) }.joined()
    let keyBytes = Array(hex.utf8.prefix(16))
    var out = Data(count: data.count + kCCBlockSizeAES128)
    let outCap = out.count
    var outLen = 0
    let status = out.withUnsafeMutableBytes { outPtr in
        data.withUnsafeBytes { inPtr in
            keyBytes.withUnsafeBytes { keyPtr in
                CCCrypt(
                    CCOperation(kCCEncrypt),
                    CCAlgorithm(kCCAlgorithmAES128),
                    CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding),
                    keyPtr.baseAddress, kCCKeySizeAES128,
                    nil,
                    inPtr.baseAddress, data.count,
                    outPtr.baseAddress, outCap,
                    &outLen
                )
            }
        }
    }
    #expect(status == kCCSuccess)
    return out.prefix(outLen).base64EncodedString()
}

private actor MockWebDAVTransport: HTTPTransport {
    private let expectedAuth: String?
    private var directories: Set<String> = ["/dav/"]
    private var files: [String: (data: Data, modified: Date)] = [:]

    init(expectedAuth: String? = nil) {
        self.expectedAuth = expectedAuth
    }

    func data(for request: URLRequest) async throws -> HTTPResponse {
        let url = request.url!
        if let expectedAuth, request.value(forHTTPHeaderField: "Authorization") != expectedAuth {
            return HTTPResponse(data: Data(), statusCode: 401, headers: [:], finalURL: url)
        }
        let method = (request.httpMethod ?? "GET").uppercased()
        let rawPath = url.path
        let dirPath = rawPath.hasSuffix("/") ? rawPath : rawPath + "/"

        switch method {
        case "MKCOL":
            directories.insert(dirPath)
            return HTTPResponse(data: Data(), statusCode: 201, headers: [:], finalURL: url)
        case "PUT":
            files[rawPath] = (request.httpBody ?? Data(), Date())
            return HTTPResponse(data: Data(), statusCode: 201, headers: [:], finalURL: url)
        case "GET":
            guard let item = files[rawPath] else {
                return HTTPResponse(data: Data(), statusCode: 404, headers: [:], finalURL: url)
            }
            return HTTPResponse(data: item.data, statusCode: 200, headers: [:], finalURL: url)
        case "DELETE":
            files.removeValue(forKey: rawPath)
            directories.remove(dirPath)
            return HTTPResponse(data: Data(), statusCode: 204, headers: [:], finalURL: url)
        case "PROPFIND":
            let depth = request.value(forHTTPHeaderField: "Depth") ?? "1"
            let existsAsDir = directories.contains(dirPath)
            let existsAsFile = files[rawPath] != nil
            guard existsAsDir || existsAsFile else {
                return HTTPResponse(data: Data(), statusCode: 404, headers: [:], finalURL: url)
            }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"

            var responses = ""
            if existsAsDir {
                responses += """
                <D:response>
                    <D:href>\(dirPath)</D:href>
                    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
                </D:response>
                """
                if depth != "0" {
                    for dir in directories.sorted() where dir != dirPath && dir.hasPrefix(dirPath) {
                        let rel = dir.dropFirst(dirPath.count).dropLast()
                        if !rel.contains("/") {
                            responses += """
                            <D:response>
                                <D:href>\(dir)</D:href>
                                <D:propstat><D:prop>
                                    <D:displayname>\(rel)</D:displayname>
                                    <D:resourcetype><D:collection/></D:resourcetype>
                                </D:prop></D:propstat>
                            </D:response>
                            """
                        }
                    }
                    for (path, item) in files.sorted(by: { $0.key < $1.key }) where path.hasPrefix(dirPath) {
                        let rel = path.dropFirst(dirPath.count)
                        if !rel.contains("/") {
                            let encodedHref = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
                            responses += """
                            <D:response>
                                <D:href>\(encodedHref)</D:href>
                                <D:propstat><D:prop>
                                    <D:displayname>\(rel)</D:displayname>
                                    <D:resourcetype/>
                                    <D:getcontentlength>\(item.data.count)</D:getcontentlength>
                                    <D:getlastmodified>\(formatter.string(from: item.modified))</D:getlastmodified>
                                </D:prop></D:propstat>
                            </D:response>
                            """
                        }
                    }
                }
            } else if let item = files[rawPath] {
                let name = URL(fileURLWithPath: rawPath).lastPathComponent
                responses += """
                <D:response>
                    <D:href>\(rawPath)</D:href>
                    <D:propstat><D:prop>
                        <D:displayname>\(name)</D:displayname>
                        <D:resourcetype/>
                        <D:getcontentlength>\(item.data.count)</D:getcontentlength>
                        <D:getlastmodified>\(formatter.string(from: item.modified))</D:getlastmodified>
                    </D:prop></D:propstat>
                </D:response>
                """
            }
            let xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?><D:multistatus xmlns:D=\"DAV:\">\(responses)</D:multistatus>"
            return HTTPResponse(data: Data(xml.utf8), statusCode: 207, headers: ["Content-Type": "application/xml"], finalURL: url)
        default:
            return HTTPResponse(data: Data(), statusCode: 405, headers: [:], finalURL: url)
        }
    }
}
