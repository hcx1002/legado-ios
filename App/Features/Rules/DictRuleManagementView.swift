import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
private final class DictRuleLibraryModel: ObservableObject {
    @Published private(set) var rules: [DictRule] = []
    @Published var isWorking = false
    @Published var errorMessage: String?

    private let repository: SQLiteConfigurationRepository?
    private let importer = DictRuleImporter()

    init() {
        self.repository = (try? LegadoDatabase(url: LegadoDatabase.defaultURL()))
            .map { SQLiteConfigurationRepository(database: $0) }
    }

    func load() async {
        guard let repository else { errorMessage = "无法打开词典规则数据库"; return }
        do {
            rules = try await repository.loadDictRules()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func save(_ rule: DictRule, replacing oldName: String? = nil) async -> Bool {
        let trimmedName = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = rule.urlRule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { errorMessage = "词典名称不能为空"; return false }
        guard !trimmedURL.isEmpty else { errorMessage = "URL 规则不能为空"; return false }
        var item = rule
        item.name = trimmedName
        item.urlRule = trimmedURL
        var updated = rules
        if let oldName, oldName != trimmedName {
            updated.removeAll { $0.name == oldName }
        }
        if let index = updated.firstIndex(where: { $0.name == trimmedName }) {
            updated[index] = item
        } else {
            item.sortNumber = (updated.map(\.sortNumber).max() ?? -1) + 1
            updated.append(item)
        }
        return await persist(updated)
    }

    func toggleEnabled(_ rule: DictRule) async {
        var updated = rules
        guard let idx = updated.firstIndex(where: { $0.name == rule.name }) else { return }
        updated[idx].enabled.toggle()
        _ = await persist(updated)
    }

    func remove(at offsets: IndexSet) async {
        let updated = rules.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        _ = await persist(updated)
    }

    func move(from source: IndexSet, to destination: Int) async {
        var updated = rules
        updated.move(fromOffsets: source, toOffset: destination)
        for index in updated.indices { updated[index].sortNumber = index }
        _ = await persist(updated)
    }

    func resetDefaults() async {
        let merged = importer.merge(DictRule.builtInDefaults, into: rules)
        _ = await persist(merged)
    }

    func importText(_ input: String) async {
        isWorking = true
        defer { isWorking = false }
        do {
            let parsed = try RuleImportInput.parse(input, kind: "dictRule")
            let data: Data
            switch parsed {
            case .json(let text):
                data = Data(text.utf8)
            case .remote:
                guard let request = parsed.request() else { throw URLError(.badURL) }
                let response = try await URLSessionHTTPTransport.shared.data(for: request)
                guard (200...299).contains(response.statusCode) else { throw URLError(.badServerResponse) }
                data = response.data
            }
            let incoming = try importer.decode(data)
            guard !incoming.isEmpty else { throw BookSourceImportError.emptyDocument }
            let merged = importer.merge(incoming, into: rules)
            _ = await persist(merged)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importFiles(_ urls: [URL]) async {
        isWorking = true
        defer { isWorking = false }
        do {
            var merged = rules
            for url in urls {
                let granted = url.startAccessingSecurityScopedResource()
                defer { if granted { url.stopAccessingSecurityScopedResource() } }
                let incoming = try importer.decode(Data(contentsOf: url, options: .mappedIfSafe))
                merged = importer.merge(incoming, into: merged)
            }
            _ = await persist(merged)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func persist(_ updated: [DictRule]) async -> Bool {
        guard let repository else { errorMessage = "无法打开词典规则数据库"; return false }
        do {
            try await repository.saveDictRules(updated)
            rules = try await repository.loadDictRules()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

struct DictRuleManagementView: View {
    @StateObject private var model = DictRuleLibraryModel()
    @State private var editing: DictRule?
    @State private var editingOriginalName: String?
    @State private var showsImportText = false
    @State private var importText = ""
    @State private var showsFileImporter = false
    @State private var showsExporter = false

    var body: some View {
        List {
            if model.rules.isEmpty {
                ReadingUnavailableView("没有词典规则", systemImage: "character.book.closed", description: Text("点击右上角新增、导入或恢复默认词典规则。"))
            }
            ForEach(model.rules) { rule in
                HStack(spacing: 12) {
                    Button {
                        editingOriginalName = rule.name
                        editing = rule
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(rule.name)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(rule.urlRule)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { rule.enabled },
                        set: { _ in Task { await model.toggleEnabled(rule) } }
                    ))
                    .labelsHidden()
                }
            }
            .onDelete { offsets in Task { await model.remove(at: offsets) } }
            .onMove { from, to in Task { await model.move(from: from, to: to) } }
        }
        .navigationTitle("词典规则")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("更多", systemImage: "ellipsis.circle") {
                    Button("新建规则", systemImage: "plus") {
                        editingOriginalName = nil
                        editing = DictRule()
                    }
                    Button("从文件导入", systemImage: "doc.badge.plus") { showsFileImporter = true }
                    Button("URL / JSON / 口令导入", systemImage: "link.badge.plus") { showsImportText = true }
                    Button("导出 JSON", systemImage: "square.and.arrow.up") { showsExporter = true }
                    Divider()
                    Button("恢复默认规则", systemImage: "arrow.counterclockwise") {
                        Task { await model.resetDefaults() }
                    }
                }
            }
            ToolbarItem(placement: .primaryAction) { EditButton() }
        }
        .task { await model.load() }
        .overlay { if model.isWorking { ProgressView() } }
        .sheet(item: $editing) { rule in
            DictRuleEditorSheet(rule: rule) { saved in
                await model.save(saved, replacing: editingOriginalName)
            }
        }
        .sheet(isPresented: $showsImportText) {
            ReadingNavigationStack {
                Form {
                    Section("粘贴 JSON、HTTP(S) 链接或 Sigma 口令") {
                        TextEditor(text: $importText)
                            .frame(minHeight: 160)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    }
                }
                .navigationTitle("导入词典规则")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { showsImportText = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("导入") {
                            let text = importText
                            showsImportText = false
                            importText = ""
                            Task { await model.importText(text) }
                        }
                        .disabled(importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
        .fileImporter(isPresented: $showsFileImporter, allowedContentTypes: [.json, .plainText], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { await model.importFiles(urls) } }
            if case .failure(let error) = result { model.errorMessage = error.localizedDescription }
        }
        .fileExporter(
            isPresented: $showsExporter,
            document: DictRuleExportDocument(rules: model.rules),
            contentType: .json,
            defaultFilename: "dictRule"
        ) { result in
            if case .failure(let error) = result { model.errorMessage = error.localizedDescription }
        }
        .alert("词典规则", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("好") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }
}

private struct DictRuleEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var rule: DictRule
    @State private var isSaving = false
    let onSave: (DictRule) async -> Bool

    init(rule: DictRule, onSave: @escaping (DictRule) async -> Bool) {
        _rule = State(initialValue: rule)
        self.onSave = onSave
    }

    var body: some View {
        ReadingNavigationStack {
            Form {
                Section("基本信息") {
                    TextField("名称", text: $rule.name)
                    Toggle("启用", isOn: $rule.enabled)
                }
                Section {
                    TextEditor(text: $rule.urlRule)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 80)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                } header: { Text("URL 规则") } footer: {
                    Text("使用 {{key}} 表示查询词，支持标准 Legado 请求选项。")
                }
                Section {
                    TextEditor(text: $rule.showRule)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 100)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                } header: { Text("显示规则（可留空）") } footer: {
                    Text("支持 CSS、XPath、JSONPath、正则或 @js: 规则提取释义。")
                }
            }
            .navigationTitle(rule.name.isEmpty ? "新建词典规则" : rule.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中…" : "保存") {
                        isSaving = true
                        Task {
                            if await onSave(rule) { dismiss() }
                            isSaving = false
                        }
                    }
                    .disabled(isSaving)
                }
            }
        }
    }
}

private struct DictRuleExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(rules: [DictRule]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        data = (try? encoder.encode(rules)) ?? Data("[]".utf8)
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct DictLookupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var word: String
    @State private var rules: [DictRule] = []
    @State private var selectedRuleName: String = ""
    @State private var isLoading = false
    @State private var resultText = ""
    @State private var errorMessage: String?

    private let service = DictRuleService()

    init(initialWord: String = "") {
        _word = State(initialValue: initialWord)
    }

    private var selectedRule: DictRule? {
        rules.first { $0.name == selectedRuleName } ?? rules.first
    }

    var body: some View {
        ReadingNavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    TextField("输入要查询的词语", text: $word)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.search)
                        .onSubmit { Task { await performLookup() } }
                    Button("查询") { Task { await performLookup() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedRule == nil || isLoading)
                }
                .padding()

                if !rules.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(rules) { rule in
                                Button(rule.name) {
                                    selectedRuleName = rule.name
                                    if !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        Task { await performLookup() }
                                    }
                                }
                                .readingChoiceButtonStyle(isSelected: selectedRule?.name == rule.name)
                            }
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 10)
                    }
                }

                Divider()

                if isLoading {
                    Spacer()
                    ProgressView("正在查询…")
                    Spacer()
                } else if let errorMessage {
                    ReadingUnavailableView("查询失败", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                } else if rules.isEmpty {
                    ReadingUnavailableView("没有启用的词典规则", systemImage: "character.book.closed", description: Text("请先在词典规则管理中启用至少一条规则。"))
                } else if resultText.isEmpty {
                    ReadingUnavailableView("词典查词", systemImage: "magnifyingglass", description: Text("输入字词并选择上方词典进行查询。"))
                } else {
                    ScrollView {
                        Text(resultText)
                            .font(.body)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                }
            }
            .navigationTitle("词典查词")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink { DictRuleManagementView() } label: { Label("规则管理", systemImage: "slider.horizontal.3") }
                }
            }
            .task {
                if let db = try? LegadoDatabase(url: LegadoDatabase.defaultURL()),
                   let loaded = try? await db.loadDictRules(initialDefaults: DictRule.builtInDefaults) {
                    rules = loaded.filter(\.enabled)
                    if selectedRuleName.isEmpty { selectedRuleName = rules.first?.name ?? "" }
                    if !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        await performLookup()
                    }
                }
            }
        }
    }

    private func performLookup() async {
        guard let rule = selectedRule else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let result = try await service.lookup(word: word, rule: rule)
            resultText = result.plainText.isEmpty ? "未查询到释义" : result.plainText
        } catch {
            errorMessage = error.localizedDescription
            resultText = ""
        }
    }
}
