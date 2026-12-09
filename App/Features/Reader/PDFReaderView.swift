import PDFKit
import SwiftUI
import UIKit

struct PDFReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: BookLibraryModel
    @EnvironmentObject private var activity: ReadingActivityModel

    let book: Book
    let chapters: [BookChapter]
    let initialIndex: Int
    let onSwitchToText: ((Int) -> Void)?

    @State private var document: PDFDocument?
    @State private var loadError: String?
    @State private var currentPageIndex = 0
    @State private var requestedPageIndex: Int?
    @State private var showsChrome = true
    @State private var showsTOC = false
    @State private var showsSearch = false
    @State private var searchQuery = ""
    @State private var searchResults: [PDFSearchMatch] = []
    @State private var isSearching = false
    @AppStorage("pdfDisplayMode") private var displayModeRaw = 0 // 0: continuous, 1: singlePage, 2: twoUp
    @AppStorage("pdfHorizontal") private var isHorizontal = false
    @AppStorage("pdfNightInvert") private var nightInvert = false

    private struct PDFSearchMatch: Identifiable {
        let id = UUID()
        let pageIndex: Int
        let snippet: String
    }

    var body: some View {
        ZStack {
            if let document {
                PDFKitCanvasView(
                    document: document,
                    displayMode: resolvedDisplayMode,
                    isHorizontal: isHorizontal,
                    nightInvert: nightInvert,
                    currentPageIndex: $currentPageIndex,
                    requestedPageIndex: $requestedPageIndex,
                    onTapCanvas: { withAnimation(.easeOut(duration: 0.2)) { showsChrome.toggle() } }
                )
                .modifier(PDFNightInvertModifier(enabled: nightInvert))
                .ignoresSafeArea()
            } else if let loadError {
                VStack(spacing: 16) {
                    Image(systemName: "doc.richtext")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("无法打开 PDF")
                        .font(.title3.weight(.semibold))
                    Text(loadError)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("返回") { dismiss() }
                        .readingSecondaryButtonStyle()
                }
                .padding(24)
            } else {
                ProgressView("正在打开 PDF…")
            }

            if showsChrome, document != nil {
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    bottomBar
                }
                .transition(.opacity)
            }
        }
        .background(Color(uiColor: nightInvert ? .black : .systemBackground).ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .navigationBarHidden(true)
        .readingTabBarHidden()
        .onAppear {
            loadPDFDocument()
            activity.beginReading(book)
        }
        .onDisappear {
            persistProgress()
            activity.cancelReading(book)
        }
        .onChange(of: currentPageIndex) { _ in
            persistProgress()
        }
        .sheet(isPresented: $showsTOC) { tocSheet }
        .sheet(isPresented: $showsSearch) { searchSheet }
    }

    private var resolvedDisplayMode: PDFDisplayMode {
        switch displayModeRaw {
        case 1: return .singlePage
        case 2: return .twoUpContinuous
        default: return .singlePageContinuous
        }
    }

    private var pageCount: Int {
        max(document?.pageCount ?? 1, 1)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                persistProgress()
                dismiss()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 40, height: 40)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(book.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("第 \(currentPageIndex + 1) / \(pageCount) 页")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button { showsSearch = true } label: {
                Image(systemName: "magnifyingglass")
                    .frame(width: 36, height: 36)
            }
            Menu {
                Picker("排版模式", selection: $displayModeRaw) {
                    Label("连续滚动", systemImage: "scroll").tag(0)
                    Label("单页翻页", systemImage: "doc").tag(1)
                    Label("双页对照", systemImage: "book").tag(2)
                }
                Toggle("横向翻页", isOn: $isHorizontal)
                Toggle("夜间反色护眼", isOn: $nightInvert)
                if let onSwitchToText {
                    Divider()
                    Button("切换纯文本模式（支持听书）", systemImage: "text.alignleft") {
                        persistProgress()
                        onSwitchToText(matchingChapterIndex(forPage: currentPageIndex))
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 19))
                    .frame(width: 36, height: 36)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if pageCount > 1 {
                HStack(spacing: 10) {
                    Text("\(currentPageIndex + 1)")
                        .font(.caption.monospacedDigit())
                        .frame(minWidth: 28, alignment: .trailing)
                    Slider(
                        value: Binding(
                            get: { Double(currentPageIndex) },
                            set: {
                                let target = Int($0.rounded())
                                if target != currentPageIndex {
                                    currentPageIndex = target
                                    requestedPageIndex = target
                                }
                            }
                        ),
                        in: 0...Double(max(pageCount - 1, 1)),
                        step: 1
                    )
                    .tint(ReadingTheme.accent)
                    Text("\(pageCount)")
                        .font(.caption.monospacedDigit())
                        .frame(minWidth: 28, alignment: .leading)
                }
            }
            HStack {
                Button {
                    showsTOC = true
                } label: {
                    Label("目录", systemImage: "list.bullet")
                        .font(.subheadline)
                }
                Spacer()
                Button {
                    jump(by: -1)
                } label: {
                    Label("上一页", systemImage: "chevron.left")
                        .font(.subheadline)
                }
                .disabled(currentPageIndex <= 0)
                Spacer()
                Button {
                    jump(by: 1)
                } label: {
                    Label("下一页", systemImage: "chevron.right")
                        .font(.subheadline)
                }
                .disabled(currentPageIndex + 1 >= pageCount)
                Spacer()
                Button {
                    nightInvert.toggle()
                } label: {
                    Label(nightInvert ? "日间" : "反色", systemImage: nightInvert ? "sun.max" : "moon")
                        .font(.subheadline)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .background(.ultraThinMaterial)
    }

    private var tocSheet: some View {
        ReadingNavigationStack {
            List(chapters) { chapter in
                let targetPage = Int(chapter.start ?? Int64(chapter.index))
                Button {
                    currentPageIndex = min(max(targetPage, 0), max(pageCount - 1, 0))
                    requestedPageIndex = currentPageIndex
                    showsTOC = false
                } label: {
                    HStack {
                        Text(chapter.title)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        Spacer()
                        Text("P.\(targetPage + 1)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("PDF 目录（\(chapters.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showsTOC = false }
                }
            }
        }
    }

    private var searchSheet: some View {
        ReadingNavigationStack {
            Group {
                if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ReadingUnavailableView("搜索 PDF 文本", systemImage: "magnifyingglass", description: Text("输入关键词定位所在页码"))
                } else if isSearching {
                    ProgressView("正在检索…")
                } else if searchResults.isEmpty {
                    ReadingUnavailableView.search(text: searchQuery)
                } else {
                    List(searchResults) { match in
                        Button {
                            currentPageIndex = match.pageIndex
                            requestedPageIndex = match.pageIndex
                            showsSearch = false
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("第 \(match.pageIndex + 1) 页")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(ReadingTheme.accent)
                                Text(match.snippet)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(3)
                            }
                        }
                    }
                }
            }
            .navigationTitle("搜索文档")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchQuery, prompt: "输入关键词")
            .onSubmit(of: .search) { runPDFSearch() }
            .onChange(of: searchQuery) { _ in runPDFSearch() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showsSearch = false }
                }
            }
        }
    }

    private func loadPDFDocument() {
        guard document == nil else { return }
        guard let url = URL(string: book.bookUrl), url.isFileURL,
              FileManager.default.fileExists(atPath: url.path) else {
            loadError = "PDF 文件不存在或已被移除。"
            return
        }
        guard let pdf = PDFDocument(url: url), pdf.pageCount > 0 else {
            loadError = "PDF 文件损坏或为空文档。"
            return
        }
        document = pdf
        let chapterPage: Int? = chapters.indices.contains(initialIndex)
            ? chapters[initialIndex].start.map(Int.init)
            : nil
        let initialPage: Int
        if initialIndex == book.durChapterIndex, book.durChapterPos >= 0, book.durChapterPos < pdf.pageCount {
            initialPage = book.durChapterPos
        } else if let chapterPage, chapterPage >= 0, chapterPage < pdf.pageCount {
            initialPage = chapterPage
        } else {
            initialPage = min(max(initialIndex, 0), pdf.pageCount - 1)
        }
        currentPageIndex = initialPage
        requestedPageIndex = initialPage
    }

    private func jump(by delta: Int) {
        let next = min(max(currentPageIndex + delta, 0), max(pageCount - 1, 0))
        guard next != currentPageIndex else { return }
        currentPageIndex = next
        requestedPageIndex = next
    }

    private func matchingChapterIndex(forPage pageIndex: Int) -> Int {
        guard !chapters.isEmpty else { return 0 }
        if let idx = chapters.lastIndex(where: { Int($0.start ?? Int64($0.index)) <= pageIndex }) {
            return idx
        }
        return min(max(pageIndex, 0), chapters.count - 1)
    }

    private func persistProgress() {
        guard let document, document.pageCount > 0 else { return }
        let chIdx = matchingChapterIndex(forPage: currentPageIndex)
        let chapter = chapters.indices.contains(chIdx)
            ? chapters[chIdx]
            : BookChapter(url: "pdf://page/\(currentPageIndex)", title: "第 \(currentPageIndex + 1) 页", bookUrl: book.bookUrl, index: chIdx)
        Task {
            await library.updateProgress(for: book, chapter: chapter, position: currentPageIndex)
        }
    }

    private func runPDFSearch() {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let document else {
            searchResults = []
            isSearching = false
            return
        }
        isSearching = true
        let matches = document.findString(query, withOptions: .caseInsensitive)
        var results: [PDFSearchMatch] = []
        results.reserveCapacity(min(matches.count, 100))
        for selection in matches.prefix(100) {
            guard let page = selection.pages.first else { continue }
            let idx = document.index(for: page)
            let rawText = page.string ?? selection.string ?? query
            let snippet: String
            if let range = rawText.range(of: query, options: .caseInsensitive) {
                let start = rawText.index(range.lowerBound, offsetBy: -25, limitedBy: rawText.startIndex) ?? rawText.startIndex
                let end = rawText.index(range.upperBound, offsetBy: 45, limitedBy: rawText.endIndex) ?? rawText.endIndex
                snippet = String(rawText[start..<end]).replacingOccurrences(of: "\n", with: " ")
            } else {
                snippet = selection.string ?? query
            }
            results.append(PDFSearchMatch(pageIndex: idx, snippet: snippet))
        }
        searchResults = results
        isSearching = false
    }
}

private struct PDFKitCanvasView: UIViewRepresentable {
    let document: PDFDocument
    let displayMode: PDFDisplayMode
    let isHorizontal: Bool
    let nightInvert: Bool
    @Binding var currentPageIndex: Int
    @Binding var requestedPageIndex: Int?
    let onTapCanvas: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displaysPageBreaks = true
        pdfView.maxScaleFactor = 6.0
        pdfView.document = document
        pdfView.displayMode = displayMode
        pdfView.displayDirection = isHorizontal ? .horizontal : .vertical
        pdfView.usePageViewController(displayMode == .singlePage && isHorizontal, withViewOptions: nil)
        pdfView.backgroundColor = .systemBackground

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        pdfView.addGestureRecognizer(tap)

        context.coordinator.attach(to: pdfView)
        return pdfView
    }

    func updateUIView(_ pdfView: PDFView, context: Context) {
        context.coordinator.parent = self
        if pdfView.document !== document {
            pdfView.document = document
        }
        if pdfView.displayMode != displayMode {
            pdfView.displayMode = displayMode
        }
        let targetDirection: PDFDisplayDirection = isHorizontal ? .horizontal : .vertical
        if pdfView.displayDirection != targetDirection {
            pdfView.displayDirection = targetDirection
        }
        let shouldUsePVC = displayMode == .singlePage && isHorizontal
        if pdfView.isUsingPageViewController != shouldUsePVC {
            pdfView.usePageViewController(shouldUsePVC, withViewOptions: nil)
        }
        applyNightFilter(to: pdfView, enabled: nightInvert)

        if let target = requestedPageIndex,
           let page = document.page(at: target) {
            DispatchQueue.main.async {
                if self.requestedPageIndex == target {
                    self.requestedPageIndex = nil
                }
                if pdfView.currentPage !== page {
                    pdfView.go(to: page)
                }
            }
        }
    }

    private func applyNightFilter(to pdfView: PDFView, enabled: Bool) {
        pdfView.backgroundColor = .systemBackground
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PDFKitCanvasView
        private weak var pdfView: PDFView?
        private nonisolated(unsafe) var observer: NSObjectProtocol?

        init(_ parent: PDFKitCanvasView) {
            self.parent = parent
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }

        func attach(to pdfView: PDFView) {
            self.pdfView = pdfView
            observer = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: pdfView,
                queue: .main
            ) { [weak self] _ in
                guard let self, let pdfView = self.pdfView,
                      let doc = pdfView.document,
                      let page = pdfView.currentPage else { return }
                let idx = doc.index(for: page)
                if idx >= 0, idx != self.parent.currentPageIndex {
                    self.parent.currentPageIndex = idx
                }
            }
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = pdfView, view.bounds.width > 0 else { return }
            parent.onTapCanvas()
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

private struct PDFNightInvertModifier: ViewModifier {
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.colorInvert().brightness(-0.08)
        } else {
            content
        }
    }
}
