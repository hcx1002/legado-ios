import PhotosUI
import SwiftUI
import UIKit

// MARK: - Book Info Editor

struct BookInfoEditView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var author: String
    @State private var customCoverUrl: String
    @State private var customIntro: String
    @State private var kind: String
    @State private var wordCount: String
    @State private var canUpdate: Bool
    @State private var showsPhotoPicker = false
    @State private var selectedPhotoData: Data?
    private let original: Book
    private let onSave: (Book) async -> Void

    init(book: Book, onSave: @escaping (Book) async -> Void) {
        self.original = book
        self.onSave = onSave
        _name = State(initialValue: book.name)
        _author = State(initialValue: book.author)
        _customCoverUrl = State(initialValue: book.customCoverUrl ?? book.coverUrl ?? "")
        _customIntro = State(initialValue: book.customIntro ?? book.intro ?? "")
        _kind = State(initialValue: book.kind ?? "")
        _wordCount = State(initialValue: book.wordCount ?? "")
        _canUpdate = State(initialValue: book.canUpdate)
    }

    var body: some View {
        ReadingNavigationStack {
            Form {
                Section("基本信息") {
                    TextField("书名", text: $name)
                    TextField("作者", text: $author)
                    TextField("分类/标签（逗号分隔）", text: $kind)
                    TextField("字数", text: $wordCount)
                    Toggle("允许更新目录", isOn: $canUpdate)
                }

                Section {
                    TextField("封面链接（http/https 或 data:image）", text: $customCoverUrl)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                    if !customCoverUrl.isEmpty {
                        Button("恢复默认封面", role: .destructive) {
                            customCoverUrl = ""
                        }
                    }
                } header: {
                    Text("自定义封面")
                }

                Section("简介") {
                    TextEditor(text: $customIntro)
                        .frame(minHeight: 140)
                }
            }
            .navigationTitle("编辑书籍信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var updated = original
                        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmedName.isEmpty { updated.name = trimmedName }
                        updated.author = author.trimmingCharacters(in: .whitespacesAndNewlines)
                        let trimmedKind = kind.trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.kind = trimmedKind.isEmpty ? nil : trimmedKind
                        let trimmedWord = wordCount.trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.wordCount = trimmedWord.isEmpty ? nil : trimmedWord
                        updated.canUpdate = canUpdate
                        let trimmedCover = customCoverUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.customCoverUrl = trimmedCover.isEmpty ? nil : trimmedCover
                        let trimmedIntro = customIntro.trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.customIntro = trimmedIntro.isEmpty ? nil : trimmedIntro
                        Task {
                            await onSave(updated)
                            dismiss()
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - Change Cover Sheet

struct ChangeCoverView: View {
    @Environment(\.dismiss) private var dismiss
    let book: Book
    let sources: [BookSource]
    let onSelect: (String?) -> Void

    struct CoverCandidate: Identifiable, Hashable {
        let coverURL: String
        let originName: String
        let bookName: String
        var id: String { coverURL }
    }

    @State private var candidates: [CoverCandidate] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        ReadingNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if isSearching {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在从已启用书源搜索候选封面…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal)
                    }

                    if candidates.isEmpty && !isSearching {
                        ReadingUnavailableView(
                            "未找到可用封面",
                            systemImage: "photo.on.rectangle.angled",
                            description: Text("请确认已启用支持搜索的书源，或通过“编辑书籍信息”手动填写封面地址。")
                        )
                        .padding(.top, 40)
                    } else {
                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(candidates) { item in
                                Button {
                                    onSelect(item.coverURL)
                                    dismiss()
                                } label: {
                                    VStack(spacing: 6) {
                                        AsyncImage(url: URL(string: item.coverURL)) { phase in
                                            switch phase {
                                            case .success(let image):
                                                image
                                                    .resizable()
                                                    .scaledToFill()
                                            default:
                                                Color.secondary.opacity(0.15)
                                                    .overlay {
                                                        Image(systemName: "book.closed")
                                                            .foregroundStyle(.secondary)
                                                    }
                                            }
                                        }
                                        .frame(height: 132)
                                        .frame(maxWidth: .infinity)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 8)
                                                .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 0.5)
                                        }
                                        Text(item.originName)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                }
                .padding(.vertical)
            }
            .navigationTitle("更换封面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu("更多", systemImage: "ellipsis.circle") {
                        Button("重新搜索", systemImage: "arrow.clockwise") { startSearch() }
                        Button("恢复默认封面", systemImage: "arrow.uturn.backward", role: .destructive) {
                            onSelect(nil)
                            dismiss()
                        }
                    }
                }
            }
            .onAppear { startSearch() }
            .onDisappear { searchTask?.cancel() }
        }
    }

    private func startSearch() {
        searchTask?.cancel()
        candidates = []
        isSearching = true
        let enabledSources = sources.filter { $0.enabled && $0.searchUrl?.isEmpty == false }
        let query = book.name
        searchTask = Task {
            let service = BookSearchService()
            var seen = Set<String>()
            for await outcome in service.searchOutcomes(keyword: query, sources: enabledSources) {
                guard !Task.isCancelled else { return }
                var added: [CoverCandidate] = []
                for item in outcome.books {
                    guard let cover = item.coverURL?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !cover.isEmpty,
                          URL(string: cover) != nil,
                          seen.insert(cover).inserted else { continue }
                    added.append(CoverCandidate(
                        coverURL: cover,
                        originName: item.originName,
                        bookName: item.name
                    ))
                }
                if !added.isEmpty {
                    await MainActor.run { candidates.append(contentsOf: added) }
                }
            }
            await MainActor.run { isSearching = false }
        }
    }
}

// MARK: - Single Chapter Source Switch

struct ChangeChapterSourceView: View {
    @Environment(\.dismiss) private var dismiss
    let book: Book
    let chapter: BookChapter
    let sources: [BookSource]
    let onApply: (String) -> Void

    @State private var candidates: [BookSourceCandidate] = []
    @State private var isSearching = false
    @State private var isLoadingPreview = false
    @State private var previewTitle = ""
    @State private var previewSourceName = ""
    @State private var previewContent = ""
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?

    private let switchService = BookSourceSwitchService()

    var body: some View {
        ReadingNavigationStack {
            Group {
                if !previewContent.isEmpty {
                    VStack(spacing: 0) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(previewTitle).font(.headline)
                                Text("来源：\(previewSourceName)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("返回列表") {
                                previewContent = ""
                                previewTitle = ""
                                previewSourceName = ""
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding()
                        Divider()
                        ScrollView {
                            Text(previewContent)
                                .font(.body)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding()
                        }
                        Divider()
                        Button {
                            onApply(previewContent)
                            dismiss()
                        } label: {
                            Text("仅替换本章正文")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .padding()
                    }
                } else {
                    List {
                        Section {
                            Text("当前章节：\(chapter.title)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        if isSearching {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("正在搜索其他可用书源…")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let errorMessage {
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                        ForEach(candidates) { candidate in
                            Button {
                                loadCandidateChapter(candidate)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(candidate.book.originName)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(candidate.book.latestChapterTitle ?? candidate.book.name)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .padding(.vertical, 3)
                            }
                            .disabled(isLoadingPreview)
                        }
                    }
                    .overlay {
                        if isLoadingPreview {
                            ProgressView("正在拉取候选章节正文…")
                                .padding()
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
            }
            .navigationTitle("单章换源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { startSearch() }
            .onDisappear { searchTask?.cancel() }
        }
    }

    private func startSearch() {
        searchTask?.cancel()
        candidates = []
        errorMessage = nil
        isSearching = true
        searchTask = Task {
            let stream = await switchService.candidateUpdates(for: book, sources: sources)
            for await updated in stream {
                guard !Task.isCancelled else { return }
                await MainActor.run { candidates = updated }
            }
            await MainActor.run { isSearching = false }
        }
    }

    private func loadCandidateChapter(_ candidate: BookSourceCandidate) {
        guard let source = sources.first(where: { $0.bookSourceUrl == candidate.book.origin }) else {
            errorMessage = "未找到对应书源"
            return
        }
        isLoadingPreview = true
        errorMessage = nil
        var targetBook = book
        targetBook.durChapterIndex = chapter.index
        targetBook.durChapterTitle = chapter.title
        Task {
            let report = await switchService.prepareSwitch(current: targetBook, candidate: candidate.book, source: source)
            await MainActor.run {
                isLoadingPreview = false
                if let report, let verified = report.verifiedContent, !verified.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    previewTitle = verified.title ?? report.book.durChapterTitle ?? chapter.title
                    previewSourceName = source.bookSourceName
                    previewContent = verified.content
                } else {
                    errorMessage = report?.diagnostics.first(where: { $0.severity == .error })?.message ?? "该书源未返回匹配章节正文"
                }
            }
        }
    }
}

// MARK: - Bookshelf Batch Management

struct BookshelfManageView: View {
    @EnvironmentObject private var library: BookLibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedURLs = Set<String>()
    @State private var query = ""
    @State private var showsGroupSheet = false
    @State private var confirmsDelete = false

    private var filteredBooks: [Book] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return library.books }
        return library.books.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.author.localizedCaseInsensitiveContains(trimmed)
                || $0.originName.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        ReadingNavigationStack {
            List {
                ForEach(filteredBooks) { book in
                    let isSelected = selectedURLs.contains(book.bookUrl)
                    Button {
                        if isSelected { selectedURLs.remove(book.bookUrl) }
                        else { selectedURLs.insert(book.bookUrl) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isSelected ? ReadingTheme.accent : .secondary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(book.name).font(.headline).foregroundStyle(.primary)
                                Text("\(book.author.isEmpty ? "未知作者" : book.author) · \(book.origin == "local" ? "本地" : book.originName)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if !book.canUpdate {
                                Text("禁更").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                }
            }
            .searchable(text: $query, prompt: "搜索书名、作者或书源")
            .navigationTitle("书架管理（\(selectedURLs.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(selectedURLs.count == filteredBooks.count && !filteredBooks.isEmpty ? "取消全选" : "全选") {
                        if selectedURLs.count == filteredBooks.count {
                            selectedURLs.removeAll()
                        } else {
                            selectedURLs = Set(filteredBooks.map(\.bookUrl))
                        }
                    }
                    .disabled(filteredBooks.isEmpty)
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button("分组") { showsGroupSheet = true }
                        .disabled(selectedURLs.isEmpty)
                    Menu("更新开关") {
                        Button("允许更新") {
                            let targets = selectedURLs
                            Task { await library.setCanUpdate(true, forBookURLs: targets) }
                        }
                        Button("禁止更新") {
                            let targets = selectedURLs
                            Task { await library.setCanUpdate(false, forBookURLs: targets) }
                        }
                    }
                    .disabled(selectedURLs.isEmpty)
                    Spacer()
                    Button("删除（\(selectedURLs.count)）", role: .destructive) {
                        confirmsDelete = true
                    }
                    .disabled(selectedURLs.isEmpty)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.bar)
            }
            .sheet(isPresented: $showsGroupSheet) {
                ReadingNavigationStack {
                    List {
                        Button("清除分组（未分组）") {
                            let targets = selectedURLs
                            showsGroupSheet = false
                            Task { await library.setGroup(0, forBookURLs: targets) }
                        }
                        ForEach(library.customGroups) { group in
                            Button(group.groupName) {
                                let targets = selectedURLs
                                showsGroupSheet = false
                                Task { await library.setGroup(group.groupId, forBookURLs: targets) }
                            }
                        }
                    }
                    .navigationTitle("批量移动到分组")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { showsGroupSheet = false } }
                    }
                }
            }
            .confirmationDialog("从书架删除选中的 \(selectedURLs.count) 本书？", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    let targets = selectedURLs
                    selectedURLs.removeAll()
                    Task { await library.remove(bookURLs: targets) }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }
}
