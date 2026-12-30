import AVFoundation
import MediaPlayer
import SafariServices
import SwiftUI
import UIKit

struct ReaderChapterCommentsView: View {
    let target: ReaderChapterCommentsTarget

    @Environment(\.dismiss) private var dismiss
    @State private var state: StateOfComments = .loading
    @State private var attempt = 0
    @State private var showsSourcePage = false
    @State private var pages = ReaderChapterCommentPages()
    @State private var more: MoreComments = .idle

    private enum StateOfComments {
        case loading, loaded, page(URL), failed(String)
    }

    private enum MoreComments { case idle, loading(URL), failed(String) }

    var body: some View {
        ReadingNavigationStack {
            List {
                Section {
                    if target.source.ruleReview?.supportsChapterComments == true ||
                        target.source.ruleReview?.supportsChapterCommentsPage == true {
                        sourceComments
                    }
                    if let official = target.official {
                        Link(destination: official.url) {
                            Label("在\(official.platformName)查看此章", systemImage: "arrow.up.right.square")
                        }
                        .accessibilityIdentifier("reader.comments.officialChapter")
                    }
                } header: {
                    Text(target.chapter.title)
                } footer: {
                    if let official = target.official {
                        if official.platform == .fanqie {
                            Text("在官方章节页进入番茄小说 App，在章节结尾选择「\(official.discussionName)」。")
                        } else {
                            Text("打开官方章节后，在阅读页选择「\(official.discussionName)」。")
                        }
                    }
                }
            }
            .navigationTitle("本章评论")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .accessibilityIdentifier("reader.comments.close")
                }
            }
        }
        .readingPresentationDetents([.medium, .large])
        .readingPresentationDragIndicator()
        .sheet(isPresented: $showsSourcePage) {
            if case .page(let url) = state {
                ReaderCommentsBrowser(url: url, close: { showsSourcePage = false })
                    .ignoresSafeArea()
            }
        }
        .task(id: attempt) {
            let service = NetworkBookService()
            if case .loading(let nextURL) = more {
                do {
                    let page = try await service.loadChapterCommentsPage(
                        book: target.book, chapter: target.chapter, source: target.source, nextPageURL: nextURL
                    )
                    guard !Task.isCancelled else { return }
                    pages.append(page, requestedURL: nextURL)
                    more = .idle
                } catch {
                    guard !Task.isCancelled else { return }
                    more = .failed(error.localizedDescription)
                }
                return
            }
            guard case .loading = state else { return }
            do {
                if target.source.ruleReview?.supportsChapterComments == true {
                    let page = try await service.loadChapterCommentsPage(
                        book: target.book, chapter: target.chapter, source: target.source
                    )
                    guard !Task.isCancelled else { return }
                    pages.append(page, requestedURL: nil)
                    state = .loaded
                } else if target.source.ruleReview?.supportsChapterCommentsPage == true {
                    let url = try await service.chapterCommentsPageURL(
                        book: target.book, chapter: target.chapter, source: target.source
                    )
                    guard !Task.isCancelled else { return }
                    state = .page(url)
                }
            } catch {
                guard !Task.isCancelled else { return }
                state = .failed(error.localizedDescription)
            }
        }
    }

    @ViewBuilder private var sourceComments: some View {
        switch state {
        case .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("正在加载评论")
            }
        case .page:
            Button {
                showsSourcePage = true
            } label: {
                Label("打开书源评论页", systemImage: "safari")
            }
            .accessibilityIdentifier("reader.comments.sourcePage")
        case .failed(let message):
            Text(message)
                .accessibilityIdentifier("reader.comments.error")
            Button("重试") {
                state = .loading
                attempt += 1
            }
            .accessibilityIdentifier("reader.comments.retry")
        case .loaded:
            if pages.comments.isEmpty, pages.nextPageURL == nil {
                Text("本章暂无评论")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("reader.comments.empty")
            } else {
                ForEach(pages.comments) { comment in
                    VStack(alignment: .leading, spacing: 6) {
                        if let author = comment.author {
                            Text(author).font(.subheadline.weight(.semibold))
                        }
                        Text(comment.content).textSelection(.enabled)
                        if let postedAt = comment.postedAt {
                            Text(postedAt).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 3)
                }
                if let nextURL = pages.nextPageURL {
                    switch more {
                    case .loading:
                        ProgressView("正在加载更多评论")
                    case .idle:
                        Button("加载更多") { loadMore(nextURL) }
                            .accessibilityIdentifier("reader.comments.more")
                    case .failed(let message):
                        Text(message).accessibilityIdentifier("reader.comments.moreError")
                        Button("重试加载更多") { loadMore(nextURL) }
                            .accessibilityIdentifier("reader.comments.retryMore")
                    }
                }
            }
        }
    }

    private func loadMore(_ url: URL) {
        guard pages.nextPageURL == url else { return }
        if case .loading = more { return }
        more = .loading(url)
        attempt += 1
    }
}

private struct ReaderCommentsBrowser: UIViewControllerRepresentable {
    let url: URL
    let close: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(close: close) }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let close: () -> Void
        init(close: @escaping () -> Void) { self.close = close }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { close() }
    }
}

struct ReaderCopyTextTarget: Identifiable {
    let id = UUID()
    let text: String
    var isTitle: Bool = false
}

struct ReaderQuickReplaceTarget: Identifiable {
    let id = UUID()
    let text: String
    var isTitle: Bool = false
}

struct ReaderTextCopySheet: View {
    let target: ReaderCopyTextTarget
    let onCopied: (String) -> Void
    let onAddReplaceRule: (String, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selectedText = ""

    private var activeText: String {
        selectedText.isEmpty ? target.text : selectedText
    }

    var body: some View {
        ReadingNavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: selectedText.isEmpty ? "hand.tap" : "selection.pin.in.out")
                        .font(.caption)
                    Text(selectedText.isEmpty ? "可直接操作整段，或拖动精确选择局部文字" : "已选择 \(selectedText.count) 字")
                        .font(.caption)
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 8)

                SelectableCopyTextView(text: target.text, selectedText: $selectedText)
                    .padding(.horizontal, 16)

                HStack(spacing: 12) {
                    Button {
                        let text = activeText
                        UIPasteboard.general.string = text
                        onCopied(text)
                        dismiss()
                    } label: {
                        Label(selectedText.isEmpty ? "复制本段" : "复制所选", systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .readingSecondaryButtonStyle()
                    .accessibilityIdentifier("reader.copySheet.copy")

                    Button {
                        let text = activeText
                        onAddReplaceRule(text, target.isTitle)
                    } label: {
                        Label(selectedText.isEmpty ? "加入净化" : "净化所选", systemImage: "wand.and.stars")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("reader.copySheet.purify")
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .navigationTitle("选择文字")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .readingPresentationDetents([.medium, .large])
        .readingPresentationDragIndicator()
    }
}

private struct SelectableCopyTextView: UIViewRepresentable {
    let text: String
    @Binding var selectedText: String

    func makeCoordinator() -> Coordinator { Coordinator(selectedText: $selectedText) }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.delegate = context.coordinator
        tv.font = .preferredFont(forTextStyle: .body)
        tv.backgroundColor = .clear
        tv.textContainerInset = UIEdgeInsets(top: 8, left: 4, bottom: 8, right: 4)
        tv.text = text
        return tv
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        context.coordinator.selectedText = $selectedText
        if uiView.text != text { uiView.text = text }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var selectedText: Binding<String>

        init(selectedText: Binding<String>) {
            self.selectedText = selectedText
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let range = textView.selectedRange
            let next: String
            if range.length > 0, NSMaxRange(range) <= textView.textStorage.length {
                next = (textView.textStorage.string as NSString)
                    .substring(with: range)
                    .replacingOccurrences(of: "\u{FFFC}", with: "")
                    .replacingOccurrences(of: "\u{2009}", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                next = ""
            }
            if selectedText.wrappedValue != next {
                DispatchQueue.main.async { [selectedText] in
                    if selectedText.wrappedValue != next {
                        selectedText.wrappedValue = next
                    }
                }
            }
        }
    }
}

struct ReaderQuickReplaceSheet: View {
    private enum ScopeChoice: Int, Identifiable {
        case currentBook = 0
        case currentSource = 1
        case allBooks = 2
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .currentBook: "仅本书"
            case .currentSource: "当前书源"
            case .allBooks: "全部书籍"
            }
        }
    }

    let target: ReaderQuickReplaceTarget
    let book: Book
    let chapterTitle: String
    let chapterContent: String
    let usesReplaceRulesForBook: Bool
    let onSaved: (ReplaceRule) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: ReplaceRuleLibraryModel
    @State private var pattern: String
    @State private var replacement = ""
    @State private var name = ""
    @State private var isRegex = false
    @State private var scopeTitle: Bool
    @State private var scopeContent: Bool
    @State private var scopeChoice: ScopeChoice
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(
        target: ReaderQuickReplaceTarget,
        book: Book,
        chapterTitle: String,
        chapterContent: String,
        usesReplaceRulesForBook: Bool,
        onSaved: @escaping (ReplaceRule) -> Void
    ) {
        self.target = target
        self.book = book
        self.chapterTitle = chapterTitle
        self.chapterContent = chapterContent
        self.usesReplaceRulesForBook = usesReplaceRulesForBook
        self.onSaved = onSaved
        _pattern = State(initialValue: target.text)
        _scopeTitle = State(initialValue: target.isTitle)
        _scopeContent = State(initialValue: !target.isTitle)
        _scopeChoice = State(initialValue: book.name.isEmpty ? .allBooks : .currentBook)
    }

    private var availableScopes: [ScopeChoice] {
        var result: [ScopeChoice] = []
        if !book.name.isEmpty { result.append(.currentBook) }
        if !book.origin.isEmpty, book.origin != "local" { result.append(.currentSource) }
        result.append(.allBooks)
        return result
    }

    private var resolvedScope: String? {
        switch scopeChoice {
        case .currentBook: book.name.isEmpty ? nil : book.name
        case .currentSource: (!book.origin.isEmpty && book.origin != "local") ? book.origin : nil
        case .allBooks: nil
        }
    }

    private var scopeDescription: String {
        switch scopeChoice {
        case .currentBook:
            return "仅对《\(book.name)》生效，之后章节不再显示该内容。"
        case .currentSource:
            let label = book.originName.isEmpty ? book.origin : book.originName
            return "对书源「\(label)」的所有书籍生效。"
        case .allBooks:
            return "对书架中所有开启净化规则的书籍生效。"
        }
    }

    private var matchSummary: (text: String, icon: String, tint: Color) {
        guard !pattern.isEmpty else {
            return ("请输入要净化的文字", "exclamationmark.circle", .secondary)
        }
        guard scopeTitle || scopeContent else {
            return ("请至少选择「正文」或「章节标题」", "exclamationmark.triangle", .orange)
        }
        if isRegex {
            if pattern.hasSuffix("|"), !pattern.hasSuffix("\\|") {
                return ("正则不能以空分支 | 结尾", "xmark.octagon", .red)
            }
            do {
                let regex = try NSRegularExpression(pattern: pattern)
                let titleHits = scopeTitle ? regex.numberOfMatches(in: chapterTitle, range: NSRange(chapterTitle.startIndex..., in: chapterTitle)) : 0
                let bodyHits = scopeContent ? regex.numberOfMatches(in: chapterContent, range: NSRange(chapterContent.startIndex..., in: chapterContent)) : 0
                return Self.formatHitSummary(titleHits: titleHits, bodyHits: bodyHits)
            } catch {
                return ("正则语法错误：\(error.localizedDescription)", "xmark.octagon", .red)
            }
        } else {
            let titleHits = scopeTitle ? Self.literalMatchCount(of: pattern, in: chapterTitle) : 0
            let bodyHits = scopeContent ? Self.literalMatchCount(of: pattern, in: chapterContent) : 0
            return Self.formatHitSummary(titleHits: titleHits, bodyHits: bodyHits)
        }
    }

    private static func literalMatchCount(of needle: String, in haystack: String) -> Int {
        guard !needle.isEmpty, !haystack.isEmpty else { return 0 }
        var count = 0
        var start = haystack.startIndex
        while start < haystack.endIndex,
              let range = haystack.range(of: needle, range: start..<haystack.endIndex) {
            count += 1
            start = range.upperBound
        }
        return count
    }

    private static func formatHitSummary(titleHits: Int, bodyHits: Int) -> (text: String, icon: String, tint: Color) {
        let total = titleHits + bodyHits
        if total == 0 {
            return ("当前章节未匹配到该文本（保存后仍会对其他章节生效）", "info.circle", .orange)
        }
        if titleHits > 0, bodyHits > 0 {
            return ("当前章节标题命中 \(titleHits) 处、正文命中 \(bodyHits) 处", "checkmark.circle.fill", .green)
        }
        if titleHits > 0 {
            return ("当前章节标题命中 \(titleHits) 处", "checkmark.circle.fill", .green)
        }
        return ("当前章节正文命中 \(bodyHits) 处", "checkmark.circle.fill", .green)
    }

    private var canSave: Bool {
        !isSaving && !pattern.isEmpty && (scopeTitle || scopeContent)
    }

    var body: some View {
        ReadingNavigationStack {
            Form {
                Section {
                    ReadingTextField("要去除或替换的文字", text: $pattern, axis: .vertical)
                        .font(.body.monospaced())
                        .accessibilityIdentifier("reader.quickReplace.pattern")
                    let summary = matchSummary
                    Label(summary.text, systemImage: summary.icon)
                        .font(.footnote)
                        .foregroundStyle(summary.tint)
                } header: {
                    Text("匹配内容")
                } footer: {
                    Text("已填入所选文字，可直接增删微调。默认按原文精确匹配，含标点或网址也安全。")
                }

                Section("替换为") {
                    ReadingTextField("留空即删除（去除广告）", text: $replacement, axis: .vertical)
                        .font(.body.monospaced())
                        .accessibilityIdentifier("reader.quickReplace.replacement")
                }

                Section {
                    Picker("作用范围", selection: $scopeChoice) {
                        ForEach(availableScopes) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("作用范围")
                } footer: {
                    Text(scopeDescription)
                }

                Section {
                    TextField(ReplaceRuleLibraryModel.suggestedQuickRuleName(for: pattern), text: $name)
                        .accessibilityIdentifier("reader.quickReplace.name")
                    Toggle("净化正文", isOn: $scopeContent)
                    Toggle("净化章节标题", isOn: $scopeTitle)
                    Toggle("使用正则表达式", isOn: $isRegex)
                } header: {
                    Text("规则选项")
                } footer: {
                    if !usesReplaceRulesForBook {
                        Text("本书当前关闭了净化规则，保存后将自动为本书开启并立即重新净化。")
                    }
                }
            }
            .navigationTitle("加入净化规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中…" : "加入并净化") {
                        saveRule()
                    }
                    .disabled(!canSave)
                    .accessibilityIdentifier("reader.quickReplace.save")
                }
            }
            .alert("无法保存净化规则", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .readingPresentationDetents([.medium, .large])
        .readingPresentationDragIndicator()
    }

    private func saveRule() {
        let rule = library.makeQuickRule(
            pattern: pattern,
            replacement: replacement,
            name: name,
            scope: resolvedScope,
            scopeTitle: scopeTitle,
            scopeContent: scopeContent,
            isRegex: isRegex
        )
        isSaving = true
        Task {
            let saved = await library.saveQuickRule(rule)
            isSaving = false
            if saved {
                onSaved(rule)
                dismiss()
            } else {
                let message = library.notice?.detail ?? "保存失败"
                library.notice = nil
                errorMessage = message
            }
        }
    }
}

extension NSAttributedString.Key {
    static let legadoInteractiveImage = NSAttributedString.Key("legado.interactiveImage")
}

final class ReaderInlineImageAttachment: NSTextAttachment {
    let descriptor: ChapterImageDescriptor

    init(descriptor: ChapterImageDescriptor) {
        self.descriptor = descriptor
        super.init(data: nil, ofType: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

@MainActor
extension Notification.Name {
    static let readerInlineImageDidLoad = Notification.Name("LegadoReaderInlineImageDidLoad")
}

@MainActor
final class ReaderInlineImageCache {
    static let shared = ReaderInlineImageCache()

    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: Set<String> = []
    private var failed: Set<String> = []
    private var activeSource: BookSource?
    private var activeBook: Book?
    private var activeChapter: BookChapter?

    private init() {
        cache.totalCostLimit = 32 * 1024 * 1024
    }

    func updateContext(source: BookSource?, book: Book?, chapter: BookChapter?) {
        let contextChanged = activeSource?.id != source?.id
            || activeBook?.bookUrl != book?.bookUrl
            || activeChapter?.url != chapter?.url
        activeSource = source
        activeBook = book
        activeChapter = chapter
        if contextChanged {
            failed.removeAll()
        }
    }

    func resetFailures() {
        failed.removeAll()
    }

    private func cacheKey(for address: String, source: BookSource?) -> String {
        "\(source?.id ?? "")|\(address)"
    }

    func cachedImage(for address: String, source: BookSource? = nil) -> UIImage? {
        let resolvedSource = source ?? activeSource
        return cache.object(forKey: cacheKey(for: address, source: resolvedSource) as NSString)
            ?? cache.object(forKey: address as NSString)
    }

    func didFail(for address: String, source: BookSource? = nil) -> Bool {
        let resolvedSource = source ?? activeSource
        return failed.contains(cacheKey(for: address, source: resolvedSource))
    }

    func requestLoad(
        address: String,
        targetWidth: CGFloat,
        source explicitSource: BookSource? = nil,
        book explicitBook: Book? = nil,
        chapter explicitChapter: BookChapter? = nil
    ) {
        let source = explicitSource ?? activeSource ?? BookSource(bookSourceUrl: "", bookSourceName: "")
        let book = explicitBook ?? activeBook ?? Book(bookUrl: "", name: "", origin: source.bookSourceUrl)
        let chapter = explicitChapter ?? activeChapter ?? BookChapter(url: "", title: "", bookUrl: book.bookUrl, index: 0)
        let key = cacheKey(for: address, source: source)
        guard cache.object(forKey: key as NSString) == nil,
              !inFlight.contains(key),
              !failed.contains(key) else { return }
        inFlight.insert(key)
        let clampedWidth = max(targetWidth, 240)
        Task {
            defer {
                Task { @MainActor in self.inFlight.remove(key) }
            }
            do {
                let data = try await ChapterImageLoader().load(
                    address,
                    source: source,
                    book: book,
                    chapter: chapter
                )
                let decoded: UIImage?
                if let bitmap = await Task.detached(priority: .userInitiated, operation: { () -> UIImage? in
                    guard let imgSource = CGImageSourceCreateWithData(data as CFData, nil),
                          let cg = CGImageSourceCreateThumbnailAtIndex(imgSource, 0, [
                              kCGImageSourceCreateThumbnailFromImageAlways: true,
                              kCGImageSourceCreateThumbnailWithTransform: true,
                              kCGImageSourceThumbnailMaxPixelSize: 2048,
                              kCGImageSourceShouldCacheImmediately: true
                          ] as CFDictionary) else { return nil }
                    return UIImage(cgImage: cg)
                }).value {
                    decoded = bitmap
                } else {
                    decoded = await MainActor.run {
                        ReaderSVGRenderer.shared.render(svgData: data, targetWidth: clampedWidth)
                    }
                }
                guard let image = decoded else { throw ChapterImageError.emptyImage }
                await MainActor.run {
                    let cost = (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0)
                    self.cache.setObject(image, forKey: key as NSString, cost: max(cost, 1))
                    NotificationCenter.default.post(name: .readerInlineImageDidLoad, object: address)
                }
            } catch {
                await MainActor.run {
                    self.failed.insert(key)
                    NotificationCenter.default.post(name: .readerInlineImageDidLoad, object: address)
                }
            }
        }
    }
}

@MainActor
enum ReaderAttributedContentBuilder {
    static func containsImageMarkup(_ text: String) -> Bool {
        text.range(of: "<img", options: .caseInsensitive) != nil
            || text.range(of: "<mip-img", options: .caseInsensitive) != nil
    }

    static func build(
        body: String,
        bodyAttributes: [NSAttributedString.Key: Any],
        contentWidth: CGFloat,
        fontSize: CGFloat,
        displayScale: CGFloat = UIScreen.main.scale,
        foregroundColor: UIColor = .label,
        baseURL: URL? = nil,
        maxImageHeight: CGFloat? = nil,
        defaultImageStyle: String? = nil,
        source: BookSource? = nil,
        book: Book? = nil,
        chapter: BookChapter? = nil
    ) -> NSAttributedString {
        guard containsImageMarkup(body) else {
            return NSAttributedString(string: body, attributes: bodyAttributes)
        }
        let tags = ChapterImageParser().imageTags(in: body, baseURL: baseURL)
        guard !tags.isEmpty else {
            return NSAttributedString(string: body, attributes: bodyAttributes)
        }

        let usableWidth = max(contentWidth, 120)
        let result = NSMutableAttributedString()
        var cursor = body.startIndex

        for (range, descriptor) in tags {
            if cursor < range.lowerBound {
                let textSegment = String(body[cursor..<range.lowerBound])
                result.append(NSAttributedString(string: textSegment, attributes: bodyAttributes))
            }
            if let built = makeAttachmentString(
                for: descriptor,
                bodyAttributes: bodyAttributes,
                usableWidth: usableWidth,
                maxImageHeight: maxImageHeight,
                defaultImageStyle: defaultImageStyle,
                fontSize: fontSize,
                displayScale: displayScale,
                foregroundColor: foregroundColor,
                source: source,
                book: book,
                chapter: chapter
            ) {
                if built.isBlock {
                    // Keep block image paragraph styles isolated from surrounding prose lines.
                    if result.length > 0, !result.string.hasSuffix("\n") {
                        result.append(NSAttributedString(string: "\n", attributes: bodyAttributes))
                    }
                    result.append(built.attributed)
                    if range.upperBound < body.endIndex, !body[range.upperBound...].hasPrefix("\n") {
                        result.append(NSAttributedString(string: "\n", attributes: bodyAttributes))
                    }
                } else {
                    // Add a subtle thin space before inline badges so they don't crowd punctuation.
                    if result.length > 0,
                       let lastScalar = result.string.unicodeScalars.last,
                       !CharacterSet.whitespacesAndNewlines.contains(lastScalar) {
                        result.append(NSAttributedString(string: "\u{2009}", attributes: bodyAttributes))
                    }
                    result.append(built.attributed)
                }
            }
            cursor = range.upperBound
        }

        if cursor < body.endIndex {
            let tail = String(body[cursor...])
            result.append(NSAttributedString(string: tail, attributes: bodyAttributes))
        }
        return result
    }

    private static func makeAttachmentString(
        for descriptor: ChapterImageDescriptor,
        bodyAttributes: [NSAttributedString.Key: Any],
        usableWidth: CGFloat,
        maxImageHeight: CGFloat?,
        defaultImageStyle: String?,
        fontSize: CGFloat,
        displayScale: CGFloat,
        foregroundColor: UIColor,
        source: BookSource?,
        book: Book?,
        chapter: BookChapter?
    ) -> (attributed: NSAttributedString, isBlock: Bool)? {
        let effectiveStyle = (descriptor.style ?? defaultImageStyle)?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let explicitInlineTextStyle = effectiveStyle == "TEXT"
        // Match Android Legado ReviewColumn (~0.85-0.9x text size) so inline comment bubbles stay smaller than body glyphs.
        let inlineTargetHeight = max(fontSize * 0.88, 14)

        var image: UIImage?
        var isFallbackBadge = false
        if let (mime, data) = ChapterImageParser.decodeDataURI(descriptor.rawAddress) {
            if isSVG(mime: mime, data: data) {
                image = ReaderSVGRenderer.shared.render(
                    svgData: data,
                    targetWidth: usableWidth,
                    inlineHeight: explicitInlineTextStyle ? inlineTargetHeight : nil,
                    scale: displayScale
                )
            } else {
                image = UIImage(data: data)
            }
            if image == nil, descriptor.clickJS != nil {
                isFallbackBadge = true
                image = makeFallbackBadgeImage(
                    title: "查看评论 〉",
                    width: min(usableWidth, 180),
                    fontSize: max(fontSize * 0.8, 13),
                    foreground: foregroundColor,
                    scale: displayScale
                )
            }
        } else if descriptor.url.lowercased().hasPrefix("http://") || descriptor.url.lowercased().hasPrefix("https://") {
            if let cached = ReaderInlineImageCache.shared.cachedImage(for: descriptor.rawAddress, source: source) {
                image = cached
            } else if ReaderInlineImageCache.shared.didFail(for: descriptor.rawAddress, source: source) {
                isFallbackBadge = true
                image = makeFallbackBadgeImage(
                    title: descriptor.clickJS != nil ? "查看评论 〉" : "插图加载失败",
                    width: min(usableWidth, 180),
                    fontSize: max(fontSize * 0.8, 13),
                    foreground: foregroundColor,
                    scale: displayScale
                )
            } else {
                ReaderInlineImageCache.shared.requestLoad(
                    address: descriptor.rawAddress,
                    targetWidth: usableWidth,
                    source: source,
                    book: book,
                    chapter: chapter
                )
                isFallbackBadge = true
                image = makeFallbackBadgeImage(
                    title: descriptor.clickJS != nil ? "查看评论 〉" : "插图加载中…",
                    width: min(usableWidth, 180),
                    fontSize: max(fontSize * 0.8, 13),
                    foreground: foregroundColor,
                    scale: displayScale
                )
            }
        } else if descriptor.clickJS != nil {
            isFallbackBadge = true
            image = makeFallbackBadgeImage(
                title: "查看评论 〉",
                width: min(usableWidth, 180),
                fontSize: max(fontSize * 0.8, 13),
                foreground: foregroundColor,
                scale: displayScale
            )
        }

        guard let image, image.size.width > 0, image.size.height > 0 else { return nil }
        let attachment = ReaderInlineImageAttachment(descriptor: descriptor)
        attachment.image = image

        let isSmallAutoInline = effectiveStyle == nil
            && !isFallbackBadge
            && image.size.width < 80
            && image.size.height < 80
        let isInline = (explicitInlineTextStyle || isSmallAutoInline) && (image.size.width / image.size.height <= 4)

        let drawSize: CGSize
        if isInline {
            let ratio = image.size.width / image.size.height
            let h = inlineTargetHeight
            drawSize = CGSize(width: min(h * ratio, usableWidth), height: h)
            let bodyFont = (bodyAttributes[.font] as? UIFont) ?? UIFont.systemFont(ofSize: fontSize)
            let yOffset = (bodyFont.ascender + bodyFont.descender - h) * 0.5
            attachment.bounds = CGRect(x: 0, y: yOffset, width: drawSize.width, height: drawSize.height)
        } else {
            let aspect = image.size.height / image.size.width
            var width: CGFloat
            if let requestedWidth = parsedRequestedWidth(descriptor.width, usableWidth: usableWidth) {
                width = min(max(requestedWidth, 16), usableWidth)
            } else if effectiveStyle == "FULL" || effectiveStyle == "SINGLE" {
                width = isFallbackBadge ? min(image.size.width, usableWidth) : usableWidth
            } else {
                width = min(image.size.width, usableWidth)
            }
            var height = max(width * aspect, 16)
            // Mirror Android Legado TextChapterLayout: in paged mode, clamp block image height
            // to the visible page height so images never clip or jam pagination.
            if let maxImageHeight, maxImageHeight > 48 {
                let cap = max(maxImageHeight - 16, 48)
                if height > cap {
                    width = max(width * (cap / height), 16)
                    height = cap
                }
            }
            drawSize = CGSize(width: width, height: height)
            attachment.bounds = CGRect(x: 0, y: 0, width: drawSize.width, height: drawSize.height)
        }

        var attributes: [NSAttributedString.Key: Any] = [
            .legadoInteractiveImage: descriptor
        ]
        let isBlock = !isInline
        if isBlock {
            let paragraph = NSMutableParagraphStyle()
            switch effectiveStyle {
            case "LEFT": paragraph.alignment = .left
            case "RIGHT": paragraph.alignment = .right
            default: paragraph.alignment = .center
            }
            paragraph.firstLineHeadIndent = 0
            paragraph.headIndent = 0
            paragraph.paragraphSpacingBefore = 6
            paragraph.paragraphSpacing = 8
            paragraph.lineSpacing = 0
            attributes[.paragraphStyle] = paragraph
        } else if let font = bodyAttributes[.font] {
            attributes[.font] = font
        }

        let output = NSMutableAttributedString(attachment: attachment)
        output.addAttributes(attributes, range: NSRange(location: 0, length: output.length))
        return (output, isBlock)
    }

    private static func parsedRequestedWidth(_ raw: String?, usableWidth: CGFloat) -> CGFloat? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasSuffix("%"), let pct = Double(trimmed.dropLast()), pct > 0 {
            return usableWidth * CGFloat(min(pct, 100)) / 100.0
        }
        let numeric = trimmed.lowercased().replacingOccurrences(of: "px", with: "")
        if let value = Double(numeric), value > 0 {
            return CGFloat(value)
        }
        return nil
    }

    static func makeFallbackBadgeImage(
        title: String,
        width: CGFloat,
        fontSize: CGFloat,
        foreground: UIColor,
        scale: CGFloat
    ) -> UIImage {
        let height = ceil(fontSize * 2.1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(scale, 1)
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
            let rect = CGRect(x: 1, y: 1, width: width - 2, height: height - 2)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: height / 2)
            foreground.withAlphaComponent(0.08).setFill()
            path.fill()
            foreground.withAlphaComponent(0.25).setStroke()
            path.lineWidth = 1
            path.stroke()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .medium),
                .foregroundColor: foreground.withAlphaComponent(0.85)
            ]
            let text = title as NSString
            let size = text.size(withAttributes: attrs)
            text.draw(at: CGPoint(x: (width - size.width) / 2, y: (height - size.height) / 2), withAttributes: attrs)
        }
    }

    private static func isSVG(mime: String?, data: Data) -> Bool {
        if mime?.lowercased().contains("svg") == true { return true }
        guard let prefix = String(data: data.prefix(256), encoding: .utf8)?.lowercased() else { return false }
        return prefix.contains("<svg")
    }
}

/// Fast, synchronous native SVG vector renderer for inline comment cards and badges.
@MainActor
final class ReaderSVGRenderer {
    static let shared = ReaderSVGRenderer()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 120
    }

    func render(svgData: Data, targetWidth: CGFloat, inlineHeight: CGFloat? = nil, scale: CGFloat = UIScreen.main.scale) -> UIImage? {
        guard !svgData.isEmpty else { return nil }
        let key = "\(svgData.hashValue)|\(Int(targetWidth.rounded()))|\(Int((inlineHeight ?? 0).rounded()))|\(Int(scale.rounded()))" as NSString
        if let cached = cache.object(forKey: key) { return cached }

        let parser = SVGDocumentParser()
        guard let doc = parser.parse(data: svgData), doc.viewBox.width > 0, doc.viewBox.height > 0 else {
            return nil
        }

        let vb = doc.viewBox
        let outSize: CGSize
        if let inlineHeight, vb.width / vb.height <= 4 {
            let ratio = vb.width / vb.height
            let h = inlineHeight
            outSize = CGSize(width: min(max(h * ratio, 12), targetWidth), height: max(h, 12))
        } else {
            let maxW = max(targetWidth, 60)
            let desiredW = vb.width >= 240 ? maxW : min(vb.width, maxW)
            let ratio = vb.height / vb.width
            outSize = CGSize(width: desiredW, height: max(desiredW * ratio, 16))
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = max(scale, 1)
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: outSize, format: format).image { rendererContext in
            let cg = rendererContext.cgContext
            cg.saveGState()
            cg.scaleBy(x: outSize.width / vb.width, y: outSize.height / vb.height)
            cg.translateBy(x: -vb.minX, y: -vb.minY)
            for node in doc.nodes {
                draw(node: node, in: cg, viewBox: vb)
            }
            cg.restoreGState()
        }
        cache.setObject(image, forKey: key)
        return image
    }

    private func draw(node: SVGNode, in cg: CGContext, viewBox: CGRect) {
        cg.saveGState()
        if node.style.opacity < 1 {
            cg.setAlpha(CGFloat(max(0, min(node.style.opacity, 1))))
        }
        if !node.transform.isIdentity {
            cg.concatenate(node.transform)
        }
        switch node.kind {
        case .rect(let x, let y, let w, let h, let rx, let ry):
            let rect = CGRect(x: x, y: y, width: w, height: h)
            let radius = min(max(rx, ry), min(w, h) / 2)
            let path = radius > 0 ? UIBezierPath(roundedRect: rect, cornerRadius: radius) : UIBezierPath(rect: rect)
            fillAndStroke(path: path, style: node.style, in: cg)
        case .circle(let cx, let cy, let r):
            let path = UIBezierPath(ovalIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
            fillAndStroke(path: path, style: node.style, in: cg)
        case .ellipse(let cx, let cy, let rx, let ry):
            let path = UIBezierPath(ovalIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
            fillAndStroke(path: path, style: node.style, in: cg)
        case .line(let x1, let y1, let x2, let y2):
            let path = UIBezierPath()
            path.move(to: CGPoint(x: x1, y: y1))
            path.addLine(to: CGPoint(x: x2, y: y2))
            fillAndStroke(path: path, style: node.style, in: cg)
        case .polygon(let points, let closed):
            guard let first = points.first else { break }
            let path = UIBezierPath()
            path.move(to: first)
            for pt in points.dropFirst() { path.addLine(to: pt) }
            if closed { path.close() }
            fillAndStroke(path: path, style: node.style, in: cg)
        case .path(let d):
            if let path = SVGPathBuilder.build(d) {
                fillAndStroke(path: path, style: node.style, in: cg)
            }
        case .text(let x, let y, let content):
            let trimmed = content.replacingOccurrences(of: "\n", with: " ")
            guard !trimmed.isEmpty else { break }
            let fontSize = max(node.style.fontSize, 8)
            let font = UIFont.systemFont(ofSize: fontSize, weight: node.style.isBold ? .bold : .regular)
            let fillColor = (node.style.fill ?? .black).withAlphaComponent(node.style.fillAlpha)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: fillColor
            ]
            let nsText = trimmed as NSString
            let textSize = nsText.size(withAttributes: attrs)
            let drawX: CGFloat
            switch node.style.textAnchor {
            case "middle": drawX = x - textSize.width / 2
            case "end": drawX = x - textSize.width
            default: drawX = x
            }
            let drawY: CGFloat
            if node.style.dominantBaseline == "middle" || node.style.dominantBaseline == "central" {
                drawY = y - textSize.height / 2
            } else {
                drawY = y - font.ascender
            }
            UIGraphicsPushContext(cg)
            nsText.draw(at: CGPoint(x: drawX, y: drawY), withAttributes: attrs)
            UIGraphicsPopContext()
        }
        cg.restoreGState()
    }

    private func fillAndStroke(path: UIBezierPath, style: SVGStyle, in cg: CGContext) {
        if let fill = style.fill {
            cg.addPath(path.cgPath)
            cg.setFillColor(fill.withAlphaComponent(style.fillAlpha).cgColor)
            cg.fillPath()
        }
        if let stroke = style.stroke, style.strokeWidth > 0 {
            cg.addPath(path.cgPath)
            cg.setStrokeColor(stroke.withAlphaComponent(style.strokeAlpha).cgColor)
            cg.setLineWidth(style.strokeWidth)
            cg.setLineJoin(.round)
            cg.setLineCap(.round)
            cg.strokePath()
        }
    }
}

private struct SVGStyle {
    var fill: UIColor? = .black
    var fillExplicit = false
    var fillOpacity: CGFloat = 1
    var stroke: UIColor? = nil
    var strokeWidth: CGFloat = 1
    var strokeOpacity: CGFloat = 1
    var opacity: CGFloat = 1
    var fontSize: CGFloat = 16
    var isBold = false
    var textAnchor = "start"
    var dominantBaseline = "auto"

    var fillAlpha: CGFloat {
        guard let fill else { return 0 }
        var a: CGFloat = 1
        fill.getRed(nil, green: nil, blue: nil, alpha: &a)
        return a * fillOpacity
    }

    var strokeAlpha: CGFloat {
        guard let stroke else { return 0 }
        var a: CGFloat = 1
        stroke.getRed(nil, green: nil, blue: nil, alpha: &a)
        return a * strokeOpacity
    }
}

private struct SVGNode {
    enum Kind {
        case rect(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, rx: CGFloat, ry: CGFloat)
        case circle(cx: CGFloat, cy: CGFloat, r: CGFloat)
        case ellipse(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat)
        case line(x1: CGFloat, y1: CGFloat, x2: CGFloat, y2: CGFloat)
        case polygon(points: [CGPoint], closed: Bool)
        case path(d: String)
        case text(x: CGFloat, y: CGFloat, content: String)
    }

    let kind: Kind
    let style: SVGStyle
    let transform: CGAffineTransform
}

private struct SVGDocument {
    let viewBox: CGRect
    let nodes: [SVGNode]
}

private final class SVGDocumentParser: NSObject, XMLParserDelegate {
    private var viewBox = CGRect.zero
    private var nodes: [SVGNode] = []
    private var styleStack: [SVGStyle] = [SVGStyle()]
    private var transformStack: [CGAffineTransform] = [.identity]

    private var activeText: (x: CGFloat, y: CGFloat, style: SVGStyle, transform: CGAffineTransform, buffer: String)?

    func parse(data: Data) -> SVGDocument? {
        let sanitized: Data
        if let xml = String(data: data, encoding: .utf8) {
            let escaped = xml.replacingOccurrences(
                of: #"&(?!(?:[a-zA-Z]+|#\d+|#x[0-9a-fA-F]+);)"#,
                with: "&amp;",
                options: .regularExpression
            )
            sanitized = Data(escaped.utf8)
        } else {
            sanitized = data
        }
        let parser = XMLParser(data: sanitized)
        parser.delegate = self
        guard parser.parse() else { return nil }
        if viewBox.width <= 0 || viewBox.height <= 0 {
            viewBox = CGRect(x: 0, y: 0, width: 300, height: 150)
        }
        return SVGDocument(viewBox: viewBox, nodes: nodes)
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        let tag = elementName.lowercased()
        let attrs = mergedAttributes(attributeDict)
        let parentStyle = styleStack.last ?? SVGStyle()
        let style = applying(attrs: attrs, to: parentStyle, isLine: tag == "line")
        let parentTransform = transformStack.last ?? .identity
        let localTransform = parseTransform(attrs["transform"])
        let combinedTransform = localTransform.concatenating(parentTransform)

        styleStack.append(style)
        transformStack.append(combinedTransform)

        switch tag {
        case "svg":
            if let vb = attrs["viewbox"] ?? attrs["viewBox"] {
                let nums = parseNumbers(vb)
                if nums.count == 4, nums[2] > 0, nums[3] > 0 {
                    viewBox = CGRect(x: nums[0], y: nums[1], width: nums[2], height: nums[3])
                }
            }
            if viewBox.width <= 0 || viewBox.height <= 0 {
                let w = parseLength(attrs["width"], reference: 300) ?? 300
                let h = parseLength(attrs["height"], reference: 150) ?? 150
                viewBox = CGRect(x: 0, y: 0, width: w, height: h)
            }
        case "rect":
            let x = parseLength(attrs["x"], reference: viewBox.width) ?? 0
            let y = parseLength(attrs["y"], reference: viewBox.height) ?? 0
            let w = parseLength(attrs["width"], reference: viewBox.width) ?? 0
            let h = parseLength(attrs["height"], reference: viewBox.height) ?? 0
            let rx = parseLength(attrs["rx"], reference: viewBox.width) ?? 0
            let ry = parseLength(attrs["ry"], reference: viewBox.height) ?? rx
            if w > 0, h > 0 {
                nodes.append(.init(kind: .rect(x: x, y: y, w: w, h: h, rx: rx, ry: ry), style: style, transform: combinedTransform))
            }
        case "circle":
            let cx = parseLength(attrs["cx"], reference: viewBox.width) ?? 0
            let cy = parseLength(attrs["cy"], reference: viewBox.height) ?? 0
            let r = parseLength(attrs["r"], reference: min(viewBox.width, viewBox.height)) ?? 0
            if r > 0 {
                nodes.append(.init(kind: .circle(cx: cx, cy: cy, r: r), style: style, transform: combinedTransform))
            }
        case "ellipse":
            let cx = parseLength(attrs["cx"], reference: viewBox.width) ?? 0
            let cy = parseLength(attrs["cy"], reference: viewBox.height) ?? 0
            let rx = parseLength(attrs["rx"], reference: viewBox.width) ?? 0
            let ry = parseLength(attrs["ry"], reference: viewBox.height) ?? 0
            if rx > 0, ry > 0 {
                nodes.append(.init(kind: .ellipse(cx: cx, cy: cy, rx: rx, ry: ry), style: style, transform: combinedTransform))
            }
        case "line":
            let x1 = parseLength(attrs["x1"], reference: viewBox.width) ?? 0
            let y1 = parseLength(attrs["y1"], reference: viewBox.height) ?? 0
            let x2 = parseLength(attrs["x2"], reference: viewBox.width) ?? 0
            let y2 = parseLength(attrs["y2"], reference: viewBox.height) ?? 0
            nodes.append(.init(kind: .line(x1: x1, y1: y1, x2: x2, y2: y2), style: style, transform: combinedTransform))
        case "polygon", "polyline":
            let nums = parseNumbers(attrs["points"] ?? "")
            var pts: [CGPoint] = []
            var idx = 0
            while idx + 1 < nums.count {
                pts.append(CGPoint(x: nums[idx], y: nums[idx + 1]))
                idx += 2
            }
            if !pts.isEmpty {
                nodes.append(.init(kind: .polygon(points: pts, closed: tag == "polygon"), style: style, transform: combinedTransform))
            }
        case "path":
            if let d = attrs["d"], !d.isEmpty {
                nodes.append(.init(kind: .path(d: d), style: style, transform: combinedTransform))
            }
        case "text":
            let x = parseLength(attrs["x"], reference: viewBox.width) ?? 0
            let y = parseLength(attrs["y"], reference: viewBox.height) ?? 0
            activeText = (x, y, style, combinedTransform, "")
        case "tspan":
            if var current = activeText {
                if !current.buffer.isEmpty {
                    nodes.append(.init(kind: .text(x: current.x, y: current.y, content: current.buffer), style: current.style, transform: current.transform))
                    current.buffer = ""
                }
                if let x = parseLength(attrs["x"], reference: viewBox.width) { current.x = x }
                if let y = parseLength(attrs["y"], reference: viewBox.height) { current.y = y }
                if let dx = parseLength(attrs["dx"], reference: viewBox.width) { current.x += dx }
                if let dy = parseLength(attrs["dy"], reference: viewBox.height) { current.y += dy }
                current.style = style
                activeText = current
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if var current = activeText {
            current.buffer += string
            activeText = current
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let tag = elementName.lowercased()
        if tag == "text", let current = activeText {
            if !current.buffer.isEmpty {
                nodes.append(.init(kind: .text(x: current.x, y: current.y, content: current.buffer), style: current.style, transform: current.transform))
            }
            activeText = nil
        }
        if styleStack.count > 1 { styleStack.removeLast() }
        if transformStack.count > 1 { transformStack.removeLast() }
    }

    private func mergedAttributes(_ raw: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for (k, v) in raw { result[k.lowercased()] = v }
        if let inline = result["style"] {
            for part in inline.split(separator: ";") {
                let pair = part.split(separator: ":", maxSplits: 1)
                if pair.count == 2 {
                    let key = pair[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let val = pair[1].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !key.isEmpty { result[key] = val }
                }
            }
        }
        return result
    }

    private func applying(attrs: [String: String], to base: SVGStyle, isLine: Bool) -> SVGStyle {
        var style = base
        if isLine, !style.fillExplicit { style.fill = nil }
        if let fill = attrs["fill"] {
            style.fill = parseColor(fill)
            style.fillExplicit = true
        }
        if let fo = attrs["fill-opacity"], let v = Double(fo.trimmingCharacters(in: .whitespaces)) {
            style.fillOpacity = CGFloat(v)
        }
        if let stroke = attrs["stroke"] {
            style.stroke = parseColor(stroke)
        }
        if let sw = attrs["stroke-width"], let v = parseLength(sw, reference: 1) {
            style.strokeWidth = v
        }
        if let so = attrs["stroke-opacity"], let v = Double(so.trimmingCharacters(in: .whitespaces)) {
            style.strokeOpacity = CGFloat(v)
        }
        if let op = attrs["opacity"], let v = Double(op.trimmingCharacters(in: .whitespaces)) {
            style.opacity *= CGFloat(v)
        }
        if let fs = attrs["font-size"], let v = parseLength(fs, reference: 16) {
            style.fontSize = v
        }
        if let fw = attrs["font-weight"]?.lowercased() {
            if fw == "bold" || fw == "bolder" { style.isBold = true }
            else if fw == "normal" { style.isBold = false }
            else if let n = Int(fw) { style.isBold = n >= 600 }
        }
        if let anchor = attrs["text-anchor"]?.lowercased() {
            style.textAnchor = anchor
        }
        if let baseline = attrs["dominant-baseline"]?.lowercased() {
            style.dominantBaseline = baseline
        }
        return style
    }

    private func parseLength(_ raw: String?, reference: CGFloat) -> CGFloat? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if s.hasSuffix("%") {
            s.removeLast()
            return Double(s).map { CGFloat($0) / 100 * reference }
        }
        for suffix in ["px", "pt", "em", "rem"] where s.lowercased().hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count))
            break
        }
        return Double(s).map { CGFloat($0) }
    }

    private func parseNumbers(_ raw: String) -> [CGFloat] {
        guard let regex = try? NSRegularExpression(pattern: #"[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?"#) else { return [] }
        return regex.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)).compactMap { match in
            guard let range = Range(match.range, in: raw), let val = Double(raw[range]) else { return nil }
            return CGFloat(val)
        }
    }

    private func parseTransform(_ transform: String?) -> CGAffineTransform {
        guard let transform, !transform.isEmpty,
              let regex = try? NSRegularExpression(pattern: #"(translate|scale|rotate)\s*\(([^)]+)\)"#, options: .caseInsensitive) else {
            return .identity
        }
        var result = CGAffineTransform.identity
        for match in regex.matches(in: transform, range: NSRange(transform.startIndex..., in: transform)) {
            guard let nameRange = Range(match.range(at: 1), in: transform),
                  let argsRange = Range(match.range(at: 2), in: transform) else { continue }
            let name = transform[nameRange].lowercased()
            let nums = parseNumbers(String(transform[argsRange]))
            let op: CGAffineTransform
            switch name {
            case "translate":
                let tx = nums.first ?? 0
                let ty = nums.count >= 2 ? nums[1] : 0
                op = CGAffineTransform(translationX: tx, y: ty)
            case "scale":
                let sx = nums.first ?? 1
                let sy = nums.count >= 2 ? nums[1] : sx
                op = CGAffineTransform(scaleX: sx, y: sy)
            case "rotate":
                guard let degrees = nums.first else { continue }
                let radians = degrees * .pi / 180
                if nums.count >= 3 {
                    let cx = nums[1], cy = nums[2]
                    op = CGAffineTransform(translationX: -cx, y: -cy)
                        .concatenating(CGAffineTransform(rotationAngle: radians))
                        .concatenating(CGAffineTransform(translationX: cx, y: cy))
                } else {
                    op = CGAffineTransform(rotationAngle: radians)
                }
            default:
                continue
            }
            result = op.concatenating(result)
        }
        return result
    }

    private func parseColor(_ raw: String) -> UIColor? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.isEmpty || s == "none" || s == "transparent" { return nil }
        if s.hasPrefix("#") {
            let hex = String(s.dropFirst())
            var value: UInt64 = 0
            guard Scanner(string: hex).scanHexInt64(&value) else { return nil }
            switch hex.count {
            case 3:
                let r = CGFloat((value >> 8) & 0xF) / 15
                let g = CGFloat((value >> 4) & 0xF) / 15
                let b = CGFloat(value & 0xF) / 15
                return UIColor(red: r, green: g, blue: b, alpha: 1)
            case 6:
                let r = CGFloat((value >> 16) & 0xFF) / 255
                let g = CGFloat((value >> 8) & 0xFF) / 255
                let b = CGFloat(value & 0xFF) / 255
                return UIColor(red: r, green: g, blue: b, alpha: 1)
            case 8:
                let r = CGFloat((value >> 24) & 0xFF) / 255
                let g = CGFloat((value >> 16) & 0xFF) / 255
                let b = CGFloat((value >> 8) & 0xFF) / 255
                let a = CGFloat(value & 0xFF) / 255
                return UIColor(red: r, green: g, blue: b, alpha: a)
            default:
                return nil
            }
        }
        if s.hasPrefix("rgba(") || s.hasPrefix("rgb(") {
            let nums = parseNumbers(s)
            guard nums.count >= 3 else { return nil }
            let a = nums.count >= 4 ? nums[3] : 1
            return UIColor(red: nums[0] / 255, green: nums[1] / 255, blue: nums[2] / 255, alpha: a)
        }
        switch s {
        case "white": return .white
        case "black": return .black
        case "red": return .systemRed
        case "gray", "grey": return .systemGray
        case "blue": return .systemBlue
        case "green": return .systemGreen
        case "orange": return .systemOrange
        case "yellow": return .systemYellow
        case "pink": return .systemPink
        case "purple": return .systemPurple
        default: return nil
        }
    }
}

private enum SVGPathBuilder {
    static func build(_ d: String) -> UIBezierPath? {
        guard let regex = try? NSRegularExpression(pattern: #"[MmLlHhVvQqCcZz]|[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?"#) else { return nil }
        let tokens = regex.matches(in: d, range: NSRange(d.startIndex..., in: d)).compactMap {
            Range($0.range, in: d).map { String(d[$0]) }
        }
        guard !tokens.isEmpty else { return nil }
        let path = UIBezierPath()
        var current = CGPoint.zero
        var start = CGPoint.zero
        var command: Character = "M"
        var index = 0

        func nextNum() -> CGFloat? {
            guard index < tokens.count, let v = Double(tokens[index]) else { return nil }
            index += 1
            return CGFloat(v)
        }

        while index < tokens.count {
            let token = tokens[index]
            if token.count == 1, let ch = token.first, ch.isLetter {
                command = ch
                index += 1
                if command == "Z" || command == "z" {
                    path.close()
                    current = start
                    continue
                }
            }
            switch command {
            case "M", "m":
                guard let x = nextNum(), let y = nextNum() else { index += 1; continue }
                let pt = command == "m" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.move(to: pt)
                current = pt
                start = pt
                command = command == "m" ? "l" : "L"
            case "L", "l":
                guard let x = nextNum(), let y = nextNum() else { index += 1; continue }
                let pt = command == "l" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.addLine(to: pt)
                current = pt
            case "H", "h":
                guard let x = nextNum() else { index += 1; continue }
                let pt = CGPoint(x: command == "h" ? current.x + x : x, y: current.y)
                path.addLine(to: pt)
                current = pt
            case "V", "v":
                guard let y = nextNum() else { index += 1; continue }
                let pt = CGPoint(x: current.x, y: command == "v" ? current.y + y : y)
                path.addLine(to: pt)
                current = pt
            case "Q", "q":
                guard let cx = nextNum(), let cy = nextNum(), let x = nextNum(), let y = nextNum() else { index += 1; continue }
                let ctrl = command == "q" ? CGPoint(x: current.x + cx, y: current.y + cy) : CGPoint(x: cx, y: cy)
                let pt = command == "q" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.addQuadCurve(to: pt, controlPoint: ctrl)
                current = pt
            case "C", "c":
                guard let c1x = nextNum(), let c1y = nextNum(), let c2x = nextNum(), let c2y = nextNum(), let x = nextNum(), let y = nextNum() else { index += 1; continue }
                let c1 = command == "c" ? CGPoint(x: current.x + c1x, y: current.y + c1y) : CGPoint(x: c1x, y: c1y)
                let c2 = command == "c" ? CGPoint(x: current.x + c2x, y: current.y + c2y) : CGPoint(x: c2x, y: c2y)
                let pt = command == "c" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.addCurve(to: pt, controlPoint1: c1, controlPoint2: c2)
                current = pt
            default:
                index += 1
            }
        }
        return path
    }
}

struct ReaderInteractivePopEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_ uiViewController: Controller, context: Context) {
        uiViewController.enableInteractivePopIfAvailable()
    }

    static func dismantleUIViewController(_ uiViewController: Controller, coordinator: Void) {
        uiViewController.restoreInteractivePopDelegate()
    }

    final class Controller: UIViewController {
        private weak var popGesture: UIGestureRecognizer?
        private var previousDelegate: (any UIGestureRecognizerDelegate)?
        private var releasedDelegate = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            enableInteractivePopIfAvailable()
        }

        func enableInteractivePopIfAvailable() {
            guard let navigationController,
                  navigationController.viewControllers.count > 1,
                  let gesture = navigationController.interactivePopGestureRecognizer else { return }
            if gesture.delegate != nil {
                previousDelegate = gesture.delegate
                gesture.delegate = nil
                releasedDelegate = true
            }
            gesture.isEnabled = true
            popGesture = gesture
        }

        func restoreInteractivePopDelegate() {
            guard releasedDelegate, let popGesture, popGesture.delegate == nil else { return }
            popGesture.delegate = previousDelegate
            previousDelegate = nil
            releasedDelegate = false
        }

    }
}

struct ReaderMenuDismissShape: Shape {
    var leadingExclusion: CGFloat = 24

    func path(in rect: CGRect) -> Path {
        Path(CGRect(
            x: min(max(leadingExclusion, 0), rect.width),
            y: 0,
            width: max(rect.width - leadingExclusion, 0),
            height: rect.height
        ))
    }
}

@MainActor enum ReaderScreenOrientation {
    static private(set) var supportedOrientations: UIInterfaceOrientationMask = .allButUpsideDown

    static func apply(_ value: String) {
        let mask: UIInterfaceOrientationMask = switch value {
        case "1": .portrait
        case "2": .landscape
        case "3": .all
        case "4": .portraitUpsideDown
        case "5": .landscapeLeft
        default: .allButUpsideDown
        }
        supportedOrientations = mask
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else { return }
        if #available(iOS 16.0, *) {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
            scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        } else {
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }

    static func restoreApplicationDefault() { apply("0") }
}

struct ReaderChapterSlider: View {
    let directory: ReaderChapterDirectory
    let currentNumber: Int
    let progress: Double
    let onSelect: (Int) -> Void
    @State private var previewNumber: Int?

    var body: some View {
        let count = directory.readableIndices.count
        let number = previewNumber ?? currentNumber
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let previewNumber, directory.readableIndices.indices.contains(previewNumber - 1) {
                    Text(directory.rows[directory.readableIndices[previewNumber - 1]].title)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Text("\(previewNumber)/\(count)")
                } else {
                    Text("第 \(currentNumber) 章 / 共 \(count) 章")
                    Spacer(minLength: 0)
                    Text(progress, format: .percent.precision(.fractionLength(0)))
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            if count > 1 {
                Slider(value: Binding(
                    get: { Double(max(number, 1)) },
                    set: { previewNumber = Int($0.rounded()) }
                ), in: 1...Double(count), step: 1) { editing in
                    if !editing, let previewNumber {
                        self.previewNumber = nil
                        select(previewNumber)
                    }
                }
                .tint(ReadingTheme.accent)
                .accessibilityLabel("章节跳转")
                .accessibilityValue("第 \(number) 章，共 \(count) 章")
                .accessibilityIdentifier("reader.chapterSlider")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: select(currentNumber + 1)
                    case .decrement: select(currentNumber - 1)
                    @unknown default: break
                    }
                }
            } else {
                ProgressView(value: progress).tint(ReadingTheme.accent)
            }
        }
    }

    private func select(_ number: Int) {
        guard directory.readableIndices.indices.contains(number - 1) else { return }
        onSelect(directory.readableIndices[number - 1])
    }
}

struct ReaderTableOfContents: View {
    let directory: ReaderChapterDirectory
    let currentIndex: Int
    let bookTitle: String
    let bookURL: String
    let sourceID: String?
    let cache: ChapterContentCache
    @Binding var descending: Bool
    let onSelect: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        ReadingNavigationStack {
            ScrollViewReader { proxy in
                let rows = directory.rows(matching: search, descending: descending)
                List {
                    Section {
                        ForEach(rows) { row in
                            chapterRow(row).id(row.id)
                        }
                    } header: {
                        HStack {
                            Text(bookTitle).lineLimit(1)
                            Spacer()
                            Text("共 \(directory.readableIndices.count) 章")
                        }
                        .textCase(nil)
                    }
                }
                .listStyle(.plain)
                .overlay {
                    if rows.isEmpty && !search.isEmpty { ReadingUnavailableView.search(text: search) }
                }
                .onAppear {
                    DispatchQueue.main.async { proxy.scrollTo(currentIndex, anchor: .center) }
                }
                .onChange(of: descending) { _ in
                    if rows.contains(where: { $0.id == currentIndex }) { proxy.scrollTo(currentIndex, anchor: .center) }
                }
                .onChange(of: search) { query in
                    if query.isEmpty { proxy.scrollTo(currentIndex, anchor: .center) }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            if search.isEmpty { proxy.scrollTo(currentIndex, anchor: .center) }
                            else { search = "" }
                        } label: { Image(systemName: "scope") }
                        .accessibilityLabel("定位当前章节")
                        Button(descending ? "正序" : "倒序") { descending.toggle() }
                    }
                }
            }
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索章节")
        }
    }

    @ViewBuilder private func chapterRow(_ row: ReaderChapterDirectory.Row) -> some View {
        if let number = row.number {
            let current = row.id == currentIndex
            Button { onSelect(row.id) } label: {
                HStack(spacing: 12) {
                    Text("\(number)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(current ? ReadingTheme.accent : .secondary)
                        .frame(minWidth: 28, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.title).lineLimit(2)
                        if current {
                            Text("正在阅读")
                                .font(.caption)
                                .foregroundStyle(ReadingTheme.accent)
                        }
                    }
                    Spacer(minLength: 0)
                    if let sourceID {
                        ChapterAvailabilityIcon(bookURL: bookURL, chapterURL: row.chapterURL, sourceID: sourceID, cache: cache)
                    }
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(current ? .isSelected : [])
            .accessibilityIdentifier("reader.toc.\(row.id)")
            .listRowBackground(current ? ReadingTheme.accent.opacity(0.08) : Color.clear)
        } else {
            Label(row.title, systemImage: "books.vertical")
                .font(.headline)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
        }
    }
}

struct ChapterAvailabilityIcon: View {
    let bookURL: String
    let chapterURL: String
    let sourceID: String
    var cache: ChapterContentCache = .live()
    @State private var isCached: Bool?

    var body: some View {
        ZStack {
            if isCached == false {
                Image(systemName: "icloud")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("未下载")
            }
        }
        .frame(width: 24)
        .task(id: [bookURL, chapterURL, sourceID]) {
            isCached = nil
            let changes = await cache.availability(bookURL: bookURL, chapterURL: chapterURL, sourceID: sourceID)
            for await cached in changes {
                guard !Task.isCancelled else { return }
                isCached = cached
            }
        }
    }
}

struct ReaderChapterLoadingOverlay: View {
    let title: String
    let foreground: Color
    let background: Color
    @State private var showsIndicator = false

    var body: some View {
        ZStack {
            if showsIndicator {
                HStack(spacing: 12) {
                    ProgressView().tint(foreground)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("正在打开本章").font(.subheadline.weight(.semibold))
                        Text(title).font(.caption).lineLimit(1)
                    }
                }
                .foregroundStyle(foreground)
                .padding(.horizontal, 18)
                .padding(.vertical, 13)
                .background {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(background.opacity(0.82))
                        .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(foreground.opacity(0.14))
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("reader.chapterLoading")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .task {
            do { try await Task.sleep(nanoseconds: 180_000_000) } catch { return }
            showsIndicator = true
        }
    }
}

struct ReaderPageTurnRequest: Equatable {
    let id = UUID()
    let direction: Int
}

@MainActor
protocol ReaderVolumeAudioSession: AnyObject {
    var outputVolume: Float { get }
    func activate() throws
    func observeOutputVolume(_ handler: @escaping @MainActor (Float) -> Void) -> () -> Void
}

@MainActor
private final class SystemReaderVolumeAudioSession: ReaderVolumeAudioSession {
    var outputVolume: Float {
        AVAudioSession.sharedInstance().outputVolume
    }

    func activate() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.ambient, options: [.mixWithOthers])
        try session.setActive(true)
    }

    func observeOutputVolume(_ handler: @escaping @MainActor (Float) -> Void) -> () -> Void {
        let session = AVAudioSession.sharedInstance()
        let observation = session.observe(\.outputVolume, options: [.new]) { _, change in
            guard let newVolume = change.newValue else { return }
            if Thread.isMainThread {
                MainActor.assumeIsolated { handler(newVolume) }
            } else {
                Task { @MainActor in handler(newVolume) }
            }
        }
        return { observation.invalidate() }
    }
}

struct ReaderVolumeKeyMonitor: UIViewRepresentable {
    let isEnabled: Bool
    let onPageTurn: (Int) -> Void

    private final class HostView: UIView {
        var onWindowChange: ((UIWindow?) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindowChange?(window)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onPageTurn: onPageTurn) }

    func makeUIView(context: Context) -> UIView {
        let host = HostView(frame: CGRect(x: -1000, y: -1000, width: 100, height: 40))
        host.alpha = 0.01
        host.isUserInteractionEnabled = false
        host.clipsToBounds = true
        host.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.handleWindowChange(window)
        }
        context.coordinator.attach(to: host)
        context.coordinator.setEnabled(isEnabled)
        return host
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onPageTurn = onPageTurn
        context.coordinator.setEnabled(isEnabled)
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        if let host = uiView as? HostView {
            host.onWindowChange = nil
        }
        coordinator.teardown()
    }

    @MainActor
    final class Coordinator: NSObject {
        var onPageTurn: (Int) -> Void
        private let audioSession: ReaderVolumeAudioSession
        private let notificationCenter: NotificationCenter
        private let now: () -> CFTimeInterval
        private let retryDelaysNanoseconds: [UInt64]
        private let volumeSetter: ((Float) -> Void)?
        private weak var hostView: UIView?
        private var hostHasEnteredWindow = false
        private var volumeView: MPVolumeView?
        private var cancelVolumeObservation: (() -> Void)?
        private var notificationTokens: [NSObjectProtocol] = []
        private(set) var isActive = false
        private var isEnabled = false
        private var isAppActive: Bool
        private var baselineVolume: Float = 0.5
        private var originalVolume: Float?
        private var ignoringUntil: CFTimeInterval = 0
        private var volumeResetTask: Task<Void, Never>?
        private var activationRetryTask: Task<Void, Never>?
        private var activationAttempt = 0

        init(
            onPageTurn: @escaping (Int) -> Void,
            audioSession: ReaderVolumeAudioSession? = nil,
            notificationCenter: NotificationCenter = .default,
            initialAppActive: Bool? = nil,
            now: @escaping () -> CFTimeInterval = { CACurrentMediaTime() },
            retryDelaysNanoseconds: [UInt64] = [150_000_000, 350_000_000, 700_000_000],
            volumeSetter: ((Float) -> Void)? = nil
        ) {
            self.onPageTurn = onPageTurn
            self.audioSession = audioSession ?? SystemReaderVolumeAudioSession()
            self.notificationCenter = notificationCenter
            self.isAppActive = initialAppActive ?? (UIApplication.shared.applicationState == .active)
            self.now = now
            self.retryDelaysNanoseconds = retryDelaysNanoseconds
            self.volumeSetter = volumeSetter
            super.init()
            installObservers()
        }

        private func installObservers() {
            notificationTokens.append(notificationCenter.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleAppInactive(restoreOriginalVolume: true)
                }
            })
            notificationTokens.append(notificationCenter.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleAppInactive(restoreOriginalVolume: false)
                }
            })
            notificationTokens.append(notificationCenter.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleAppActive()
                }
            })
            notificationTokens.append(notificationCenter.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                let reasonRaw = note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt
                MainActor.assumeIsolated {
                    self?.handleAudioInterruption(typeRaw: typeRaw, reasonRaw: reasonRaw)
                }
            })
            notificationTokens.append(notificationCenter.addObserver(
                forName: AVAudioSession.mediaServicesWereResetNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleMediaServicesReset()
                }
            })
            notificationTokens.append(notificationCenter.addObserver(
                forName: AVAudioSession.routeChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                let reasonRaw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                MainActor.assumeIsolated {
                    self?.handleRouteChange(reasonRaw: reasonRaw)
                }
            })
        }

        func teardown() {
            stop(restoreOriginalVolume: isAppActive)
            for token in notificationTokens {
                notificationCenter.removeObserver(token)
            }
            notificationTokens.removeAll()
        }

        func attach(to host: UIView) {
            hostView = host
        }

        func setEnabled(_ enabled: Bool) {
            isEnabled = enabled
            if enabled && isAppActive {
                if !isActive { start(resetRetries: true) }
            } else {
                if isActive || activationRetryTask != nil {
                    stop(restoreOriginalVolume: isAppActive)
                }
            }
        }

        func handleWindowChange(_ window: UIWindow?) {
            if window != nil {
                hostHasEnteredWindow = true
                if isEnabled && isAppActive {
                    if !isActive {
                        start(resetRetries: true)
                    } else {
                        let current = audioSession.outputVolume
                        if (current <= 0.06 || current >= 0.94) && abs(current - baselineVolume) > 0.01 {
                            setSystemVolume(baselineVolume, ignoreDuration: 0.45, delayNanoseconds: 80_000_000)
                        }
                    }
                }
            } else if hostHasEnteredWindow {
                stop(restoreOriginalVolume: isAppActive)
            }
        }

        private func handleAppInactive(restoreOriginalVolume: Bool) {
            isAppActive = false
            stop(restoreOriginalVolume: restoreOriginalVolume)
        }

        private func handleAppActive() {
            isAppActive = true
            guard isEnabled else { return }
            restart()
        }

        private func handleAudioInterruption(typeRaw: UInt?, reasonRaw: UInt?) {
            guard let typeRaw, let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
            switch type {
            case .began:
                // iOS 15 may deliver a buffered `.appWasSuspended` (rawValue == 1) interruption
                // right after returning to foreground; re-activate instead of stopping permanently.
                if reasonRaw == 1 {
                    if isEnabled && isAppActive { restart() }
                    return
                }
                stop(restoreOriginalVolume: false)
            case .ended:
                if isEnabled && isAppActive {
                    restart()
                }
            @unknown default:
                break
            }
        }

        private func handleMediaServicesReset() {
            stop(restoreOriginalVolume: false)
            if isEnabled && isAppActive {
                start(resetRetries: true)
            }
        }

        private func handleRouteChange(reasonRaw: UInt?) {
            guard isActive, isEnabled, isAppActive,
                  let reasonRaw,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw) else { return }
            switch reason {
            case .newDeviceAvailable, .oldDeviceUnavailable, .override, .wakeFromSleep, .noSuitableRouteForCategory, .routeConfigurationChange:
                syncBaselineVolume(newlyCreatedVolumeView: false)
            case .categoryChange, .unknown:
                break
            @unknown default:
                break
            }
        }

        private func restart() {
            stop(restoreOriginalVolume: false)
            guard isEnabled, isAppActive else { return }
            start(resetRetries: true)
        }

        private func start(resetRetries: Bool) {
            guard isEnabled, isAppActive, !isActive else { return }
            if resetRetries {
                activationAttempt = 0
                activationRetryTask?.cancel()
                activationRetryTask = nil
            }
            do {
                try audioSession.activate()
            } catch {
                DiagnosticLog.shared.record(
                    .warning,
                    category: "音量翻页",
                    message: "激活音频会话失败（第 \(activationAttempt + 1) 次）：\(error.localizedDescription)"
                )
                scheduleActivationRetry()
                return
            }

            activationAttempt = 0
            activationRetryTask?.cancel()
            activationRetryTask = nil

            let createdVolumeView = ensureVolumeViewAttached()
            syncBaselineVolume(newlyCreatedVolumeView: createdVolumeView)

            isActive = true
            cancelVolumeObservation = audioSession.observeOutputVolume { [weak self] newVolume in
                self?.handleVolumeChange(newVolume)
            }
        }

        private func scheduleActivationRetry() {
            guard activationAttempt < retryDelaysNanoseconds.count else { return }
            let delay = retryDelaysNanoseconds[activationAttempt]
            activationAttempt += 1
            activationRetryTask?.cancel()
            activationRetryTask = Task { @MainActor [weak self] in
                if delay > 0 {
                    try? await Task.sleep(nanoseconds: delay)
                }
                guard !Task.isCancelled, let self, self.isEnabled, self.isAppActive, !self.isActive else { return }
                self.start(resetRetries: false)
            }
        }

        private func ensureVolumeViewAttached() -> Bool {
            guard volumeView == nil, let hostView else { return false }
            let mpView = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 100, height: 40))
            mpView.showsVolumeSlider = true
            hostView.addSubview(mpView)
            volumeView = mpView
            return true
        }

        private func syncBaselineVolume(newlyCreatedVolumeView: Bool) {
            let current = audioSession.outputVolume
            originalVolume = current
            if current <= 0.06 {
                baselineVolume = 0.125
                setSystemVolume(
                    baselineVolume,
                    ignoreDuration: 0.45,
                    delayNanoseconds: newlyCreatedVolumeView ? 80_000_000 : 20_000_000
                )
            } else if current >= 0.94 {
                baselineVolume = 0.875
                setSystemVolume(
                    baselineVolume,
                    ignoreDuration: 0.45,
                    delayNanoseconds: newlyCreatedVolumeView ? 80_000_000 : 20_000_000
                )
            } else {
                baselineVolume = current
                ignoringUntil = now() + 0.15
            }
        }

        func stop(restoreOriginalVolume: Bool) {
            activationRetryTask?.cancel()
            activationRetryTask = nil
            activationAttempt = 0
            volumeResetTask?.cancel()
            volumeResetTask = nil
            cancelVolumeObservation?()
            cancelVolumeObservation = nil
            if restoreOriginalVolume, let originalVolume, abs(originalVolume - baselineVolume) > 0.01 {
                applyVolumeImmediately(originalVolume)
            }
            originalVolume = nil
            volumeView?.removeFromSuperview()
            volumeView = nil
            isActive = false
        }

        private func handleVolumeChange(_ newVolume: Float) {
            guard isActive, isEnabled, isAppActive, now() >= ignoringUntil else { return }
            let delta = newVolume - baselineVolume
            guard abs(delta) >= 0.005 else { return }
            // 音量减 -> 下一页 (1)，音量加 -> 上一页 (-1)
            let direction = delta < 0 ? 1 : -1
            setSystemVolume(baselineVolume, ignoreDuration: 0.25)
            onPageTurn(direction)
        }

        private func setSystemVolume(
            _ value: Float,
            ignoreDuration: CFTimeInterval,
            delayNanoseconds: UInt64 = 20_000_000
        ) {
            ignoringUntil = max(ignoringUntil, now() + ignoreDuration)
            let target = min(max(value, 0.0), 1.0)
            volumeResetTask?.cancel()
            volumeResetTask = Task { @MainActor [weak self] in
                if delayNanoseconds > 0 {
                    try? await Task.sleep(nanoseconds: delayNanoseconds)
                }
                guard !Task.isCancelled, let self, self.isActive else { return }
                self.applyVolumeImmediately(target)
            }
        }

        private func applyVolumeImmediately(_ value: Float) {
            let target = min(max(value, 0.0), 1.0)
            if let volumeSetter {
                volumeSetter(target)
                return
            }
            guard let slider = volumeSlider() else { return }
            slider.setValue(target, animated: false)
            slider.sendActions(for: .touchUpInside)
        }

        private func volumeSlider() -> UISlider? {
            guard let volumeView else { return nil }
            return Self.findSlider(in: volumeView)
        }

        private static func findSlider(in view: UIView) -> UISlider? {
            for subview in view.subviews {
                if let slider = subview as? UISlider { return slider }
                if let nested = findSlider(in: subview) { return nested }
            }
            return nil
        }
    }
}
