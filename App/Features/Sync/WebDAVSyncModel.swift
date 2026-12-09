import Foundation
import SwiftUI
#if SWIFT_PACKAGE
import LegadoCore
#endif

@MainActor
final class WebDAVSyncModel: ObservableObject {
    struct Notice: Identifiable, Equatable {
        enum Kind: Equatable { case success, error }
        let id = UUID()
        let kind: Kind
        let title: String
        let detail: String
    }

    @Published var configuration: WebDAVConfiguration
    @Published private(set) var isWorking = false
    @Published private(set) var webDAVBackups: [WebDAVFile] = []
    @Published private(set) var servers: [Server] = []
    @Published private(set) var remoteBooks: [RemoteBook] = []
    @Published private(set) var currentPathStack: [(title: String, url: String)] = []
    @Published var notice: Notice?

    private let store: BackupConfigurationStore
    private let serviceProvider: () throws -> BackupService
    private let serverRepositoryProvider: () throws -> any ConfigurationRepository
    private let remoteBookService: RemoteBookService
    private let webDAVClient: WebDAVClient

    init(
        store: BackupConfigurationStore = .shared,
        transport: any HTTPTransport = URLSessionHTTPTransport.shared,
        serviceProvider: (() throws -> BackupService)? = nil,
        serverRepositoryProvider: (() throws -> any ConfigurationRepository)? = nil
    ) {
        self.store = store
        self.configuration = store.configuration
        let client = WebDAVClient(transport: transport)
        self.webDAVClient = client
        self.remoteBookService = RemoteBookService(client: client)
        self.serviceProvider = serviceProvider ?? { try BackupService.live(transport: transport) }
        self.serverRepositoryProvider = serverRepositoryProvider ?? {
            let db = try LegadoDatabase(url: LegadoDatabase.defaultURL())
            return SQLiteConfigurationRepository(database: db)
        }
    }

    func saveConfiguration() {
        store.save(configuration)
    }

    func testConnection() async {
        saveConfiguration()
        await run {
            guard let auth = self.configuration.authorization else {
                throw BackupError.webDAVNotConfigured
            }
            let service = try self.serviceProvider()
            try await service.ensureDirectories(config: self.configuration)
            _ = try await self.webDAVClient.listFiles(url: self.configuration.rootURL, authorization: auth)
            self.notice = .init(kind: .success, title: "连接成功", detail: "WebDAV 目录已就绪：\(self.configuration.rootURL)")
        }
    }

    func createLocalBackupData() async -> (data: Data, fileName: String)? {
        saveConfiguration()
        var result: (Data, String)?
        await run {
            let service = try self.serviceProvider()
            let (data, report) = try await service.createBackupArchive()
            let fileName = BackupService.defaultBackupFileName(config: self.configuration)
            self.store.lastBackupTime = Int64(Date().timeIntervalSince1970 * 1_000)
            result = (data, fileName)
            self.notice = .init(
                kind: .success,
                title: "已生成本地备份",
                detail: "书籍 \(report.books) 本、书源 \(report.bookSources) 个、RSS \(report.rssSources) 个、净化规则 \(report.replaceRules) 条。"
            )
        }
        return result
    }

    func restoreLocalBackup(from url: URL, backupPassword: String = "") async -> Bool {
        var succeeded = false
        await run {
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let service = try self.serviceProvider()
            let report = try await service.restoreBackupArchive(
                data,
                ignoreLocalBook: self.configuration.ignoreLocalBook,
                backupPassword: backupPassword
            )
            succeeded = true
            self.notice = self.restoreNotice(from: report)
        }
        return succeeded
    }

    func backupToWebDAV() async {
        saveConfiguration()
        await run {
            let service = try self.serviceProvider()
            let (fileName, report) = try await service.backupToWebDAV(config: self.configuration)
            self.store.lastBackupTime = Int64(Date().timeIntervalSince1970 * 1_000)
            self.notice = .init(
                kind: .success,
                title: "WebDAV 备份完成",
                detail: "已上传 \(fileName)（书籍 \(report.books) 本、书源 \(report.bookSources) 个、净化 \(report.replaceRules) 条）。"
            )
        }
    }

    func loadWebDAVBackups() async {
        saveConfiguration()
        await run {
            let service = try self.serviceProvider()
            self.webDAVBackups = try await service.listWebDAVBackups(config: self.configuration)
        }
    }

    func restoreFromWebDAV(_ file: WebDAVFile, backupPassword: String = "") async -> Bool {
        saveConfiguration()
        var succeeded = false
        await run {
            let service = try self.serviceProvider()
            let report = try await service.restoreFromWebDAV(
                file: file,
                config: self.configuration,
                ignoreLocalBook: self.configuration.ignoreLocalBook,
                backupPassword: backupPassword
            )
            succeeded = true
            self.notice = self.restoreNotice(from: report)
        }
        return succeeded
    }

    func syncAllProgress() async -> BookProgressSyncReport? {
        saveConfiguration()
        var report: BookProgressSyncReport?
        await run {
            let service = try self.serviceProvider()
            let syncReport = try await service.syncAllBookProgress(config: self.configuration)
            report = syncReport
            self.notice = .init(
                kind: .success,
                title: "进度同步完成",
                detail: "检查 \(syncReport.checkedCount) 本书，已更新 \(syncReport.updatedBooks.count) 本书的阅读进度。"
            )
        }
        return report
    }

    // MARK: - Remote Servers & Books

    func loadServers() async {
        do {
            let repo = try serverRepositoryProvider()
            servers = try await repo.loadServers()
        } catch {
            notice = .init(kind: .error, title: "读取远程服务器失败", detail: error.localizedDescription)
        }
    }

    func saveServer(_ server: Server) async {
        do {
            let repo = try serverRepositoryProvider()
            var updated = servers
            if let idx = updated.firstIndex(where: { $0.id == server.id }) {
                updated[idx] = server
            } else {
                var item = server
                item.sortNumber = (updated.map(\.sortNumber).max() ?? -1) + 1
                updated.append(item)
            }
            try await repo.saveServers(updated)
            servers = try await repo.loadServers()
        } catch {
            notice = .init(kind: .error, title: "保存服务器失败", detail: error.localizedDescription)
        }
    }

    func deleteServers(at offsets: IndexSet) async {
        do {
            let repo = try serverRepositoryProvider()
            let updated = servers.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
            try await repo.saveServers(updated)
            servers = try await repo.loadServers()
        } catch {
            notice = .init(kind: .error, title: "删除服务器失败", detail: error.localizedDescription)
        }
    }

    func resolveRemoteTarget(server: Server?) -> (rootURL: String, auth: WebDAVAuthorization)? {
        if let server, let cfg = server.webDAVConfig {
            let base = cfg.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !base.isEmpty, !cfg.username.isEmpty, !cfg.password.isEmpty else { return nil }
            let normalized = base.hasSuffix("/") ? base : base + "/"
            return (normalized, WebDAVAuthorization(username: cfg.username, password: cfg.password))
        }
        guard let auth = configuration.authorization else { return nil }
        return (configuration.booksURL, auth)
    }

    func openRemoteRoot(server: Server?) async {
        guard let target = resolveRemoteTarget(server: server) else {
            remoteBooks = []
            currentPathStack = []
            notice = .init(kind: .error, title: "未配置 WebDAV", detail: "请先配置默认 WebDAV 或选择已配置的远程服务器。")
            return
        }
        let title = server?.name.isEmpty == false ? (server?.name ?? "远程书库") : "默认 WebDAV 书库"
        currentPathStack = [(title, target.rootURL)]
        await refreshCurrentRemoteDirectory(auth: target.auth)
    }

    func openRemoteFolder(_ folder: RemoteBook, server: Server?) async {
        guard let target = resolveRemoteTarget(server: server) else { return }
        currentPathStack.append((folder.filename, folder.path))
        await refreshCurrentRemoteDirectory(auth: target.auth)
    }

    func navigateRemoteBack(server: Server?) async {
        guard currentPathStack.count > 1, let target = resolveRemoteTarget(server: server) else { return }
        currentPathStack.removeLast()
        await refreshCurrentRemoteDirectory(auth: target.auth)
    }

    func refreshCurrentRemoteDirectory(auth: WebDAVAuthorization) async {
        guard let current = currentPathStack.last else { return }
        await run {
            self.remoteBooks = try await self.remoteBookService.listBooks(at: current.url, authorization: auth)
        }
    }

    func downloadRemoteBook(_ book: RemoteBook, server: Server?) async -> URL? {
        guard let target = resolveRemoteTarget(server: server) else { return nil }
        var downloaded: URL?
        await run {
            downloaded = try await self.remoteBookService.download(book, authorization: target.auth)
        }
        return downloaded
    }

    func uploadLocalBook(_ book: Book, server: Server?) async {
        guard let target = resolveRemoteTarget(server: server),
              let currentDir = currentPathStack.last?.url else { return }
        guard let fileURL = URL(string: book.bookUrl), fileURL.isFileURL else {
            notice = .init(kind: .error, title: "无法上传", detail: "仅支持上传本地导入的书籍文件。")
            return
        }
        await run {
            let fileName = book.originName.isEmpty ? fileURL.lastPathComponent : book.originName
            _ = try await self.remoteBookService.upload(
                localFileURL: fileURL,
                fileName: fileName,
                toDirectory: currentDir,
                authorization: target.auth
            )
            self.remoteBooks = try await self.remoteBookService.listBooks(at: currentDir, authorization: target.auth)
            self.notice = .init(kind: .success, title: "上传成功", detail: "已上传《\(book.name)》到远程书库。")
        }
    }

    func deleteRemoteBook(_ book: RemoteBook, server: Server?) async {
        guard let target = resolveRemoteTarget(server: server),
              let currentDir = currentPathStack.last?.url else { return }
        await run {
            try await self.remoteBookService.delete(book, authorization: target.auth)
            self.remoteBooks = try await self.remoteBookService.listBooks(at: currentDir, authorization: target.auth)
        }
    }

    // MARK: - Helpers

    private func run(_ operation: @escaping () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await operation()
        } catch {
            notice = .init(kind: .error, title: "操作失败", detail: error.localizedDescription)
        }
    }

    private func restoreNotice(from report: RestoreReport) -> Notice {
        var parts: [String] = []
        if report.books > 0 { parts.append("书籍 \(report.books)") }
        if report.bookSources > 0 { parts.append("书源 \(report.bookSources)") }
        if report.rssSources > 0 { parts.append("RSS \(report.rssSources)") }
        if report.replaceRules > 0 { parts.append("净化 \(report.replaceRules)") }
        if report.bookmarks > 0 { parts.append("书签 \(report.bookmarks)") }
        let summary = parts.isEmpty ? "配置已恢复。" : "已恢复：" + parts.joined(separator: "、") + "。"
        let warnings = report.warnings.isEmpty ? "" : "\n注意：" + report.warnings.joined(separator: "；")
        return .init(kind: .success, title: "恢复完成", detail: summary + warnings)
    }
}
