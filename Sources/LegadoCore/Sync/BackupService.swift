import CommonCrypto
import CryptoKit
import Foundation
import Security
import ZIPFoundation

public struct RemoteBookProgress: Codable, Equatable, Sendable {
    public var name: String
    public var author: String
    public var durChapterIndex: Int
    public var durChapterPos: Int
    public var durChapterTime: Int64
    public var durChapterTitle: String?

    public init(
        name: String,
        author: String,
        durChapterIndex: Int,
        durChapterPos: Int,
        durChapterTime: Int64,
        durChapterTitle: String? = nil
    ) {
        self.name = name
        self.author = author
        self.durChapterIndex = durChapterIndex
        self.durChapterPos = durChapterPos
        self.durChapterTime = durChapterTime
        self.durChapterTitle = durChapterTitle
    }

    public init(book: Book) {
        self.name = book.name
        self.author = book.author
        self.durChapterIndex = book.durChapterIndex
        self.durChapterPos = book.durChapterPos
        self.durChapterTime = book.durChapterTime
        self.durChapterTitle = book.durChapterTitle
    }

    public static func fileName(name: String, author: String) -> String {
        let base = "\(name)_\(author)"
        let normalized = BackupFileNameSanitizer.normalize(base)
        let reservedReplaced = BackupFileNameSanitizer.replaceURLReserved(normalized)
        return "\(reservedReplaced).json"
    }
}

public struct BookProgressSyncReport: Equatable, Sendable {
    public var checkedCount: Int
    public var updatedBooks: [Book]
    public var skippedCount: Int

    public init(checkedCount: Int = 0, updatedBooks: [Book] = [], skippedCount: Int = 0) {
        self.checkedCount = checkedCount
        self.updatedBooks = updatedBooks
        self.skippedCount = skippedCount
    }
}

public struct BackupReport: Equatable, Sendable {
    public var books: Int = 0
    public var bookSources: Int = 0
    public var bookGroups: Int = 0
    public var bookmarks: Int = 0
    public var rssSources: Int = 0
    public var rssStars: Int = 0
    public var replaceRules: Int = 0
    public var readRecords: Int = 0
    public var searchKeywords: Int = 0
    public var ruleSubs: Int = 0
    public var txtTocRules: Int = 0
    public var httpTTS: Int = 0
    public var keyboardAssists: Int = 0
    public var dictRules: Int = 0
    public var servers: Int = 0
    public var archiveBytes: Int = 0

    public init() {}
}

public struct RestoreReport: Equatable, Sendable {
    public var books: Int = 0
    public var bookSources: Int = 0
    public var bookGroups: Int = 0
    public var bookmarks: Int = 0
    public var rssSources: Int = 0
    public var rssStars: Int = 0
    public var replaceRules: Int = 0
    public var readRecords: Int = 0
    public var searchKeywords: Int = 0
    public var ruleSubs: Int = 0
    public var txtTocRules: Int = 0
    public var httpTTS: Int = 0
    public var keyboardAssists: Int = 0
    public var dictRules: Int = 0
    public var servers: Int = 0
    public var restoredSettings: Bool = false
    public var warnings: [String] = []

    public init() {}
}

public struct RemoteBook: Hashable, Identifiable, Sendable {
    public let filename: String
    public let path: String
    public let size: Int64
    public let lastModified: Int64
    public let contentType: String
    public let isDirectory: Bool

    public var id: String { path }

    public var fileExtension: String {
        URL(fileURLWithPath: filename).pathExtension.lowercased()
    }

    public init(file: WebDAVFile) {
        self.filename = file.displayName
        self.path = file.url
        self.size = file.size
        self.lastModified = file.lastModified
        self.contentType = file.contentType
        self.isDirectory = file.isDirectory
    }
}

public enum BackupError: Error, LocalizedError, Equatable {
    case invalidArchive(String)
    case emptyBackup
    case webDAVNotConfigured

    public var errorDescription: String? {
        switch self {
        case .invalidArchive(let detail): "备份压缩包无效：\(detail)"
        case .emptyBackup: "备份包中未找到可恢复的数据文件"
        case .webDAVNotConfigured: "请先配置 WebDAV 服务器、账号和密码"
        }
    }
}

public enum BackupFileNameSanitizer {
    private static let invalidFileChars = CharacterSet(charactersIn: "\\/:*?\"<>|\n\r\t")
    private static let urlReservedChars = CharacterSet(charactersIn: "%#?&=+@;")

    public static func normalize(_ value: String) -> String {
        let cleaned = value.unicodeScalars.map { invalidFileChars.contains($0) ? "_" : String($0) }.joined()
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "unnamed" : trimmed
    }

    public static func replaceURLReserved(_ value: String) -> String {
        value.unicodeScalars.map { urlReservedChars.contains($0) ? "_" : String($0) }.joined()
    }
}

public final class BackupConfigurationStore: @unchecked Sendable {
    public static let shared = BackupConfigurationStore()
    public static let configKey = "legado.webdav.configuration.v1"
    public static let lastBackupKey = "legado.webdav.lastBackupTime.v1"
    private static let keychainService = "io.legado.ios.webdav"
    private static let keychainAccount = "default-password"

    private let defaults: UserDefaults
    private let useKeychain: Bool
    private var memoryPassword: String?

    public init(defaults: UserDefaults = .standard, useKeychain: Bool = true) {
        self.defaults = defaults
        self.useKeychain = useKeychain
    }

    private struct StoredMetadata: Codable {
        var url: String
        var account: String
        var subDirectory: String
        var deviceName: String
        var syncBookProgress: Bool
        var onlyLatestBackup: Bool
        var autoBackup: Bool
        var ignoreLocalBook: Bool
    }

    public var configuration: WebDAVConfiguration {
        guard let data = defaults.data(forKey: Self.configKey),
              let meta = try? JSONDecoder().decode(StoredMetadata.self, from: data) else {
            return WebDAVConfiguration()
        }
        let password = loadPassword() ?? ""
        return WebDAVConfiguration(
            url: meta.url,
            account: meta.account,
            password: password,
            subDirectory: meta.subDirectory,
            deviceName: meta.deviceName,
            syncBookProgress: meta.syncBookProgress,
            onlyLatestBackup: meta.onlyLatestBackup,
            autoBackup: meta.autoBackup,
            ignoreLocalBook: meta.ignoreLocalBook
        )
    }

    public func save(_ config: WebDAVConfiguration) {
        let meta = StoredMetadata(
            url: config.url,
            account: config.account,
            subDirectory: config.subDirectory,
            deviceName: config.deviceName,
            syncBookProgress: config.syncBookProgress,
            onlyLatestBackup: config.onlyLatestBackup,
            autoBackup: config.autoBackup,
            ignoreLocalBook: config.ignoreLocalBook
        )
        if let data = try? JSONEncoder().encode(meta) {
            defaults.set(data, forKey: Self.configKey)
        }
        savePassword(config.password)
    }

    public var lastBackupTime: Int64 {
        get { Int64(defaults.double(forKey: Self.lastBackupKey)) }
        set { defaults.set(Double(newValue), forKey: Self.lastBackupKey) }
    }

    private func loadPassword() -> String? {
        if !useKeychain { return memoryPassword }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return memoryPassword
        }
        return String(data: data, encoding: .utf8)
    }

    private func savePassword(_ password: String) {
        memoryPassword = password
        guard useKeychain else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount
        ]
        SecItemDelete(query as CFDictionary)
        guard !password.isEmpty else { return }
        var addQuery = query
        addQuery[kSecValueData as String] = Data(password.utf8)
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(addQuery as CFDictionary, nil)
    }
}

public struct RemoteBookService: Sendable {
    public static let supportedExtensions: Set<String> = [
        "txt", "epub", "pdf", "mobi", "azw3", "azw", "umd", "cbz", "zip", "rar", "7z"
    ]

    private let client: WebDAVClient

    public init(client: WebDAVClient = .init()) {
        self.client = client
    }

    public func listBooks(at url: String, authorization: WebDAVAuthorization) async throws -> [RemoteBook] {
        let files = try await client.listFiles(url: url, authorization: authorization)
        return files.compactMap { file in
            let book = RemoteBook(file: file)
            if book.isDirectory || Self.supportedExtensions.contains(book.fileExtension) {
                return book
            }
            return nil
        }.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.filename.localizedStandardCompare(rhs.filename) == .orderedAscending
        }
    }

    public func download(_ book: RemoteBook, authorization: WebDAVAuthorization) async throws -> URL {
        let data = try await client.download(url: book.path, authorization: authorization)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("legado-remote-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let safeName = BackupFileNameSanitizer.normalize(book.filename)
        let destination = directory.appendingPathComponent(safeName)
        try data.write(to: destination, options: .atomic)
        return destination
    }

    public func upload(
        localFileURL: URL,
        fileName: String,
        toDirectory directoryURL: String,
        authorization: WebDAVAuthorization
    ) async throws -> String {
        let data = try Data(contentsOf: localFileURL, options: .mappedIfSafe)
        let base = directoryURL.hasSuffix("/") ? directoryURL : directoryURL + "/"
        let safeName = BackupFileNameSanitizer.normalize(fileName)
        let encoded = safeName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? safeName
        let destination = base + encoded
        try await client.upload(data: data, to: destination, contentType: "application/octet-stream", authorization: authorization)
        return destination
    }

    public func delete(_ book: RemoteBook, authorization: WebDAVAuthorization) async throws {
        try await client.delete(url: book.path, authorization: authorization)
    }
}

public struct BackupService: Sendable {
    private let database: LegadoDatabase
    private let replaceRuleRepository: any ReplaceRuleRepository
    private let settingsStore: ApplicationSettingsStore
    private let client: WebDAVClient

    public init(
        database: LegadoDatabase,
        replaceRuleRepository: any ReplaceRuleRepository,
        settingsStore: ApplicationSettingsStore = .shared,
        client: WebDAVClient = .init()
    ) {
        self.database = database
        self.replaceRuleRepository = replaceRuleRepository
        self.settingsStore = settingsStore
        self.client = client
    }

    public static func live(transport: any HTTPTransport = URLSessionHTTPTransport.shared) throws -> BackupService {
        let database = try LegadoDatabase(url: LegadoDatabase.defaultURL())
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Legado", isDirectory: true)
        let replaceRepo = FileReplaceRuleRepository(fileURL: base.appendingPathComponent("replace-rules.json"))
        return BackupService(
            database: database,
            replaceRuleRepository: replaceRepo,
            settingsStore: .shared,
            client: WebDAVClient(transport: transport)
        )
    }

    public static func defaultBackupFileName(config: WebDAVConfiguration, now: Date = Date()) -> String {
        if config.onlyLatestBackup {
            return "backup.zip"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let dateStr = formatter.string(from: now)
        let device = config.deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !device.isEmpty {
            return BackupFileNameSanitizer.normalize("backup\(dateStr)-\(device).zip")
        }
        return "backup\(dateStr).zip"
    }

    // MARK: - Local Archive Creation & Restoration

    public func createBackupArchive(includeSettings: Bool = true) async throws -> (data: Data, report: BackupReport) {
        let books = try await database.loadBooks()
        let bookmarks = try await database.loadBookmarks()
        let groups = try await database.loadBookGroups()
        let sources = try await database.loadBookSources()
        let rssSources = try await database.loadRssSources()
        let rssStars = try await database.loadRssStars()
        let replaceRules = try await replaceRuleRepository.load()
        let readRecords = try await database.loadReadRecords()
        let searchKeywords = try await database.loadSearchKeywords(order: .lastUseTime)
        let ruleSubs = try await database.loadRuleSubs()
        let txtTocRules = try await database.loadTxtTocRules()
        let httpTTS = try await database.loadHttpTTS()
        let keyboardAssists = try await database.loadKeyboardAssists()
        let dictRules = try await database.loadDictRules()
        let servers = try await database.loadServers()

        var report = BackupReport()
        report.books = books.count
        report.bookmarks = bookmarks.count
        report.bookGroups = groups.count
        report.bookSources = sources.count
        report.rssSources = rssSources.count
        report.rssStars = rssStars.count
        report.replaceRules = replaceRules.count
        report.readRecords = readRecords.count
        report.searchKeywords = searchKeywords.count
        report.ruleSubs = ruleSubs.count
        report.txtTocRules = txtTocRules.count
        report.httpTTS = httpTTS.count
        report.keyboardAssists = keyboardAssists.count
        report.dictRules = dictRules.count
        report.servers = servers.count

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        var files: [(String, Data)] = [
            ("bookshelf.json", try encoder.encode(books)),
            ("bookmark.json", try encoder.encode(bookmarks)),
            ("bookGroup.json", try encoder.encode(groups)),
            ("bookSource.json", try encoder.encode(sources)),
            ("rssSources.json", try encoder.encode(rssSources)),
            ("rssStar.json", try encoder.encode(rssStars)),
            ("replaceRule.json", try encoder.encode(replaceRules)),
            ("readRecord.json", try encoder.encode(readRecords)),
            ("searchHistory.json", try encoder.encode(searchKeywords)),
            ("sourceSub.json", try encoder.encode(ruleSubs)),
            ("txtTocRule.json", try encoder.encode(txtTocRules)),
            ("httpTTS.json", try encoder.encode(httpTTS)),
            ("keyboardAssists.json", try encoder.encode(keyboardAssists)),
            ("dictRule.json", try encoder.encode(dictRules)),
            ("servers.json", try encoder.encode(servers))
        ]
        if includeSettings {
            files.append(("iosSettings.json", try encoder.encode(settingsStore.settings)))
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("legado-backup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let zipURL = tempDir.appendingPathComponent("backup.zip")
        let archive = try Archive(url: zipURL, accessMode: .create)
        for (name, content) in files {
            try archive.addEntry(with: name, type: .file, uncompressedSize: Int64(content.count), compressionMethod: .deflate) { position, size in
                let start = Int(position)
                let end = min(start + size, content.count)
                return content.subdata(in: start..<end)
            }
        }
        let archiveData = try Data(contentsOf: zipURL)
        report.archiveBytes = archiveData.count
        return (archiveData, report)
    }

    public func restoreBackupArchive(
        _ data: Data,
        ignoreLocalBook: Bool = false,
        backupPassword: String = ""
    ) async throws -> RestoreReport {
        guard !data.isEmpty else { throw BackupError.invalidArchive("文件为空") }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("legado-restore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let zipURL = tempDir.appendingPathComponent("restore.zip")
        try data.write(to: zipURL, options: .atomic)

        let archive: Archive
        do {
            archive = try Archive(url: zipURL, accessMode: .read)
        } catch {
            throw BackupError.invalidArchive(error.localizedDescription)
        }

        var entries: [String: Data] = [:]
        for entry in archive where entry.type == .file {
            let fileName = URL(fileURLWithPath: entry.path).lastPathComponent
            var buffer = Data()
            _ = try archive.extract(entry) { chunk in
                buffer.append(chunk)
            }
            entries[fileName] = buffer
        }

        var report = RestoreReport()
        var recognizedAny = false
        let decoder = JSONDecoder()

        if let raw = entries["bookshelf.json"] {
            recognizedAny = true
            do {
                let incoming = try decoder.decode([Book].self, from: raw)
                let existing = try await database.loadBooks()
                var merged = existing
                var indexByURL = Dictionary(uniqueKeysWithValues: merged.enumerated().map { ($1.bookUrl, $0) })
                var count = 0
                for book in incoming {
                    let isLocal = book.origin == "local" || book.origin.hasPrefix("loc_book")
                    if ignoreLocalBook && isLocal { continue }
                    if let idx = indexByURL[book.bookUrl] {
                        merged[idx] = book
                    } else {
                        indexByURL[book.bookUrl] = merged.count
                        merged.append(book)
                    }
                    count += 1
                }
                try await database.replaceBooks(merged)
                report.books = count
            } catch {
                report.warnings.append("恢复书架失败：\(error.localizedDescription)")
            }
        }

        if let raw = entries["bookmark.json"] {
            recognizedAny = true
            do {
                let incoming = try decoder.decode([Bookmark].self, from: raw)
                let existing = try await database.loadBookmarks()
                var map = Dictionary(uniqueKeysWithValues: existing.map { ($0.time, $0) })
                for item in incoming { map[item.time] = item }
                try await database.replaceBookmarks(Array(map.values).sorted { $0.time > $1.time })
                report.bookmarks = incoming.count
            } catch {
                report.warnings.append("恢复书签失败：\(error.localizedDescription)")
            }
        }

        if let raw = entries["bookGroup.json"] {
            recognizedAny = true
            do {
                let incoming = try decoder.decode([BookGroup].self, from: raw)
                let existing = try await database.loadBookGroups()
                var map = Dictionary(uniqueKeysWithValues: existing.map { ($0.groupId, $0) })
                for item in incoming { map[item.groupId] = item }
                try await database.replaceBookGroups(Array(map.values).sorted { $0.order < $1.order })
                report.bookGroups = incoming.count
            } catch {
                report.warnings.append("恢复分组失败：\(error.localizedDescription)")
            }
        }

        if let raw = entries["bookSource.json"] {
            recognizedAny = true
            do {
                let incoming = try BookSourceImporter().decode(raw)
                let existing = try await database.loadBookSources()
                var merged = existing
                var indexByURL = Dictionary(uniqueKeysWithValues: merged.enumerated().map { ($1.bookSourceUrl, $0) })
                for source in incoming {
                    if let idx = indexByURL[source.bookSourceUrl] {
                        merged[idx] = source
                    } else {
                        indexByURL[source.bookSourceUrl] = merged.count
                        merged.append(source)
                    }
                }
                try await database.replaceBookSources(merged)
                report.bookSources = incoming.count
            } catch {
                report.warnings.append("恢复书源失败：\(error.localizedDescription)")
            }
        }

        if let raw = entries["rssSources.json"] {
            recognizedAny = true
            do {
                let incoming = try RSSSourceImporter().decode(raw).sources
                let existing = try await database.loadRssSources()
                let merged = try RSSSourceImporter().merge(incoming, into: existing)
                try await database.replaceRssSources(merged)
                report.rssSources = incoming.count
            } catch {
                report.warnings.append("恢复 RSS 源失败：\(error.localizedDescription)")
            }
        }

        if let raw = entries["rssStar.json"] {
            recognizedAny = true
            do {
                let incoming = try decoder.decode([RssStar].self, from: raw)
                let existing = try await database.loadRssStars()
                var map = Dictionary(uniqueKeysWithValues: existing.map { ("\($0.origin)|\($0.link)", $0) })
                for item in incoming { map["\(item.origin)|\(item.link)"] = item }
                try await database.replaceRssStars(Array(map.values))
                report.rssStars = incoming.count
            } catch {
                report.warnings.append("恢复 RSS 收藏失败：\(error.localizedDescription)")
            }
        }

        if let raw = entries["replaceRule.json"] {
            recognizedAny = true
            do {
                let incoming = try ReplaceRuleImporter().decode(raw)
                let existing = try await replaceRuleRepository.load()
                let merged = ReplaceRuleImporter().merge(incoming, into: existing)
                try await replaceRuleRepository.save(merged)
                report.replaceRules = incoming.count
            } catch {
                report.warnings.append("恢复净化规则失败：\(error.localizedDescription)")
            }
        }

        if let raw = entries["readRecord.json"] {
            recognizedAny = true
            do {
                let incoming = try decoder.decode([ReadRecord].self, from: raw)
                let existing = try await database.loadReadRecords()
                var map = Dictionary(uniqueKeysWithValues: existing.map { ("\($0.deviceId)|\($0.bookName)", $0) })
                for item in incoming {
                    let key = "\(item.deviceId)|\(item.bookName)"
                    if let old = map[key] {
                        if item.readTime >= old.readTime {
                            map[key] = item
                        }
                    } else {
                        map[key] = item
                    }
                }
                try await database.replaceReadRecords(Array(map.values))
                report.readRecords = incoming.count
            } catch {
                report.warnings.append("恢复阅读记录失败：\(error.localizedDescription)")
            }
        }

        if let raw = entries["searchHistory.json"] {
            recognizedAny = true
            do {
                let incoming = try decoder.decode([SearchKeyword].self, from: raw)
                try await database.upsertSearchKeywords(incoming)
                report.searchKeywords = incoming.count
            } catch {
                report.warnings.append("恢复搜索历史失败：\(error.localizedDescription)")
            }
        }

        if let raw = entries["sourceSub.json"] {
            recognizedAny = true
            do {
                let incoming = try decoder.decode([RuleSub].self, from: raw)
                let existing = try await database.loadRuleSubs()
                var map = Dictionary(uniqueKeysWithValues: existing.map { ($0.url, $0) })
                for item in incoming { map[item.url] = item }
                try await database.replaceRuleSubs(Array(map.values).sorted { $0.customOrder < $1.customOrder })
                report.ruleSubs = incoming.count
            } catch {
                report.warnings.append("恢复规则订阅失败：\(error.localizedDescription)")
            }
        }

        if let raw = entries["txtTocRule.json"] {
            recognizedAny = true
            do {
                let incoming = try decoder.decode([TxtTocRule].self, from: raw)
                let existing = try await database.loadTxtTocRules()
                var map = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
                for item in incoming { map[item.id] = item }
                try await database.replaceTxtTocRules(Array(map.values).sorted { $0.serialNumber < $1.serialNumber })
                report.txtTocRules = incoming.count
            } catch {
                report.warnings.append("恢复 TXT 目录规则失败：\(error.localizedDescription)")
            }
        }

        if let raw = entries["httpTTS.json"] {
            recognizedAny = true
            do {
                let incoming = try decoder.decode([HttpTTS].self, from: raw)
                let existing = try await database.loadHttpTTS()
                var map = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
                for item in incoming { map[item.id] = item }
                try await database.replaceHttpTTS(Array(map.values).sorted { $0.name < $1.name })
                report.httpTTS = incoming.count
            } catch {
                report.warnings.append("恢复在线朗读失败：\(error.localizedDescription)")
            }
        }

        if let raw = entries["keyboardAssists.json"] {
            recognizedAny = true
            do {
                let incoming = try decoder.decode([KeyboardAssist].self, from: raw)
                try await database.replaceKeyboardAssists(incoming)
                report.keyboardAssists = incoming.count
            } catch {
                report.warnings.append("恢复键盘辅助失败：\(error.localizedDescription)")
            }
        }

        if let raw = entries["dictRule.json"] {
            recognizedAny = true
            do {
                let incoming = try DictRuleImporter().decode(raw)
                let existing = try await database.loadDictRules()
                let merged = DictRuleImporter().merge(incoming, into: existing)
                try await database.replaceDictRules(merged)
                report.dictRules = incoming.count
            } catch {
                report.warnings.append("恢复词典规则失败：\(error.localizedDescription)")
            }
        }

        if let raw = entries["servers.json"] {
            recognizedAny = true
            do {
                let jsonData: Data
                let trimmed = String(data: raw, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if trimmed.hasPrefix("[") {
                    jsonData = raw
                } else if let decrypted = Self.decryptAndroidBackupAES(base64: trimmed, password: backupPassword) {
                    jsonData = decrypted
                } else {
                    throw BackupError.invalidArchive("servers.json 已加密且无法用当前密码解密")
                }
                let incoming = try decoder.decode([Server].self, from: jsonData)
                let existing = try await database.loadServers()
                var map = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
                for item in incoming { map[item.id] = item }
                try await database.replaceServers(Array(map.values).sorted { $0.sortNumber < $1.sortNumber })
                report.servers = incoming.count
            } catch {
                report.warnings.append("恢复远程服务器失败：\(error.localizedDescription)")
            }
        }

        if let raw = entries["iosSettings.json"] {
            recognizedAny = true
            if let settings = try? decoder.decode(ApplicationSettings.self, from: raw) {
                try? settingsStore.save(settings)
                report.restoredSettings = true
            }
        }

        guard recognizedAny else {
            throw BackupError.emptyBackup
        }
        return report
    }

    // MARK: - WebDAV Operations

    public func ensureDirectories(config: WebDAVConfiguration) async throws {
        guard let auth = config.authorization else { throw BackupError.webDAVNotConfigured }
        try await client.check(url: config.normalizedBaseURL, authorization: auth)
        try await client.ensureDirectoryTree(from: config.normalizedBaseURL, to: config.rootURL, authorization: auth)
        try await client.makeDirectory(url: config.bookProgressURL, authorization: auth)
        try await client.makeDirectory(url: config.booksURL, authorization: auth)
    }

    public func backupToWebDAV(
        config: WebDAVConfiguration,
        now: Date = Date()
    ) async throws -> (fileName: String, report: BackupReport) {
        guard let auth = config.authorization else { throw BackupError.webDAVNotConfigured }
        try await ensureDirectories(config: config)
        let (archiveData, report) = try await createBackupArchive()
        let fileName = Self.defaultBackupFileName(config: config, now: now)
        let encodedName = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName
        let destination = config.rootURL + encodedName
        try await client.upload(data: archiveData, to: destination, contentType: "application/zip", authorization: auth)
        return (fileName, report)
    }

    public func listWebDAVBackups(config: WebDAVConfiguration) async throws -> [WebDAVFile] {
        guard let auth = config.authorization else { throw BackupError.webDAVNotConfigured }
        let files = try await client.listFiles(url: config.rootURL, authorization: auth)
        return files
            .filter { !$0.isDirectory && $0.displayName.lowercased().hasPrefix("backup") }
            .sorted { lhs, rhs in
                if lhs.lastModified != rhs.lastModified { return lhs.lastModified > rhs.lastModified }
                return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedDescending
            }
    }

    public func restoreFromWebDAV(
        file: WebDAVFile,
        config: WebDAVConfiguration,
        ignoreLocalBook: Bool? = nil,
        backupPassword: String = ""
    ) async throws -> RestoreReport {
        guard let auth = config.authorization else { throw BackupError.webDAVNotConfigured }
        let data = try await client.download(url: file.url, authorization: auth)
        return try await restoreBackupArchive(
            data,
            ignoreLocalBook: ignoreLocalBook ?? config.ignoreLocalBook,
            backupPassword: backupPassword
        )
    }

    public func autoBackupIfNeeded(
        config: WebDAVConfiguration,
        store: BackupConfigurationStore = .shared,
        now: Date = Date()
    ) async throws -> String? {
        guard config.autoBackup, let auth = config.authorization else { return nil }
        let nowMs = Int64(now.timeIntervalSince1970 * 1_000)
        let oneDayMs: Int64 = 24 * 60 * 60 * 1_000
        guard store.lastBackupTime + oneDayMs < nowMs else { return nil }
        let fileName = Self.defaultBackupFileName(config: config, now: now)
        let encoded = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName
        if try await client.exists(url: config.rootURL + encoded, authorization: auth) {
            store.lastBackupTime = nowMs
            return nil
        }
        let result = try await backupToWebDAV(config: config, now: now)
        store.lastBackupTime = nowMs
        return result.fileName
    }

    // MARK: - Book Progress Sync

    public func uploadBookProgress(_ book: Book, config: WebDAVConfiguration) async throws {
        guard config.syncBookProgress, let auth = config.authorization else { return }
        try await client.ensureDirectoryTree(from: config.normalizedBaseURL, to: config.bookProgressURL, authorization: auth)
        let progress = RemoteBookProgress(book: book)
        let data = try JSONEncoder().encode(progress)
        let fileName = RemoteBookProgress.fileName(name: book.name, author: book.author)
        let encoded = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName
        let destination = config.bookProgressURL + encoded
        try await client.upload(data: data, to: destination, contentType: "application/json", authorization: auth)
    }

    public func fetchBookProgress(
        name: String,
        author: String,
        config: WebDAVConfiguration
    ) async throws -> RemoteBookProgress? {
        guard let auth = config.authorization else { throw BackupError.webDAVNotConfigured }
        let fileName = RemoteBookProgress.fileName(name: name, author: author)
        let encoded = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName
        let source = config.bookProgressURL + encoded
        do {
            let data = try await client.download(url: source, authorization: auth)
            return try JSONDecoder().decode(RemoteBookProgress.self, from: data)
        } catch WebDAVError.notFound {
            return nil
        }
    }

    public func syncAllBookProgress(
        config: WebDAVConfiguration,
        now: Date = Date()
    ) async throws -> BookProgressSyncReport {
        guard let auth = config.authorization else { throw BackupError.webDAVNotConfigured }
        let remoteFiles = try await client.listFiles(url: config.bookProgressURL, authorization: auth)
        let fileMap = Dictionary(uniqueKeysWithValues: remoteFiles.map { ($0.displayName, $0) })
        var books = try await database.loadBooks()
        var report = BookProgressSyncReport()
        let nowMs = Int64(now.timeIntervalSince1970 * 1_000)

        for index in books.indices {
            let book = books[index]
            let fileName = RemoteBookProgress.fileName(name: book.name, author: book.author)
            guard let remoteFile = fileMap[fileName] else { continue }
            report.checkedCount += 1
            if remoteFile.lastModified > 0, remoteFile.lastModified <= book.syncTime {
                report.skippedCount += 1
                continue
            }
            guard let remote = try await fetchBookProgress(name: book.name, author: book.author, config: config) else {
                continue
            }
            let isAhead = remote.durChapterIndex > book.durChapterIndex
                || (remote.durChapterIndex == book.durChapterIndex && remote.durChapterPos > book.durChapterPos)
            if isAhead {
                books[index].durChapterIndex = remote.durChapterIndex
                books[index].durChapterPos = remote.durChapterPos
                books[index].durChapterTitle = remote.durChapterTitle
                books[index].durChapterTime = remote.durChapterTime
                books[index].syncTime = nowMs
                report.updatedBooks.append(books[index])
            } else {
                report.skippedCount += 1
            }
        }

        if !report.updatedBooks.isEmpty {
            try await database.replaceBooks(books)
        }
        return report
    }

    // MARK: - Android BackupAES (AES-128-ECB with MD5(password)[0..<16] ASCII hex prefix)

    static func decryptAndroidBackupAES(base64: String, password: String = "") -> Data? {
        guard let cipherData = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
              !cipherData.isEmpty else { return nil }
        let digest = Insecure.MD5.hash(data: Data(password.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        let keyBytes = Array(hex.utf8.prefix(16))
        guard keyBytes.count == kCCKeySizeAES128 else { return nil }

        var output = Data(count: cipherData.count + kCCBlockSizeAES128)
        let outputCapacity = output.count
        var decryptedLength = 0
        let status = output.withUnsafeMutableBytes { outPtr in
            cipherData.withUnsafeBytes { inPtr in
                keyBytes.withUnsafeBytes { keyPtr in
                    CCCrypt(
                        CCOperation(kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES128),
                        CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding),
                        keyPtr.baseAddress, kCCKeySizeAES128,
                        nil,
                        inPtr.baseAddress, cipherData.count,
                        outPtr.baseAddress, outputCapacity,
                        &decryptedLength
                    )
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return output.prefix(decryptedLength)
    }
}
