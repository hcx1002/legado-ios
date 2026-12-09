import SwiftUI
import UniformTypeIdentifiers

struct BackupSyncView: View {
    @EnvironmentObject private var bookLibrary: BookLibraryModel
    @EnvironmentObject private var sourceLibrary: SourceLibraryModel
    @EnvironmentObject private var replaceRules: ReplaceRuleLibraryModel
    @EnvironmentObject private var readingActivity: ReadingActivityModel
    @EnvironmentObject private var rssLibrary: RSSLibraryModel
    @EnvironmentObject private var ruleSubscriptions: RuleSubscriptionModel
    @StateObject private var model = WebDAVSyncModel()

    @State private var showsWebDAVBackups = false
    @State private var showsLocalRestorePicker = false
    @State private var showsLocalExport = false
    @State private var exportDocument = BackupZipDocument(data: Data())
    @State private var exportFileName = "backup.zip"
    @State private var backupPassword = ""

    var body: some View {
        Form {
            Section {
                TextField("服务器地址", text: $model.configuration.url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                TextField("账号", text: $model.configuration.account)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                SecureField("应用密码", text: $model.configuration.password)
                TextField("子目录（默认 legado）", text: $model.configuration.subDirectory)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                TextField("设备名称（用于区分备份文件）", text: $model.configuration.deviceName)
                Button("保存并测试连接", systemImage: "checkmark.icloud") {
                    Task { await model.testConnection() }
                }
                .disabled(!model.configuration.isConfigured || model.isWorking)
            } header: {
                Text("WebDAV 服务器")
            } footer: {
                Text("默认地址为坚果云 WebDAV（https://dav.jianguoyun.com/dav/），密码保存在系统钥匙串中，与 Android 阅读备份格式兼容。")
            }

            Section("WebDAV 备份与同步") {
                Button("立即备份到 WebDAV", systemImage: "icloud.and.arrow.up") {
                    Task { await model.backupToWebDAV() }
                }
                .disabled(!model.configuration.isConfigured || model.isWorking)

                Button("从 WebDAV 恢复备份", systemImage: "icloud.and.arrow.down") {
                    showsWebDAVBackups = true
                    Task { await model.loadWebDAVBackups() }
                }
                .disabled(!model.configuration.isConfigured || model.isWorking)

                Button("同步全部阅读进度", systemImage: "arrow.triangle.2.circlepath") {
                    Task {
                        if let report = await model.syncAllProgress(), !report.updatedBooks.isEmpty {
                            await bookLibrary.load()
                        }
                    }
                }
                .disabled(!model.configuration.isConfigured || model.isWorking)

                Toggle("自动同步阅读进度", isOn: $model.configuration.syncBookProgress)
                Toggle("启动时自动备份（每日一次）", isOn: $model.configuration.autoBackup)
                Toggle("仅保留最新一份备份（backup.zip）", isOn: $model.configuration.onlyLatestBackup)
            }

            Section {
                Button("导出本地备份 (.zip)", systemImage: "square.and.arrow.up") {
                    Task {
                        if let result = await model.createLocalBackupData() {
                            exportDocument = BackupZipDocument(data: result.data)
                            exportFileName = result.fileName
                            showsLocalExport = true
                        }
                    }
                }
                .disabled(model.isWorking)

                Button("从本地备份恢复 (.zip)", systemImage: "square.and.arrow.down") {
                    showsLocalRestorePicker = true
                }
                .disabled(model.isWorking)

                Toggle("恢复时忽略本地书籍", isOn: $model.configuration.ignoreLocalBook)
                SecureField("Android 加密备份解密密码（可留空）", text: $backupPassword)
            } header: {
                Text("本地备份与恢复")
            } footer: {
                Text("支持直接恢复 Android 阅读导出的 backup*.zip 备份包。")
            }

            Section("远程书库") {
                NavigationLink {
                    RemoteBookView()
                } label: {
                    Label("WebDAV 远程书库", systemImage: "books.vertical")
                }
            }
        }
        .navigationTitle("备份与恢复")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: model.configuration) { _ in
            model.saveConfiguration()
        }
        .overlay {
            if model.isWorking {
                ProgressView("正在处理…")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .sheet(isPresented: $showsWebDAVBackups) {
            ReadingNavigationStack {
                List {
                    if model.webDAVBackups.isEmpty && !model.isWorking {
                        ReadingUnavailableView(
                            "暂无云端备份",
                            systemImage: "icloud.slash",
                            description: Text("请先执行一次 WebDAV 备份，或检查子目录设置。")
                        )
                    }
                    ForEach(model.webDAVBackups) { file in
                        Button {
                            Task {
                                if await model.restoreFromWebDAV(file, backupPassword: backupPassword) {
                                    await reloadAllLibraries()
                                    showsWebDAVBackups = false
                                }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(file.displayName)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                HStack(spacing: 12) {
                                    if file.size > 0 {
                                        Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                                    }
                                    if file.lastModified > 0 {
                                        Text(Date(timeIntervalSince1970: Double(file.lastModified) / 1_000), style: .date)
                                        Text(Date(timeIntervalSince1970: Double(file.lastModified) / 1_000), style: .time)
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
                .navigationTitle("选择云端备份")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { showsWebDAVBackups = false }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("刷新", systemImage: "arrow.clockwise") {
                            Task { await model.loadWebDAVBackups() }
                        }
                    }
                }
                .overlay {
                    if model.isWorking { ProgressView() }
                }
            }
        }
        .fileImporter(
            isPresented: $showsLocalRestorePicker,
            allowedContentTypes: [.zip],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task {
                    if await model.restoreLocalBackup(from: url, backupPassword: backupPassword) {
                        await reloadAllLibraries()
                    }
                }
            case .failure(let error):
                model.notice = .init(kind: .error, title: "选择备份失败", detail: error.localizedDescription)
            }
        }
        .fileExporter(
            isPresented: $showsLocalExport,
            document: exportDocument,
            contentType: .zip,
            defaultFilename: exportFileName
        ) { result in
            if case .failure(let error) = result {
                model.notice = .init(kind: .error, title: "导出失败", detail: error.localizedDescription)
            }
        }
        .alert(item: $model.notice) { notice in
            Alert(
                title: Text(notice.title),
                message: Text(notice.detail),
                dismissButton: .default(Text("好"))
            )
        }
    }

    private func reloadAllLibraries() async {
        await sourceLibrary.load()
        await bookLibrary.load()
        await replaceRules.load()
        await readingActivity.load()
        await rssLibrary.load()
        await ruleSubscriptions.load()
    }
}

struct RemoteBookView: View {
    @EnvironmentObject private var bookLibrary: BookLibraryModel
    @StateObject private var model = WebDAVSyncModel()
    @State private var selectedServer: Server?
    @State private var showsServerManager = false
    @State private var showsUploadSheet = false
    @State private var editingServer: Server?

    private var localBooks: [Book] {
        bookLibrary.books.filter { $0.origin == "local" }
    }

    var body: some View {
        List {
            if model.currentPathStack.count > 1 {
                Button {
                    Task { await model.navigateRemoteBack(server: selectedServer) }
                } label: {
                    Label("返回上一级", systemImage: "arrow.turn.up.left")
                }
            }

            if model.remoteBooks.isEmpty && !model.isWorking {
                ReadingUnavailableView(
                    "远程目录为空",
                    systemImage: "tray",
                    description: Text("请确认 WebDAV 书库地址下包含 TXT/EPUB 等书籍文件，或点击右上角上传本地书籍。")
                )
            }

            ForEach(model.remoteBooks) { item in
                Button {
                    Task {
                        if item.isDirectory {
                            await model.openRemoteFolder(item, server: selectedServer)
                        } else if let localURL = await model.downloadRemoteBook(item, server: selectedServer) {
                            await bookLibrary.importPickedLocalFiles([LocalBookImportFile(url: localURL)])
                            if let error = bookLibrary.errorMessage {
                                model.notice = .init(kind: .error, title: "导入失败", detail: error)
                                bookLibrary.clearError()
                            } else {
                                model.notice = .init(kind: .success, title: "已下载并加入书架", detail: item.filename)
                            }
                            try? FileManager.default.removeItem(at: localURL.deletingLastPathComponent())
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.isDirectory ? "folder.fill" : "doc.text")
                            .foregroundStyle(item.isDirectory ? Color.accentColor : .secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.filename)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            if !item.isDirectory {
                                Text(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if item.isDirectory {
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Image(systemName: "icloud.and.arrow.down")
                                .foregroundStyle(ReadingTheme.accent)
                        }
                    }
                    .padding(.vertical, 3)
                }
                .swipeActions {
                    Button("删除", role: .destructive) {
                        Task { await model.deleteRemoteBook(item, server: selectedServer) }
                    }
                }
            }
        }
        .navigationTitle(model.currentPathStack.last?.title ?? "远程书库")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("更多", systemImage: "ellipsis.circle") {
                    Button("刷新", systemImage: "arrow.clockwise") {
                        Task {
                            if let target = model.resolveRemoteTarget(server: selectedServer) {
                                await model.refreshCurrentRemoteDirectory(auth: target.auth)
                            } else {
                                await model.openRemoteRoot(server: selectedServer)
                            }
                        }
                    }
                    Button("上传本地书籍", systemImage: "icloud.and.arrow.up") {
                        showsUploadSheet = true
                    }
                    .disabled(localBooks.isEmpty)
                    Divider()
                    Button("管理服务器", systemImage: "server.rack") {
                        showsServerManager = true
                    }
                }
            }
        }
        .task {
            await model.loadServers()
            await model.openRemoteRoot(server: selectedServer)
        }
        .overlay {
            if model.isWorking {
                ProgressView("正在同步…")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .sheet(isPresented: $showsServerManager) {
            ReadingNavigationStack {
                List {
                    Section("服务器列表") {
                        Button {
                            selectedServer = nil
                            showsServerManager = false
                            Task { await model.openRemoteRoot(server: nil) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text("默认 WebDAV 书库")
                                    Text(model.configuration.booksURL)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if selectedServer == nil {
                                    Image(systemName: "checkmark").foregroundStyle(ReadingTheme.accent)
                                }
                            }
                        }
                        ForEach(model.servers) { server in
                            Button {
                                selectedServer = server
                                showsServerManager = false
                                Task { await model.openRemoteRoot(server: server) }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(server.name.isEmpty ? "未命名服务器" : server.name)
                                        Text(server.webDAVConfig?.url ?? "")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if selectedServer?.id == server.id {
                                        Image(systemName: "checkmark").foregroundStyle(ReadingTheme.accent)
                                    }
                                }
                            }
                            .swipeActions(edge: .leading) {
                                Button("编辑") { editingServer = server }.tint(.blue)
                            }
                        }
                        .onDelete { offsets in
                            Task { await model.deleteServers(at: offsets) }
                        }
                    }
                }
                .navigationTitle("WebDAV 服务器")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { showsServerManager = false }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("新增", systemImage: "plus") {
                            editingServer = Server()
                        }
                    }
                }
                .sheet(item: $editingServer) { server in
                    WebDAVServerEditSheet(server: server) { saved in
                        Task { await model.saveServer(saved) }
                    }
                }
            }
        }
        .sheet(isPresented: $showsUploadSheet) {
            ReadingNavigationStack {
                List(localBooks) { book in
                    Button {
                        showsUploadSheet = false
                        Task { await model.uploadLocalBook(book, server: selectedServer) }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(book.name).foregroundStyle(.primary)
                            Text(book.originName).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .navigationTitle("选择本地书籍上传")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showsUploadSheet = false }
                    }
                }
            }
        }
        .alert(item: $model.notice) { notice in
            Alert(
                title: Text(notice.title),
                message: Text(notice.detail),
                dismissButton: .default(Text("好"))
            )
        }
    }
}

private struct WebDAVServerEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var url: String
    @State private var username: String
    @State private var password: String
    private let base: Server
    private let onSave: (Server) -> Void

    init(server: Server, onSave: @escaping (Server) -> Void) {
        self.base = server
        self.onSave = onSave
        let cfg = server.webDAVConfig
        _name = State(initialValue: server.name)
        _url = State(initialValue: cfg?.url ?? WebDAVConfiguration.defaultURL)
        _username = State(initialValue: cfg?.username ?? "")
        _password = State(initialValue: cfg?.password ?? "")
    }

    var body: some View {
        ReadingNavigationStack {
            Form {
                TextField("名称", text: $name)
                TextField("WebDAV 地址", text: $url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                TextField("账号", text: $username)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                SecureField("密码", text: $password)
            }
            .navigationTitle("WebDAV 服务器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var updated = base
                        updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cfg = Server.WebDAVConfig(
                            url: url.trimmingCharacters(in: .whitespacesAndNewlines),
                            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                            password: password
                        )
                        if let data = try? JSONEncoder().encode(cfg) {
                            updated.config = String(data: data, encoding: .utf8)
                        }
                        onSave(updated)
                        dismiss()
                    }
                    .disabled(url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct BackupZipDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.zip] }
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
