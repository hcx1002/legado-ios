import SwiftUI
import UIKit

@main
struct LegadoApp: App {
    @UIApplicationDelegateAdaptor(LegadoAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var sourceLibrary: SourceLibraryModel
    @StateObject private var bookLibrary: BookLibraryModel
    @StateObject private var replaceRuleLibrary: ReplaceRuleLibraryModel
    @StateObject private var readingActivity: ReadingActivityModel
    @StateObject private var rssLibrary: RSSLibraryModel
    @StateObject private var ruleSubscriptions: RuleSubscriptionModel
    @State private var lastDetectedShareCode = ""

    init() {
        AppDiagnostics.shared.start()
        SourceWebViewExecutorRegistry.shared.register(WKSourceWebViewExecutor())
        JavaScriptUIBridgeRegistry.shared.register(AppJavaScriptUIBridge.shared)
        let demo = ProcessInfo.processInfo.arguments.contains("-uiDemo")
        _sourceLibrary = StateObject(wrappedValue: demo
            ? SourceLibraryModel.demo(sources: DemoContent.sources)
            : SourceLibraryModel.live())
        _bookLibrary = StateObject(wrappedValue: demo
            ? BookLibraryModel.demo(books: DemoContent.books)
            : BookLibraryModel.live())
        _replaceRuleLibrary = StateObject(wrappedValue: demo
            ? ReplaceRuleLibraryModel.demo()
            : ReplaceRuleLibraryModel.live())
        _readingActivity = StateObject(wrappedValue: demo
            ? ReadingActivityModel.demo(bookmarks: DemoContent.bookmarks, records: DemoContent.readRecords)
            : ReadingActivityModel.live())
        _rssLibrary = StateObject(wrappedValue: RSSLibraryModel.live())
        _ruleSubscriptions = StateObject(wrappedValue: RuleSubscriptionModel())
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(sourceLibrary)
                .environmentObject(bookLibrary)
                .environmentObject(replaceRuleLibrary)
                .environmentObject(readingActivity)
                .environmentObject(rssLibrary)
                .environmentObject(ruleSubscriptions)
                .task {
                    async let booksLoad: Void = bookLibrary.load()
                    async let sourcesLoad: Void = sourceLibrary.load()
                    async let rulesLoad: Void = replaceRuleLibrary.load()
                    async let activityLoad: Void = readingActivity.load()
                    async let rssLoad: Void = rssLibrary.load()
                    async let subscriptionsLoad: Void = ruleSubscriptions.load()

                    await booksLoad
                    await sourcesLoad
                    if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-uiAutomationImportURL"),
                       ProcessInfo.processInfo.arguments.indices.contains(index + 1),
                       let url = URL(string: ProcessInfo.processInfo.arguments[index + 1]) {
                        await sourceLibrary.handleDeepLink(url)
                        if ProcessInfo.processInfo.arguments.contains("-uiAutomation") {
                            sourceLibrary.notice = nil
                        }
                    }
                    _ = await (rulesLoad, activityLoad, rssLoad, subscriptionsLoad)
                    if UserDefaults.standard.bool(forKey: "auto_refresh") {
                        await bookLibrary.checkForUpdates(sources: sourceLibrary.sources, onlyRead: UserDefaults.standard.bool(forKey: "onlyUpdateRead"))
                    }
                    await ruleSubscriptions.checkAutomaticUpdates(bookSources: sourceLibrary, rssSources: rssLibrary, replaceRules: replaceRuleLibrary)
                    await runBackgroundWebDAVTasks()
                }
                .onChange(of: scenePhase) { phase in
                    guard phase == .active else { return }
                    guard UserDefaults.standard.bool(forKey: "autoDetectShareCode") else { return }
                    Task { await inspectPasteboardForShareCode() }
                }
                .onOpenURL { url in
                    Task { await handleIncomingURL(url) }
                }
        }
    }

    @MainActor
    private func runBackgroundWebDAVTasks() async {
        let arguments = ProcessInfo.processInfo.arguments
        guard !arguments.contains("-uiDemo"), !arguments.contains("-uiAutomation") else { return }
        let config = BackupConfigurationStore.shared.configuration
        guard config.isConfigured else { return }
        guard let service = try? BackupService.live() else { return }
        if config.syncBookProgress {
            if let report = try? await service.syncAllBookProgress(config: config), !report.updatedBooks.isEmpty {
                await bookLibrary.load()
            }
        }
        if config.autoBackup {
            _ = try? await service.autoBackupIfNeeded(config: config)
        }
    }

    @MainActor
    private func inspectPasteboardForShareCode() async {
        guard let text = UIPasteboard.general.string,
              ShareCodeCodec.containsShareCode(text),
              text != lastDetectedShareCode,
              let payload = ShareCodeCodec.decode(text) else { return }
        lastDetectedShareCode = text
        UIPasteboard.general.string = ""
        await dispatchShareCode(payload)
    }

    @MainActor
    private func dispatchShareCode(_ payload: ShareCodePayload) async {
        await sourceLibrary.load()
        switch payload.type {
        case .bookSource:
            await sourceLibrary.importRemoteURL(payload.url)
        case .rssSource:
            await importRSSSourceURL(payload.url)
        case .replaceRule:
            await importReplaceRuleText(payload.url)
        case .txtTocRule:
            await importTxtTocRuleURL(payload.url)
        case .httpTTS:
            await importHttpTTSURL(payload.url)
        case .dictRule:
            await importDictRuleURL(payload.url)
        case nil:
            await importAutoDetectURL(payload.url)
        }
    }

    @MainActor
    private func handleIncomingURL(_ url: URL) async {
        if url.isFileURL {
            await handleIncomingFileURL(url)
            return
        }
        guard let route = RuleImportInput.parseDeepLink(url) else {
            DiagnosticLog.shared.record(
                category: "导入",
                message: "忽略非导入链接：\(url.scheme ?? "unknown")://\(url.host ?? "")\(url.path)"
            )
            return
        }
        await sourceLibrary.load()
        switch route {
        case .bookSource:
            await sourceLibrary.handleDeepLink(url)
        case .rssSource(let src):
            await importRSSSourceURL(src)
        case .replaceRule:
            await importReplaceRuleText(url.absoluteString)
        case .txtTocRule(let src):
            await importTxtTocRuleURL(src)
        case .httpTTS(let src):
            await importHttpTTSURL(src)
        case .addToBookshelf(let src):
            await importAddToBookshelf(src)
        case .auto(let src):
            await importAutoDetectURL(src, originalDeepLink: url)
        case .dictRule(let src):
            await importDictRuleURL(src)
        case .theme, .readConfig:
            sourceLibrary.notice = .init(kind: .error, title: "暂不支持该配置直导", detail: "请在阅读设置中调整主题与排版配置。")
        }
    }

    @MainActor
    private func handleIncomingFileURL(_ url: URL) async {
        let ext = url.pathExtension.lowercased()
        if ["epub", "txt", "pdf", "cbz", "zip"].contains(ext) {
            let file = LocalBookImportFile(url: url)
            await bookLibrary.load()
            await bookLibrary.importPickedLocalFiles([file])
            let label = ext.uppercased()
            sourceLibrary.notice = .init(
                kind: bookLibrary.errorMessage == nil ? .success : .error,
                title: bookLibrary.errorMessage == nil ? "\(label) 已加入书架" : "导入失败",
                detail: bookLibrary.errorMessage ?? url.lastPathComponent
            )
            bookLibrary.clearError()
            return
        }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let isDirectory = url.hasDirectoryPath || ((try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true)
        guard !isDirectory else {
            DiagnosticLog.shared.record(category: "导入", message: "忽略目录路径：\(url.lastPathComponent)")
            return
        }
        if ext == "json" {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                sourceLibrary.notice = .init(kind: .error, title: "读取文件失败", detail: url.lastPathComponent)
                return
            }
            await importAutoDetectedData(data, fallbackURL: url)
            return
        }
        await sourceLibrary.load()
        await sourceLibrary.handleDeepLink(url)
    }

    @MainActor
    private func importRSSSourceURL(_ src: String) async {
        await rssLibrary.load()
        let before = rssLibrary.sources.count
        await rssLibrary.importText(src)
        if let error = rssLibrary.errorMessage {
            sourceLibrary.notice = .init(kind: .error, title: "RSS 源导入失败", detail: error)
            rssLibrary.errorMessage = nil
        } else {
            let after = rssLibrary.sources.count
            sourceLibrary.notice = .init(kind: .success, title: "RSS 源已导入", detail: "当前共 \(after) 个 RSS 源（新增 \(max(0, after - before)) 个）。")
        }
    }

    @MainActor
    private func importReplaceRuleText(_ text: String) async {
        await replaceRuleLibrary.load()
        await replaceRuleLibrary.importText(text)
        if let notice = replaceRuleLibrary.notice {
            sourceLibrary.notice = .init(kind: notice.kind == .error ? .error : .success, title: notice.title, detail: notice.detail)
            replaceRuleLibrary.notice = nil
        }
    }

    @MainActor
    private func importTxtTocRuleURL(_ src: String) async {
        do {
            let data = try await fetchRuleData(src, kind: "textTocRule")
            try await saveTxtTocRules(from: data)
        } catch {
            sourceLibrary.notice = .init(kind: .error, title: "TXT 目录规则导入失败", detail: error.localizedDescription)
        }
    }

    @MainActor
    private func saveTxtTocRules(from data: Data) async throws {
        let importer = TxtTocRuleImporter()
        let incoming = try importer.decode(data)
        guard !incoming.isEmpty else { throw BookSourceImportError.emptyDocument }
        let db = try LegadoDatabase(url: LegadoDatabase.defaultURL())
        let existing = try await db.loadTxtTocRules()
        let merged = importer.merge(incoming, into: existing)
        try await db.replaceTxtTocRules(merged)
        sourceLibrary.notice = .init(kind: .success, title: "TXT 目录规则已导入", detail: "已导入 \(incoming.count) 条规则，当前共 \(merged.count) 条。")
    }

    @MainActor
    private func importDictRuleURL(_ src: String) async {
        do {
            let data = try await fetchRuleData(src, kind: "dictRule")
            try await saveDictRules(from: data)
        } catch {
            sourceLibrary.notice = .init(kind: .error, title: "词典规则导入失败", detail: error.localizedDescription)
        }
    }

    @MainActor
    private func saveDictRules(from data: Data) async throws {
        let importer = DictRuleImporter()
        let incoming = try importer.decode(data)
        guard !incoming.isEmpty else { throw BookSourceImportError.emptyDocument }
        let db = try LegadoDatabase(url: LegadoDatabase.defaultURL())
        let existing = try await db.loadDictRules(initialDefaults: DictRule.builtInDefaults)
        let merged = importer.merge(incoming, into: existing)
        try await db.replaceDictRules(merged)
        sourceLibrary.notice = .init(kind: .success, title: "词典规则已导入", detail: "已导入 \(incoming.count) 条规则，当前共 \(merged.count) 条。")
    }

    @MainActor
    private func importHttpTTSURL(_ src: String) async {
        do {
            let data = try await fetchRuleData(src, kind: "httpTTS")
            try await saveHttpTTS(from: data)
        } catch {
            sourceLibrary.notice = .init(kind: .error, title: "在线朗读引擎导入失败", detail: error.localizedDescription)
        }
    }

    @MainActor
    private func saveHttpTTS(from data: Data) async throws {
        let importer = HttpTTSImporter()
        let incoming = try importer.decode(data)
        guard !incoming.isEmpty else { throw BookSourceImportError.emptyDocument }
        let db = try LegadoDatabase(url: LegadoDatabase.defaultURL())
        let existing = try await db.loadHttpTTS()
        let merged = importer.merge(incoming, into: existing)
        try await db.replaceHttpTTS(merged)
        sourceLibrary.notice = .init(kind: .success, title: "在线朗读引擎已导入", detail: "已导入 \(incoming.count) 个引擎，当前共 \(merged.count) 个。")
    }

    @MainActor
    private func importAddToBookshelf(_ src: String) async {
        await bookLibrary.load()
        do {
            let result = try await AddBookURLService().resolve(bookURL: src, sources: sourceLibrary.sources)
            let saved = await bookLibrary.addOrUpdate(result.book)
            sourceLibrary.notice = .init(
                kind: saved ? .success : .error,
                title: saved ? "已加入书架" : "添加书籍失败",
                detail: saved
                    ? "《\(result.book.name)》已通过“\(result.source.bookSourceName)”加入书架。"
                    : (bookLibrary.errorMessage ?? "保存书籍到书架失败")
            )
            if !saved { bookLibrary.clearError() }
        } catch {
            sourceLibrary.notice = .init(kind: .error, title: "添加书籍失败", detail: error.localizedDescription)
        }
    }

    @MainActor
    private func importAutoDetectURL(_ src: String, originalDeepLink: URL? = nil) async {
        do {
            let data = try await fetchRuleData(src, kind: "auto")
            switch RuleAutoDetector.detect(data: data) {
            case .bookSource:
                if let originalDeepLink {
                    await sourceLibrary.handleDeepLink(originalDeepLink)
                } else {
                    await sourceLibrary.importRemoteURL(src)
                }
            case .rssSource:
                await importRSSSourceURL(src)
            case .replaceRule:
                await importReplaceRuleText(src)
            case .txtTocRule:
                try await saveTxtTocRules(from: data)
            case .httpTTS:
                try await saveHttpTTS(from: data)
            case .dictRule:
                try await saveDictRules(from: data)
            case .theme:
                sourceLibrary.notice = .init(kind: .error, title: "暂不支持主题直导", detail: "请在阅读设置中选择主题配置。")
            case nil:
                if let originalDeepLink {
                    await sourceLibrary.handleDeepLink(originalDeepLink)
                } else {
                    sourceLibrary.notice = .init(kind: .error, title: "无法识别规则类型", detail: "未在导入数据中识别到已知的 Legado 规则字段。")
                }
            }
        } catch {
            sourceLibrary.notice = .init(kind: .error, title: "一键导入失败", detail: error.localizedDescription)
        }
    }

    @MainActor
    private func importAutoDetectedData(_ data: Data, fallbackURL: URL) async {
        await sourceLibrary.load()
        do {
            switch RuleAutoDetector.detect(data: data) {
            case .bookSource:
                await sourceLibrary.importFiles([fallbackURL])
            case .rssSource:
                await rssLibrary.load()
                await rssLibrary.importFiles([fallbackURL])
                sourceLibrary.notice = .init(kind: rssLibrary.errorMessage == nil ? .success : .error,
                                             title: rssLibrary.errorMessage == nil ? "RSS 源已导入" : "RSS 源导入失败",
                                             detail: rssLibrary.errorMessage ?? fallbackURL.lastPathComponent)
                rssLibrary.errorMessage = nil
            case .replaceRule:
                await replaceRuleLibrary.load()
                await replaceRuleLibrary.importFiles([fallbackURL])
                if let notice = replaceRuleLibrary.notice {
                    sourceLibrary.notice = .init(kind: notice.kind == .error ? .error : .success, title: notice.title, detail: notice.detail)
                    replaceRuleLibrary.notice = nil
                }
            case .txtTocRule:
                try await saveTxtTocRules(from: data)
            case .httpTTS:
                try await saveHttpTTS(from: data)
            case .dictRule:
                try await saveDictRules(from: data)
            default:
                await sourceLibrary.importFiles([fallbackURL])
            }
        } catch {
            sourceLibrary.notice = .init(kind: .error, title: "导入失败", detail: error.localizedDescription)
        }
    }

    private func fetchRuleData(_ src: String, kind: String) async throws -> Data {
        let parsed = try RuleImportInput.parse(src, kind: kind)
        switch parsed {
        case .json(let text):
            return Data(text.utf8)
        case .remote:
            guard let request = parsed.request() else { throw URLError(.badURL) }
            let response = try await URLSessionHTTPTransport.shared.data(for: request)
            guard (200...299).contains(response.statusCode) else {
                throw URLError(.badServerResponse)
            }
            return response.data
        }
    }
}

final class LegadoAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        ReaderScreenOrientation.supportedOrientations
    }
}
