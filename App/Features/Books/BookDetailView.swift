import SwiftUI

struct BookDetailView: View {
    @EnvironmentObject private var library: BookLibraryModel
    @EnvironmentObject private var sourceLibrary: SourceLibraryModel
    @EnvironmentObject private var replaceRules: ReplaceRuleLibraryModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var model: BookDetailViewModel
    @State private var showsSourceSwitch = false
    @State private var showsBookEditor = false
    @State private var showsChangeCover = false
    @State private var showsRemoveConfirmation = false
    @State private var showsTableOfContents = false
    @State private var warmedReader: ReaderViewModel?
    @State private var openedReader: ReaderViewModel?
    @State private var opening: Task<Void, Never>?

    init(searchBook: SearchBook, source: BookSource) {
        _model = StateObject(wrappedValue: BookDetailViewModel(searchBook: searchBook, source: source))
    }

    init(book: Book, source: BookSource) {
        _model = StateObject(wrappedValue: BookDetailViewModel(book: book, source: source))
    }

    init(demoBook: Book, source: BookSource, chapters: [BookChapter]) {
        _model = StateObject(wrappedValue: BookDetailViewModel(demoBook: demoBook, source: source, chapters: chapters))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hero
                if let intro = MetadataTextSanitizer().clean(model.book.customIntro ?? model.book.intro), !intro.isEmpty {
                    ReadingSoftCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Capsule()
                                    .fill(ReadingTheme.prismVerticalGradient)
                                    .frame(width: 3.5, height: 15)
                                Text("简介")
                                    .font(.headline)
                                    .foregroundStyle(ReadingTheme.ink)
                            }
                            Text(intro)
                                .font(.subheadline)
                                .foregroundStyle(ReadingTheme.secondaryInk)
                                .lineSpacing(5)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                    }
                }
                chapterCard
                if model.isCaching || model.cacheCompleted > 0 { cacheProgressCard }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 30)
        }
        .background {
            ReadingTheme.canvas.ignoresSafeArea()
                .overlay(alignment: .top) {
                    ReadingAmbientHeaderBackdrop(height: 200)
                }
        }
        .navigationTitle("书籍详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("换源", systemImage: "arrow.triangle.2.circlepath") { showsSourceSwitch = true }
                        .disabled(sourceLibrary.sources.filter(\.enabled).count < 2)
                    Button("编辑书籍信息", systemImage: "pencil") { showsBookEditor = true }
                    Button("更换封面", systemImage: "photo") { showsChangeCover = true }
                        .disabled(sourceLibrary.sources.filter(\.enabled).isEmpty)
                    Button("允许更新", systemImage: model.book.canUpdate ? "checkmark" : "circle") {
                        model.toggleCanUpdate()
                        Task { await saveCurrentBook() }
                    }
                    Button("刷新", systemImage: "arrow.clockwise") {
                        Task {
                            let requestedBook = model.book
                            let oldURL = model.book.bookUrl
                            let wasInLibrary = library.contains(model.book)
                            await model.refresh(sources: sourceLibrary.sources, persistDirectory: false, commitSourceSwitch: { report in
                                guard wasInLibrary else { return true }
                                return await library.commitSourceSwitch(oldBookURL: oldURL, report: report)
                            }, commitPreparedUpdate: { report in
                                guard wasInLibrary else { return true }
                                return await library.commitPreparedUpdate(requestedBook: requestedBook, report: report)
                            })
                            if wasInLibrary, oldURL == model.book.bookUrl, model.state == .ready {
                                await saveLoadedDirectory()
                            }
                        }
                    }
                    if model.source.loginUrl?.isEmpty == false || model.source.loginUi?.isEmpty == false {
                        NavigationLink {
                            SourceLoginView(source: model.source)
                        } label: {
                            Label("登录", systemImage: "person.badge.key")
                        }
                    }
                    ReadingShareLink(item: model.book.bookUrl) {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                    Divider()
                    Button("缓存接下来 10 章", systemImage: "arrow.down.circle") { model.cacheNextTen() }
                        .disabled(model.chapters.isEmpty || model.isCaching)
                    Button("缓存剩余章节", systemImage: "square.and.arrow.down.on.square") { model.cacheRemaining() }
                        .disabled(model.chapters.isEmpty || model.isCaching)
                    if model.isCaching {
                        Divider()
                        Button("停止缓存", systemImage: "stop.circle", role: .destructive) { model.cancelCaching() }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task {
            model.restoreSourceAfterReading(from: library.books, sources: sourceLibrary.sources)
            let oldURL = model.book.bookUrl
            let shouldPersistUpdate = library.contains(model.book)
            if let stored = library.books.first(where: { $0.bookUrl == oldURL }) {
                model.restoreLibraryBook(from: stored, sources: sourceLibrary.sources)
            }
            let requestedBook = model.book
            let startsLoad = model.state == .idle
            await model.load(sources: sourceLibrary.sources, persistDirectory: false, runPreUpdateScript: shouldPersistUpdate, commitSourceSwitch: { report in
                guard shouldPersistUpdate else { return true }
                return await library.commitSourceSwitch(oldBookURL: oldURL, report: report)
            }, commitPreparedUpdate: { report in
                guard shouldPersistUpdate else { return true }
                return await library.commitPreparedUpdate(requestedBook: requestedBook, report: report)
            })
            if library.contains(model.book) {
                if let stored = library.books.first(where: { $0.bookUrl == model.book.bookUrl }) {
                    model.restoreUserSettings(from: stored)
                    model.restoreReadingProgress(from: stored)
                }
                if startsLoad, !model.usedStoredDirectory, oldURL == model.book.bookUrl, model.state == .ready {
                    await saveLoadedDirectory()
                }
            }
        }
        .task(id: model.chapters.isEmpty ? nil : model.book) {
            warmedReader = nil
            guard !model.chapters.isEmpty, !ProcessInfo.processInfo.arguments.contains("-uiDemo") else { return }
            let reader = await ReaderViewModel.cachedOpening(book: model.book, chapters: model.chapters, source: model.source,
                                                             rules: replaceRules.rules, speculative: true)
            if !Task.isCancelled, reader.hasLoadedCurrentChapter { warmedReader = reader }
        }
        .onDisappear { opening?.cancel(); warmedReader = nil }
        .readingNavigationDestination(isPresented: Binding(
            get: { openedReader != nil }, set: { if !$0 { openedReader = nil } }
        )) {
            if let openedReader { ReaderView(prepared: openedReader) }
        }
        .sheet(isPresented: $showsBookEditor) {
            BookInfoEditView(book: model.book) { updated in
                model.applyEditedBook(updated)
                if library.contains(updated) {
                    _ = await library.addOrUpdate(updated)
                }
            }
        }
        .sheet(isPresented: $showsChangeCover) {
            ChangeCoverView(book: model.book, sources: sourceLibrary.sources) { coverURL in
                model.setCustomCover(coverURL)
                if library.contains(model.book) {
                    Task { _ = await library.addOrUpdate(model.book) }
                }
            }
        }
        .sheet(isPresented: $showsSourceSwitch) {
            ReadingNavigationStack {
                SourceSwitchView(book: model.book, sources: sourceLibrary.sources) { report, source in
                    let oldURL = model.book.bookUrl
                    if library.contains(model.book) {
                        guard await library.commitSourceSwitch(oldBookURL: oldURL, report: report) else { return false }
                    }
                    model.applySourceSwitch(report, source: source)
                    return true
                }
            }
        }
        .fullScreenCover(isPresented: $showsTableOfContents) {
            BookTableOfContentsView(book: model.book, chapters: model.chapters, source: model.source)
        }
        .confirmationDialog("从书架移除《\(model.book.name)》？", isPresented: $showsRemoveConfirmation) {
            Button("移出书架", role: .destructive) {
                Task { await library.remove(bookURL: model.book.bookUrl) }
            }
            Button("取消", role: .cancel) { }
        }
    }

    private var cacheProgressCard: some View {
        ReadingCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(model.isCaching ? "正在缓存章节" : "章节缓存完成", systemImage: model.isCaching ? "arrow.down.circle.fill" : "checkmark.circle.fill")
                        .font(.headline)
                    Spacer()
                    Text("\(model.cacheCompleted)/\(model.cacheTotal)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                ReadingProgressLine(value: Double(model.cacheCompleted) / Double(max(model.cacheTotal, 1)))
                if model.isCaching {
                    Button("停止缓存", role: .destructive) { model.cancelCaching() }
                        .font(.subheadline)
                }
            }
        }
    }

    private var hero: some View {
        ReadingSoftCard(prismRim: true, layered: true) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 18) {
                    BookCoverArtwork(
                        title: model.book.name,
                        author: model.book.author,
                        remoteURL: model.book.customCoverUrl ?? model.book.coverUrl,
                        width: 90,
                        height: 128,
                        source: model.source
                    )
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.book.name)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(ReadingTheme.ink)
                            .lineLimit(3)
                        Text(model.book.author.isEmpty ? "未知作者" : model.book.author)
                            .font(.subheadline)
                            .foregroundStyle(ReadingTheme.secondaryInk)
                        HStack(spacing: 6) {
                            if let kind = model.book.kind, !kind.isEmpty {
                                StatusPill(text: kind, color: ReadingTheme.ink)
                            }
                            StatusPill(text: model.source.bookSourceName, color: ReadingTheme.secondaryInk, systemImage: "globe")
                        }
                        .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                if let latest = model.book.latestChapterTitle, !latest.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.caption2)
                            .foregroundStyle(ReadingTheme.prismDetail)
                        Text("更新至 \(latest)")
                            .font(.caption)
                            .foregroundStyle(ReadingTheme.secondaryInk)
                            .lineLimit(2)
                    }
                }
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(spacing: 12) { readingActions }
                    } else {
                        HStack(spacing: 12) { readingActions }
                    }
                }
                .controlSize(.large)
            }
            .padding(18)
        }
        .padding(.top, 12)
    }

    @ViewBuilder
    private var readingActions: some View {
        Group {
            if ProcessInfo.processInfo.arguments.contains("-uiDemo") {
                NavigationLink {
                    ReaderView(demoBook: model.book, chapters: model.chapters, initialIndex: model.book.durChapterIndex, content: DemoContent.readerText)
                } label: { readingLabel }
            } else {
                Button(action: openReader) { readingLabel }
            }
        }
        .readingProminentButtonStyle()
        .disabled(model.chapters.isEmpty)
        Button {
            if library.contains(model.book) {
                showsRemoveConfirmation = true
            } else {
                Task { await saveCurrentBook() }
            }
        } label: {
            Label(
                library.contains(model.book) ? "已在书架" : "加入书架",
                systemImage: library.contains(model.book) ? "checkmark" : "plus"
            )
            .font(.subheadline)
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, minHeight: 28)
        }
        .readingSecondaryButtonStyle()
    }

    private var readingLabel: some View {
        Text(model.book.durChapterIndex > 0 || model.book.durChapterPos > 0 ? "继续阅读" : "开始阅读")
            .font(.body.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 28)
    }

    private func openReader() {
        opening?.cancel()
        opening = Task {
            let reader = await ReaderViewModel.cachedOpening(book: model.book, chapters: model.chapters, source: model.source,
                                                             rules: replaceRules.rules, reusing: warmedReader)
            guard !Task.isCancelled else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = reader.hasLoadedCurrentChapter
            withTransaction(transaction) { openedReader = reader }
        }
    }

    private func saveCurrentBook() async {
        await library.addOrUpdate(model.book, chapters: model.chapters)
        if let stored = library.books.first(where: { $0.bookUrl == model.book.bookUrl }) {
            model.restoreReadingProgress(from: stored)
        }
    }

    private func saveLoadedDirectory() async {
        let report = BookSourceSwitchReport(book: model.book, chapters: model.chapters, exactChapterMatch: true)
        if !(await library.commitSourceSwitch(oldBookURL: model.book.bookUrl, report: report)) {
            model.reportDirectorySaveFailure(library.errorMessage)
        }
    }

    private var chapterCard: some View {
        ReadingSoftCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Capsule()
                        .fill(ReadingTheme.prismVerticalGradient)
                        .frame(width: 3.5, height: 15)
                    Text("目录")
                        .font(.headline)
                        .foregroundStyle(ReadingTheme.ink)
                    Spacer()
                    Text("\(model.chapters.count) 章")
                        .font(.caption)
                        .foregroundStyle(ReadingTheme.secondaryInk)
                }
                .padding(.bottom, 12)
                if model.state == .loading || model.state == .idle {
                    HStack { Spacer(); ProgressView("正在解析目录…"); Spacer() }.padding(.vertical, 28)
                } else if model.state == .findingSource {
                    HStack { Spacer(); ProgressView("当前源不可用，正在自动寻找可用源…"); Spacer() }
                        .padding(.vertical, 28)
                } else if model.state == .failed {
                    ReadingUnavailableView(
                        "没有找到可用目录",
                        systemImage: "exclamationmark.arrow.triangle.2.circlepath",
                        description: Text("已自动尝试其他可搜索书源，可稍后刷新重试或手动换源。")
                    )
                    .padding(.vertical, 12)
                } else {
                    ForEach(Array(model.chapters.filter { !$0.isVolume }.prefix(8).enumerated()), id: \.element.id) { offset, chapter in
                        if offset > 0 { Divider() }
                        if chapter.isVolume {
                            Text(chapter.title).font(.subheadline.bold()).foregroundStyle(ReadingTheme.accent)
                                .padding(.vertical, 12)
                        } else {
                            NavigationLink {
                                ReaderView(
                                    book: model.book,
                                    chapters: model.chapters,
                                    initialIndex: chapter.index,
                                    source: model.source
                                )
                            } label: {
                                HStack(spacing: 12) {
                                    Text(String(format: "%02d", chapter.index + 1))
                                        .font(.caption.monospacedDigit()).foregroundStyle(.tertiary).frame(width: 28)
                                    Text(chapter.title).font(.subheadline).foregroundStyle(ReadingTheme.ink).lineLimit(2)
                                    Spacer()
                                    if chapter.isVip { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.orange) }
                                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 12)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if model.chapters.count > 8 {
                        Divider()
                        Button {
                            showsTableOfContents = true
                        } label: {
                            Label("查看全部目录", systemImage: "list.bullet")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.top, 12)
                                .padding(.bottom, 4)
                        }
                    }
                }
            }
            .padding(18)
        }
    }
}

private struct BookTableOfContentsView: View {
    @Environment(\.dismiss) private var dismiss
    let book: Book
    let chapters: [BookChapter]
    let source: BookSource
    @State private var searchText = ""
    @State private var descending = false
    @State private var selectedChapter: BookChapter?

    private var displayedChapters: [BookChapter] {
        let filtered = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? chapters
            : chapters.filter { $0.title.localizedCaseInsensitiveContains(searchText) }
        return descending ? Array(filtered.reversed()) : filtered
    }

    var body: some View {
        ReadingNavigationStack {
            List(displayedChapters) { chapter in
                if chapter.isVolume {
                    Text(chapter.title).font(.headline).foregroundStyle(ReadingTheme.accent)
                } else {
                    Button { selectedChapter = chapter } label: {
                        HStack(spacing: 12) {
                            Text("\(chapter.index + 1)")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                            Text(chapter.title).lineLimit(2)
                                .foregroundStyle(chapter.index == book.durChapterIndex ? ReadingTheme.accent : .primary)
                            if chapter.isVip { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.orange) }
                            Spacer()
                            ChapterAvailabilityIcon(bookURL: book.bookUrl, chapterURL: chapter.url, sourceID: source.id)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .readingNavigationDestination(isPresented: Binding(
                get: { selectedChapter != nil }, set: { if !$0 { selectedChapter = nil } }
            )) {
                if let chapter = selectedChapter {
                    ReaderView(book: book, chapters: chapters, initialIndex: chapter.index, source: source)
                }
            }
            .searchable(text: $searchText, prompt: "搜索目录")
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(descending ? "正序" : "倒序", systemImage: "arrow.up.arrow.down") {
                        descending.toggle()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Text(book.durChapterTitle ?? "尚未阅读").lineLimit(1)
                    Spacer()
                    Text("\(min(book.durChapterIndex + 1, chapters.count))/\(chapters.count)")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.caption)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.bar)
            }
        }
    }
}
