import Foundation
import Network
#if canImport(Darwin)
import Darwin
#endif

public struct WebServerLogEntry: Identifiable, Sendable, Equatable {
    public let id = UUID()
    public let timestamp: Date
    public let method: String
    public let path: String
    public let statusCode: Int

    public init(timestamp: Date = Date(), method: String, path: String, statusCode: Int) {
        self.timestamp = timestamp
        self.method = method
        self.path = path
        self.statusCode = statusCode
    }
}

public enum LANAddressResolver {
    public static func wifiIPv4Addresses() -> [String] {
        var addresses: [(name: String, ip: String)] = []
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let first = ifaddrPointer else { return [] }
        defer { freeifaddrs(ifaddrPointer) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_RUNNING) != 0, (flags & IFF_LOOPBACK) == 0 else {
                continue
            }
            guard let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }
            let name = String(cString: current.pointee.ifa_name)
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            if result == 0 {
                let bytes = hostname.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
                let ip = String(decoding: bytes, as: UTF8.self)
                if !ip.hasPrefix("169.254.") {
                    addresses.append((name, ip))
                }
            }
        }
        // Prioritize Wi-Fi (en0) and Ethernet (en1..enN)
        addresses.sort { lhs, rhs in
            if lhs.name == "en0" && rhs.name != "en0" { return true }
            if rhs.name == "en0" && lhs.name != "en0" { return false }
            if lhs.name.hasPrefix("en") && !rhs.name.hasPrefix("en") { return true }
            if rhs.name.hasPrefix("en") && !lhs.name.hasPrefix("en") { return false }
            return lhs.name < rhs.name
        }
        var seen = Set<String>()
        return addresses.map(\.ip).filter { seen.insert($0).inserted }
    }
}

public enum WebReaderServerError: Error, LocalizedError {
    case invalidPort(Int)
    case startFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPort(let port): "端口号无效：\(port)（需在 1024–65535 之间）"
        case .startFailed(let reason): "启动 Web 服务失败：\(reason)"
        }
    }
}

/// Native LAN HTTP server built on Apple's `Network.framework` (`NWListener`).
/// Serves the Desktop Web Reader UI, Legado-compatible bookshelf/chapter/content/progress endpoints,
/// online book search, and Wi-Fi local book upload (`/addLocalBook`).
public final class WebReaderServer: @unchecked Sendable {
    public struct Dependencies: Sendable {
        public let database: LegadoDatabase
        public let localBooksDirectory: URL
        public let chapterCache: ChapterContentCache
        public let networkBookService: NetworkBookService
        public let bookSearchService: BookSearchService
        public let localBookService: LocalBookService
        public let imageLoader: ChapterImageLoader
        public let configStoreURL: URL

        public init(
            database: LegadoDatabase,
            localBooksDirectory: URL,
            chapterCache: ChapterContentCache = .live(),
            networkBookService: NetworkBookService = .init(),
            bookSearchService: BookSearchService = .init(),
            localBookService: LocalBookService = .live(),
            imageLoader: ChapterImageLoader = .init(),
            configStoreURL: URL? = nil
        ) {
            self.database = database
            self.localBooksDirectory = localBooksDirectory
            self.chapterCache = chapterCache
            self.networkBookService = networkBookService
            self.bookSearchService = bookSearchService
            self.localBookService = localBookService
            self.imageLoader = imageLoader
            self.configStoreURL = configStoreURL ?? localBooksDirectory
                .deletingLastPathComponent()
                .appendingPathComponent("web_read_config.json")
        }
    }

    private let dependencies: Dependencies
    private let queue = DispatchQueue(label: "vip.huancaixi.legado.webreader", qos: .userInitiated)
    private let lock = NSLock()
    private var listener: NWListener?
    private var activePort: UInt16 = 0

    public var onRequestLogged: (@Sendable (WebServerLogEntry) -> Void)?
    public var onBookshelfMutated: (@Sendable () -> Void)?

    public var listeningPort: UInt16 {
        lock.lock()
        defer { lock.unlock() }
        return activePort
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return listener != nil
    }

    public init(dependencies: Dependencies) {
        self.dependencies = dependencies
    }

    deinit {
        stop()
    }

    /// Starts the HTTP listener on `port` (pass `0` for an OS-assigned ephemeral port in tests).
    @discardableResult
    public func start(port: UInt16 = 1122) async throws -> UInt16 {
        stop()
        if port != 0 && port < 1024 {
            throw WebReaderServerError.invalidPort(Int(port))
        }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let nwListener: NWListener
        if port == 0 {
            nwListener = try NWListener(using: params)
        } else if let endpointPort = NWEndpoint.Port(rawValue: port) {
            nwListener = try NWListener(using: params, on: endpointPort)
        } else {
            throw WebReaderServerError.invalidPort(Int(port))
        }

        return try await withCheckedThrowingContinuation { continuation in
            let stateLock = NSLock()
            nonisolated(unsafe) var resumed = false
            let finish: @Sendable (Result<UInt16, Error>) -> Void = { result in
                stateLock.lock()
                defer { stateLock.unlock() }
                guard !resumed else { return }
                resumed = true
                continuation.resume(with: result)
            }

            nwListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    let bound = nwListener.port?.rawValue ?? port
                    self?.lock.lock()
                    self?.listener = nwListener
                    self?.activePort = bound
                    self?.lock.unlock()
                    finish(.success(bound))
                case .failed(let error):
                    nwListener.cancel()
                    finish(.failure(WebReaderServerError.startFailed(error.localizedDescription)))
                case .cancelled:
                    finish(.failure(WebReaderServerError.startFailed("监听已取消")))
                default:
                    break
                }
            }

            nwListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            nwListener.start(queue: queue)
        }
    }

    public func stop() {
        lock.lock()
        let current = listener
        listener = nil
        activePort = 0
        lock.unlock()
        current?.stateUpdateHandler = nil
        current?.newConnectionHandler = nil
        current?.cancel()
    }

    // MARK: - Connection & HTTP/1.1 Framing

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveLoop(connection: connection, buffer: Data())
    }

    private func receiveLoop(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var accumulated = buffer
            if let data, !data.isEmpty {
                accumulated.append(data)
            }

            // Guard against unbounded memory abuse (> 256 MB)
            if accumulated.count > 256 * 1024 * 1024 {
                self.sendResponse(
                    .text(statusCode: 413, reason: "Payload Too Large", body: "文件过大"),
                    origin: nil,
                    on: connection
                )
                return
            }

            if let parsed = Self.tryParseHTTPRequest(accumulated) {
                Task { [weak self] in
                    guard let self else {
                        connection.cancel()
                        return
                    }
                    let response = await self.route(parsed)
                    self.onRequestLogged?(WebServerLogEntry(
                        method: parsed.method,
                        path: parsed.path,
                        statusCode: response.statusCode
                    ))
                    self.sendResponse(response, origin: parsed.headers["origin"], on: connection)
                }
                return
            }

            if error != nil || isComplete {
                connection.cancel()
                return
            }

            self.receiveLoop(connection: connection, buffer: accumulated)
        }
    }

    private func sendResponse(_ response: HTTPServerResponse, origin: String?, on connection: NWConnection) {
        var headerLines = [
            "HTTP/1.1 \(response.statusCode) \(response.reason)",
            "Content-Type: \(response.contentType)",
            "Content-Length: \(response.body.count)",
            "Access-Control-Allow-Origin: \(origin?.isEmpty == false ? origin! : "*")",
            "Access-Control-Allow-Methods: GET, POST, OPTIONS",
            "Access-Control-Allow-Headers: Content-Type, Authorization",
            "Cache-Control: no-cache",
            "Connection: close"
        ]
        for (k, v) in response.extraHeaders {
            headerLines.append("\(k): \(v)")
        }
        var payload = Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        payload.append(response.body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - Routing

    private func route(_ request: ParsedHTTPRequest) async -> HTTPServerResponse {
        if request.method == "OPTIONS" {
            return HTTPServerResponse(statusCode: 204, reason: "No Content", contentType: "text/plain; charset=utf-8", body: Data())
        }

        switch (request.method, request.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            return HTTPServerResponse(
                statusCode: 200,
                reason: "OK",
                contentType: "text/html; charset=utf-8",
                body: WebReaderFrontend.htmlData
            )
        case ("GET", "/favicon.ico"):
            return HTTPServerResponse(statusCode: 204, reason: "No Content", contentType: "image/x-icon", body: Data())

        case ("GET", "/getBookshelf"):
            return await handleGetBookshelf()

        case ("GET", "/getChapterList"):
            return await handleGetChapterList(query: request.query, forceRefresh: false)

        case ("GET", "/refreshToc"):
            return await handleGetChapterList(query: request.query, forceRefresh: true)

        case ("GET", "/getBookContent"):
            return await handleGetBookContent(query: request.query)

        case ("GET", "/cover"):
            return await handleGetCover(query: request.query)

        case ("GET", "/image"):
            return await handleGetImage(query: request.query)

        case ("GET", "/getReadConfig"):
            return handleGetReadConfig()

        case ("POST", "/saveReadConfig"):
            return handleSaveReadConfig(body: request.body)

        case ("POST", "/saveBookProgress"):
            return await handleSaveBookProgress(body: request.body)

        case ("POST", "/saveBook"):
            return await handleSaveBook(body: request.body)

        case ("POST", "/deleteBook"):
            return await handleDeleteBook(body: request.body)

        case ("GET", "/searchBook"):
            return await handleSearchBook(query: request.query)

        case ("POST", "/addLocalBook"):
            return await handleAddLocalBook(request: request)

        default:
            return .returnDataError("未找到接口：\(request.path)", statusCode: 404)
        }
    }

    // MARK: - API Handlers

    private func handleGetBookshelf() async -> HTTPServerResponse {
        do {
            let repo = SQLiteBookRepository(database: dependencies.database)
            let books = try await repo.load().sorted { lhs, rhs in
                if lhs.durChapterTime != rhs.durChapterTime {
                    return lhs.durChapterTime > rhs.durChapterTime
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return .returnDataSuccess(books)
        } catch {
            return .returnDataError(error.localizedDescription)
        }
    }

    private func handleGetChapterList(query: [String: String], forceRefresh: Bool) async -> HTTPServerResponse {
        guard let bookURL = query["url"]?.trimmingCharacters(in: .whitespacesAndNewlines), !bookURL.isEmpty else {
            return .returnDataError("参数 url 不能为空")
        }
        do {
            let bookRepo = SQLiteBookRepository(database: dependencies.database)
            let chapterRepo = SQLiteBookChapterRepository(database: dependencies.database)
            guard var book = try await bookRepo.load().first(where: { $0.bookUrl == bookURL }) else {
                return .returnDataError("未在书架找到对应书籍")
            }
            if !forceRefresh {
                let stored = try await chapterRepo.load(bookURL: bookURL)
                if !stored.isEmpty {
                    return .returnDataSuccess(stored)
                }
            }

            let chapters: [BookChapter]
            if book.origin == "local" {
                let report = try dependencies.localBookService.loadChapters(book: book)
                chapters = report.chapters
            } else {
                let sourceRepo = SQLiteBookSourceRepository(database: dependencies.database)
                guard let source = try await sourceRepo.load().first(where: { $0.bookSourceUrl == book.origin }) else {
                    return .returnDataError("未找到对应书源，请在手机端换源")
                }
                if book.tocUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let searchBook = SearchBook(
                        bookURL: book.bookUrl,
                        origin: book.origin,
                        originName: book.originName,
                        type: book.type,
                        name: book.name,
                        author: book.author
                    )
                    let infoReport = await dependencies.networkBookService.loadDetail(searchBook: searchBook, source: source)
                    if !infoReport.book.tocUrl.isEmpty {
                        book.tocUrl = infoReport.book.tocUrl
                    }
                    if let cover = infoReport.book.coverUrl, book.coverUrl == nil { book.coverUrl = cover }
                    if let intro = infoReport.book.intro, book.intro == nil { book.intro = intro }
                }
                let tocReport = await dependencies.networkBookService.loadChapters(book: book, source: source)
                guard !tocReport.chapters.isEmpty else {
                    let reason = tocReport.diagnostics.first?.message ?? "目录加载失败"
                    return .returnDataError(reason)
                }
                chapters = tocReport.chapters
            }

            book.totalChapterNum = chapters.count
            book.latestChapterTitle = chapters.last?.title
            try await chapterRepo.save(chapters, bookURL: book.bookUrl)
            var allBooks = try await bookRepo.load()
            if let idx = allBooks.firstIndex(where: { $0.bookUrl == book.bookUrl }) {
                allBooks[idx] = book
                try await bookRepo.save(allBooks)
            }
            return .returnDataSuccess(chapters)
        } catch {
            return .returnDataError(error.localizedDescription)
        }
    }

    private func handleGetBookContent(query: [String: String]) async -> HTTPServerResponse {
        guard let bookURL = query["url"]?.trimmingCharacters(in: .whitespacesAndNewlines), !bookURL.isEmpty else {
            return .returnDataError("参数 url 不能为空")
        }
        guard let indexStr = query["index"], let index = Int(indexStr) else {
            return .returnDataError("参数 index 无效")
        }
        do {
            let bookRepo = SQLiteBookRepository(database: dependencies.database)
            let chapterRepo = SQLiteBookChapterRepository(database: dependencies.database)
            let replaceFileURL = dependencies.localBooksDirectory
                .deletingLastPathComponent()
                .appendingPathComponent("replace-rules.json")
            let replaceRepo = FileReplaceRuleRepository(fileURL: replaceFileURL)
            guard let book = try await bookRepo.load().first(where: { $0.bookUrl == bookURL }) else {
                return .returnDataError("未在书架找到对应书籍")
            }
            var chapters = try await chapterRepo.load(bookURL: bookURL)
            if chapters.isEmpty, book.origin == "local" {
                chapters = try dependencies.localBookService.loadChapters(book: book).chapters
                if !chapters.isEmpty {
                    try await chapterRepo.save(chapters, bookURL: bookURL)
                }
            }
            guard let chapter = chapters.first(where: { $0.index == index }) ?? (chapters.indices.contains(index) ? chapters[index] : nil) else {
                return .returnDataError("未找到第 \(index + 1) 章")
            }

            let rawContent: String
            if book.origin == "local" {
                let report = try dependencies.localBookService.loadContent(book: book, chapter: chapter)
                rawContent = report.content
            } else if let cached = try? await dependencies.chapterCache.load(bookURL: bookURL, chapterURL: chapter.url),
                      !cached.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                rawContent = cached.content + (cached.supplementalContent.map { "\n" + $0 } ?? "")
            } else {
                let sourceRepo = SQLiteBookSourceRepository(database: dependencies.database)
                guard let source = try await sourceRepo.load().first(where: { $0.bookSourceUrl == book.origin }) else {
                    return .returnDataError("未找到对应书源")
                }
                let nextURL = chapters.first(where: { $0.index == chapter.index + 1 })?.url
                let report = await dependencies.networkBookService.loadContent(
                    book: book,
                    chapter: chapter,
                    source: source,
                    nextChapterURL: nextURL
                )
                guard !report.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    let msg = report.diagnostics.first?.message ?? "书源未返回正文"
                    return .returnDataError(msg)
                }
                rawContent = report.content
                let cacheEntry = CachedChapterContent(
                    bookURL: book.bookUrl,
                    chapterURL: chapter.url,
                    title: report.title ?? chapter.title,
                    content: report.content
                )
                try? await dependencies.chapterCache.save(cacheEntry)
            }

            let rules = (try? await replaceRepo.load()) ?? []
            let activeRules = book.readConfig?.useReplaceRule == false ? [] : rules
            let convertMode = ChineseConvertMode(rawValue: UserDefaults.standard.integer(forKey: "chineseConverterType")) ?? .off
            let processed = ContentSanitizer().process(
                book: book,
                chapter: chapter,
                content: rawContent,
                rules: activeRules,
                chineseConvertMode: convertMode
            )
            return .returnDataSuccess(processed.content)
        } catch {
            return .returnDataError(error.localizedDescription)
        }
    }

    private func handleGetCover(query: [String: String]) async -> HTTPServerResponse {
        if let bookURL = query["url"], let fileURL = URL(string: bookURL), fileURL.isFileURL {
            if let data = try? dependencies.localBookService.loadCover(at: fileURL), !data.isEmpty {
                return HTTPServerResponse(statusCode: 200, reason: "OK", contentType: Self.sniffImageMime(data), body: data)
            }
        }
        if let path = query["path"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !path.isEmpty {
            if let bookURL = query["url"],
               let book = try? await SQLiteBookRepository(database: dependencies.database).load().first(where: { $0.bookUrl == bookURL }),
               let source = try? await SQLiteBookSourceRepository(database: dependencies.database).load().first(where: { $0.bookSourceUrl == book.origin }),
               let data = try? await dependencies.imageLoader.loadCover(path, source: source, book: book),
               !data.isEmpty {
                return HTTPServerResponse(statusCode: 200, reason: "OK", contentType: Self.sniffImageMime(data), body: data)
            }
            if let url = URL(string: path),
               let scheme = url.scheme?.lowercased(),
               ["http", "https"].contains(scheme) {
                var req = URLRequest(url: url)
                req.timeoutInterval = 12
                if let (data, resp) = try? await URLSession.shared.data(for: req), !data.isEmpty {
                    let mime = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? Self.sniffImageMime(data)
                    return HTTPServerResponse(statusCode: 200, reason: "OK", contentType: mime, body: data)
                }
            }
        }
        return HTTPServerResponse(statusCode: 404, reason: "Not Found", contentType: "text/plain; charset=utf-8", body: Data())
    }

    private func handleGetImage(query: [String: String]) async -> HTTPServerResponse {
        guard let bookURL = query["url"], let path = query["path"], !path.isEmpty else {
            return HTTPServerResponse(statusCode: 400, reason: "Bad Request", contentType: "text/plain; charset=utf-8", body: Data())
        }
        do {
            let bookRepo = SQLiteBookRepository(database: dependencies.database)
            guard let book = try await bookRepo.load().first(where: { $0.bookUrl == bookURL }) else {
                return HTTPServerResponse(statusCode: 404, reason: "Not Found", contentType: "text/plain; charset=utf-8", body: Data())
            }
            let sourceRepo = SQLiteBookSourceRepository(database: dependencies.database)
            let source = (try? await sourceRepo.load().first(where: { $0.bookSourceUrl == book.origin }))
                ?? BookSource(bookSourceUrl: book.origin, bookSourceName: book.originName)
            let chapter = BookChapter(url: book.bookUrl, title: book.durChapterTitle ?? book.name, bookUrl: book.bookUrl, index: book.durChapterIndex)
            let data = try await dependencies.imageLoader.load(path, source: source, book: book, chapter: chapter)
            return HTTPServerResponse(statusCode: 200, reason: "OK", contentType: Self.sniffImageMime(data), body: data)
        } catch {
            return HTTPServerResponse(statusCode: 404, reason: "Not Found", contentType: "text/plain; charset=utf-8", body: Data())
        }
    }

    private func handleGetReadConfig() -> HTTPServerResponse {
        guard let data = try? Data(contentsOf: dependencies.configStoreURL),
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty else {
            return .returnDataError("没有配置")
        }
        return .returnDataSuccess(text)
    }

    private func handleSaveReadConfig(body: Data) -> HTTPServerResponse {
        do {
            try FileManager.default.createDirectory(
                at: dependencies.configStoreURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try body.write(to: dependencies.configStoreURL, options: .atomic)
            return .returnDataSuccess("")
        } catch {
            return .returnDataError(error.localizedDescription)
        }
    }

    private func handleSaveBookProgress(body: Data) async -> HTTPServerResponse {
        struct ProgressPayload: Decodable {
            var bookUrl: String?
            var name: String?
            var author: String?
            var durChapterIndex: Int
            var durChapterPos: Int?
            var durChapterTitle: String?
            var durChapterTime: Int64?
        }
        guard let payload = try? JSONDecoder().decode(ProgressPayload.self, from: body) else {
            return .returnDataError("进度格式无效")
        }
        do {
            let repo = SQLiteBookRepository(database: dependencies.database)
            var books = try await repo.load()
            let idx = books.firstIndex(where: { candidate in
                if let url = payload.bookUrl, !url.isEmpty, candidate.bookUrl == url {
                    return true
                }
                if let name = payload.name, !name.isEmpty,
                   candidate.name == name,
                   (payload.author == nil || candidate.author == payload.author) {
                    return true
                }
                return false
            })
            guard let idx else {
                return .returnDataError("未在书架找到对应书籍")
            }
            books[idx].durChapterIndex = max(0, payload.durChapterIndex)
            if let pos = payload.durChapterPos { books[idx].durChapterPos = max(0, pos) }
            if let title = payload.durChapterTitle { books[idx].durChapterTitle = title }
            books[idx].durChapterTime = payload.durChapterTime ?? Int64(Date().timeIntervalSince1970 * 1000)
            try await repo.save(books)
            onBookshelfMutated?()
            return .returnDataSuccess("")
        } catch {
            return .returnDataError(error.localizedDescription)
        }
    }

    private func handleSaveBook(body: Data) async -> HTTPServerResponse {
        guard var incoming = try? JSONDecoder().decode(Book.self, from: body),
              !incoming.bookUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .returnDataError("书籍数据格式无效")
        }
        do {
            let repo = SQLiteBookRepository(database: dependencies.database)
            var books = try await repo.load()
            incoming.durChapterTime = Int64(Date().timeIntervalSince1970 * 1000)
            if let idx = books.firstIndex(where: { $0.bookUrl == incoming.bookUrl }) {
                books[idx] = incoming
            } else {
                books.append(incoming)
            }
            try await repo.save(books)
            onBookshelfMutated?()
            return .returnDataSuccess("")
        } catch {
            return .returnDataError(error.localizedDescription)
        }
    }

    private func handleDeleteBook(body: Data) async -> HTTPServerResponse {
        struct DeletePayload: Decodable {
            var bookUrl: String?
            var name: String?
            var author: String?
        }
        guard let payload = try? JSONDecoder().decode(DeletePayload.self, from: body) else {
            return .returnDataError("删除参数格式无效")
        }
        do {
            let repo = SQLiteBookRepository(database: dependencies.database)
            let chapterRepo = SQLiteBookChapterRepository(database: dependencies.database)
            var books = try await repo.load()
            let removed = books.filter { candidate in
                if let url = payload.bookUrl, !url.isEmpty { return candidate.bookUrl == url }
                if let name = payload.name, !name.isEmpty {
                    return candidate.name == name && (payload.author == nil || candidate.author == payload.author)
                }
                return false
            }
            books.removeAll { candidate in removed.contains(where: { $0.bookUrl == candidate.bookUrl }) }
            try await repo.save(books)
            for item in removed {
                try? await chapterRepo.remove(bookURL: item.bookUrl)
            }
            onBookshelfMutated?()
            return .returnDataSuccess("")
        } catch {
            return .returnDataError(error.localizedDescription)
        }
    }

    private func handleSearchBook(query: [String: String]) async -> HTTPServerResponse {
        guard let keyword = query["key"]?.trimmingCharacters(in: .whitespacesAndNewlines), !keyword.isEmpty else {
            return .returnDataError("搜索关键词不能为空")
        }
        do {
            let sourceRepo = SQLiteBookSourceRepository(database: dependencies.database)
            let enabledSources = try await sourceRepo.load().filter { $0.enabled && !($0.searchUrl?.isEmpty ?? true) }
            guard !enabledSources.isEmpty else {
                return .returnDataError("手机端暂无已启用的搜索书源")
            }
            var accumulator = BookSearchAccumulator()
            let limitedSources = Array(enabledSources.prefix(24))
            for await outcome in dependencies.bookSearchService.searchOutcomes(keyword: keyword, page: 1, sources: limitedSources) {
                if !outcome.books.isEmpty {
                    accumulator.add(outcome.books)
                }
            }
            let results = accumulator.results(keyword: keyword)
            struct WebSearchBookDTO: Encodable {
                let bookUrl: String
                let name: String
                let author: String
                let origin: String
                let originName: String
                let coverUrl: String?
                let intro: String?
                let kind: String?
                let wordCount: String?
                let latestChapterTitle: String?
                let type: Int
            }
            let dtos = results.map {
                WebSearchBookDTO(
                    bookUrl: $0.bookURL,
                    name: $0.name,
                    author: $0.author,
                    origin: $0.origin,
                    originName: $0.originName,
                    coverUrl: $0.coverURL,
                    intro: $0.intro,
                    kind: $0.kind,
                    wordCount: $0.wordCount,
                    latestChapterTitle: $0.latestChapterTitle,
                    type: $0.type
                )
            }
            return .returnDataSuccess(dtos)
        } catch {
            return .returnDataError(error.localizedDescription)
        }
    }

    private func handleAddLocalBook(request: ParsedHTTPRequest) async -> HTTPServerResponse {
        guard let contentType = request.headers["content-type"],
              let boundary = Self.extractMultipartBoundary(from: contentType) else {
            return .returnDataError("需要 multipart/form-data 上传格式")
        }
        let parts = Self.parseMultipartFormData(body: request.body, boundary: boundary)
        guard let filePart = parts.first(where: { $0.name == "fileData" }) ?? parts.first(where: { $0.filename != nil }) else {
            return .returnDataError("缺少 fileData 文件内容")
        }
        let rawName = parts.first(where: { $0.name == "fileName" })
            .flatMap { String(data: $0.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            ?? filePart.filename
            ?? "uploaded.txt"
        let cleanFileName = URL(fileURLWithPath: rawName).lastPathComponent
        guard !cleanFileName.isEmpty else {
            return .returnDataError("文件名无效")
        }

        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("legado-web-upload-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        do {
            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            let stagedFile = stagingDir.appendingPathComponent(cleanFileName)
            try filePart.data.write(to: stagedFile, options: .atomic)
            guard LocalBookService.supports(stagedFile) else {
                return .returnDataError(LocalBookError.unsupportedFormat.localizedDescription)
            }

            let fileService = LocalFileService(directory: dependencies.localBooksDirectory)
            let filesToImport: [URL]
            if stagedFile.pathExtension.lowercased() == "zip",
               case .bookArchive = try ComicArchiveBook.classify(url: stagedFile) {
                let unpackDir = stagingDir.appendingPathComponent("unpacked", isDirectory: true)
                filesToImport = try ComicArchiveBook.extractInnerBooks(from: stagedFile, into: unpackDir)
            } else {
                filesToImport = [stagedFile]
            }

            let configRepo = SQLiteConfigurationRepository(database: dependencies.database)
            let bookRepo = SQLiteBookRepository(database: dependencies.database)
            let chapterRepo = SQLiteBookChapterRepository(database: dependencies.database)
            let storedRules = (try? await configRepo.loadTxtTocRules()) ?? []
            let localService: LocalBookService
            if storedRules.isEmpty {
                localService = dependencies.localBookService
            } else {
                localService = (try? await dependencies.localBookService.usingStoredTocRules(from: configRepo))
                    ?? dependencies.localBookService
            }

            var books = try await bookRepo.load()
            var chaptersToSave: [(bookURL: String, chapters: [BookChapter])] = []
            for sourceURL in filesToImport {
                let stored = try await fileService.importFile(from: sourceURL)
                do {
                    let report = try localService.openFile(at: stored)
                    var book = report.book
                    book.durChapterTime = Int64(Date().timeIntervalSince1970 * 1000)
                    books.removeAll { $0.bookUrl == book.bookUrl }
                    books.append(book)
                    chaptersToSave.append((book.bookUrl, report.chapters))
                } catch {
                    if let trash = try? await fileService.stageRemoval(stored) {
                        try? await fileService.finishRemoval(trash)
                    }
                    throw error
                }
            }
            try await bookRepo.save(books)
            for item in chaptersToSave {
                try await chapterRepo.save(item.chapters, bookURL: item.bookURL)
            }
            onBookshelfMutated?()
            return .returnDataSuccess(true)
        } catch {
            return .returnDataError("保存书籍失败：\(error.localizedDescription)")
        }
    }

    // MARK: - HTTP & Multipart Parsers

    private struct ParsedHTTPRequest {
        let method: String
        let path: String
        let query: [String: String]
        let headers: [String: String]
        let body: Data
    }

    private struct MultipartPart {
        let name: String
        let filename: String?
        let data: Data
    }

    private static func tryParseHTTPRequest(_ buffer: Data) -> ParsedHTTPRequest? {
        let separator = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n
        guard let headerEndRange = buffer.range(of: separator) else { return nil }
        let headerData = buffer.subdata(in: buffer.startIndex..<headerEndRange.lowerBound)
        guard let headerText = String(data: headerData, encoding: .utf8)
                ?? String(data: headerData, encoding: .isoLatin1) else { return nil }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let val = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers[key] = val
        }

        let bodyStart = headerEndRange.upperBound
        let contentLength = headers["content-length"].flatMap { Int($0) } ?? 0
        let availableBodyCount = buffer.count - bodyStart
        guard availableBodyCount >= contentLength else { return nil }

        let body = contentLength > 0
            ? buffer.subdata(in: bodyStart..<(bodyStart + contentLength))
            : Data()

        let components = URLComponents(string: "http://localhost" + rawTarget)
        let path = components?.path.isEmpty == false ? components!.path : "/"
        var query: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            query[item.name] = item.value ?? ""
        }
        return ParsedHTTPRequest(method: method, path: path, query: query, headers: headers, body: body)
    }

    private static func extractMultipartBoundary(from contentType: String) -> String? {
        for segment in contentType.split(separator: ";") {
            let trimmed = segment.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("boundary=") {
                var val = String(trimmed.dropFirst("boundary=".count))
                if val.hasPrefix("\""), val.hasSuffix("\""), val.count >= 2 {
                    val = String(val.dropFirst().dropLast())
                }
                return val.isEmpty ? nil : val
            }
        }
        return nil
    }

    private static func parseMultipartFormData(body: Data, boundary: String) -> [MultipartPart] {
        let delimiter = Data(("--" + boundary).utf8)
        let crlf = Data([0x0D, 0x0A])
        let headerSep = Data([0x0D, 0x0A, 0x0D, 0x0A])
        var results: [MultipartPart] = []

        var searchRange = body.startIndex..<body.endIndex
        guard var currentRange = body.range(of: delimiter, options: [], in: searchRange) else {
            return []
        }

        while true {
            var partStart = currentRange.upperBound
            // Closing boundary "--"
            if partStart + 2 <= body.endIndex,
               body[partStart] == 0x2D, body[partStart + 1] == 0x2D {
                break
            }
            if partStart + 2 <= body.endIndex,
               body[partStart] == 0x0D, body[partStart + 1] == 0x0A {
                partStart += 2
            }
            searchRange = partStart..<body.endIndex
            guard let nextBoundaryRange = body.range(of: delimiter, options: [], in: searchRange) else {
                break
            }
            var partEnd = nextBoundaryRange.lowerBound
            if partEnd >= partStart + 2, body.subdata(in: (partEnd - 2)..<partEnd) == crlf {
                partEnd -= 2
            }

            if let headerEnd = body.range(of: headerSep, options: [], in: partStart..<partEnd) {
                let rawHeaders = String(data: body.subdata(in: partStart..<headerEnd.lowerBound), encoding: .utf8) ?? ""
                let contentData = body.subdata(in: headerEnd.upperBound..<partEnd)
                var name = ""
                var filename: String?
                for line in rawHeaders.components(separatedBy: "\r\n") {
                    guard line.lowercased().hasPrefix("content-disposition:") else { continue }
                    if let nameMatch = regexCapture(pattern: #"name="([^"]+)""#, in: line) {
                        name = nameMatch
                    }
                    if let fileMatch = regexCapture(pattern: #"filename="([^"]*)""#, in: line) {
                        filename = fileMatch
                    }
                }
                if !name.isEmpty || filename != nil {
                    results.append(MultipartPart(name: name, filename: filename, data: contentData))
                }
            }
            currentRange = nextBoundaryRange
        }
        return results
    }

    private static func regexCapture(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }

    private static func sniffImageMime(_ data: Data) -> String {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if data.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if data.starts(with: [0x47, 0x49, 0x46]) { return "image/gif" }
        if data.count >= 12,
           String(data: data.subdata(in: 0..<4), encoding: .ascii) == "RIFF",
           String(data: data.subdata(in: 8..<12), encoding: .ascii) == "WEBP" {
            return "image/webp"
        }
        return "application/octet-stream"
    }
}

private struct HTTPServerResponse: Sendable {
    let statusCode: Int
    let reason: String
    let contentType: String
    let body: Data
    var extraHeaders: [String: String] = [:]

    static func text(statusCode: Int, reason: String, body: String) -> HTTPServerResponse {
        HTTPServerResponse(
            statusCode: statusCode,
            reason: reason,
            contentType: "text/plain; charset=utf-8",
            body: Data(body.utf8)
        )
    }

    private struct ReturnDataEnvelope<T: Encodable>: Encodable {
        let isSuccess: Bool
        let errorMsg: String
        let data: T?
    }

    static func returnDataSuccess<T: Encodable>(_ value: T) -> HTTPServerResponse {
        let envelope = ReturnDataEnvelope(isSuccess: true, errorMsg: "", data: value)
        let data = (try? JSONEncoder().encode(envelope)) ?? Data("{\"isSuccess\":true,\"errorMsg\":\"\"}".utf8)
        return HTTPServerResponse(
            statusCode: 200,
            reason: "OK",
            contentType: "application/json; charset=utf-8",
            body: data
        )
    }

    static func returnDataError(_ message: String, statusCode: Int = 200) -> HTTPServerResponse {
        let envelope = ReturnDataEnvelope<String>(isSuccess: false, errorMsg: message, data: nil)
        let data = (try? JSONEncoder().encode(envelope)) ?? Data("{\"isSuccess\":false,\"errorMsg\":\"error\"}".utf8)
        return HTTPServerResponse(
            statusCode: statusCode,
            reason: statusCode == 404 ? "Not Found" : "OK",
            contentType: "application/json; charset=utf-8",
            body: data
        )
    }
}
