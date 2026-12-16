import SwiftUI
import UIKit
import ImageIO

enum ComicReadingMode: Int, CaseIterable, Identifiable {
    case strip = 0
    case paged = 1
    case pagedRTL = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .strip: "条漫滚动"
        case .paged: "横向翻页"
        case .pagedRTL: "日漫右翻左"
        }
    }

    var systemImage: String {
        switch self {
        case .strip: "rectangle.grid.1x2"
        case .paged: "book.pages"
        case .pagedRTL: "arrow.left.to.line"
        }
    }
}

/// Reusable rows keep long image chapters from retaining every decoded page.
/// Supports pinch-to-zoom, double-tap zoom, and ahead-of-viewport image prefetching.
struct ReaderComicView: UIViewRepresentable {
    let blocks: [ChapterContentBlock]
    let source: BookSource
    let book: Book
    let chapter: BookChapter
    let background: UIColor
    let foreground: UIColor
    let fontSize: CGFloat
    let requestedPosition: Int
    let jumpPosition: Int?
    let onPosition: (Int, Int, Int) -> Void
    let onTap: () -> Void
    var onTapInteractiveImage: ((ChapterImageDescriptor) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ComicZoomContainerView {
        let container = ComicZoomContainerView(frame: .zero)
        container.minimumZoomScale = 1.0
        container.maximumZoomScale = 3.5
        container.bouncesZoom = true
        container.showsHorizontalScrollIndicator = false
        container.showsVerticalScrollIndicator = false
        container.contentInsetAdjustmentBehavior = .never
        container.delegate = context.coordinator

        let table = ComicTableView(frame: .zero, style: .plain)
        table.accessibilityIdentifier = "reader.comic"
        table.separatorStyle = .none
        table.contentInsetAdjustmentBehavior = .never
        table.register(ComicCell.self, forCellReuseIdentifier: "comic")
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.estimatedRowHeight = 0
        table.isPrefetchingEnabled = false
        table.onWidthChanged = { [weak coordinator = context.coordinator] in coordinator?.resize() }

        container.attachTable(table)

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = context.coordinator

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.require(toFail: doubleTap)
        tap.delegate = context.coordinator

        table.addGestureRecognizer(doubleTap)
        table.addGestureRecognizer(tap)

        context.coordinator.zoomContainer = container
        context.coordinator.table = table
        return container
    }

    func updateUIView(_ container: ComicZoomContainerView, context: Context) {
        let coordinator = context.coordinator
        guard let table = coordinator.table else { return }
        let changed = coordinator.owner.chapter != chapter || coordinator.owner.blocks != blocks
        let styleChanged = coordinator.owner.fontSize != fontSize || coordinator.owner.foreground != foreground
        coordinator.owner = self
        container.backgroundColor = background
        table.backgroundColor = background
        if changed || !coordinator.configured {
            coordinator.configured = true
            coordinator.restorePosition = requestedPosition
            coordinator.ratios = [:]
            coordinator.lastJump = nil
            coordinator.lastPublished = []
            coordinator.cancelPrefetches()
            if container.zoomScale != 1.0 {
                container.setZoomScale(1.0, animated: false)
            }
            table.reloadData()
        } else if styleChanged {
            table.reloadData()
        }
        if let jumpPosition, coordinator.lastJump != jumpPosition {
            coordinator.lastJump = jumpPosition
            coordinator.restorePosition = jumpPosition
        } else if jumpPosition == nil {
            coordinator.lastJump = nil
        }
        DispatchQueue.main.async { [weak coordinator] in coordinator?.restore() }
    }

    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate {
        var owner: ReaderComicView
        weak var zoomContainer: ComicZoomContainerView?
        weak var table: UITableView?
        var configured = false
        var ratios: [Int: CGFloat] = [:]
        var restorePosition: Int?
        var lastJump: Int?
        var lastPublished: [Int] = []
        private let images = NSCache<NSString, UIImage>()
        private var prefetchTasks: [String: Task<Void, Never>] = [:]

        init(_ owner: ReaderComicView) {
            self.owner = owner
            super.init()
            images.totalCostLimit = 64 * 1024 * 1024
        }

        deinit { cancelPrefetches() }

        func cancelPrefetches() {
            prefetchTasks.values.forEach { $0.cancel() }
            prefetchTasks.removeAll()
        }

        // MARK: - Zooming

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            scrollView === zoomContainer ? table : nil
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            guard scrollView === zoomContainer else { return }
            table?.isScrollEnabled = scrollView.zoomScale <= 1.02
        }

        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            if let table,
               let indexPath = table.indexPathForRow(at: gesture.location(in: table)),
               owner.blocks.indices.contains(indexPath.row),
               case .image(let address) = owner.blocks[indexPath.row].content {
                let descriptor = ChapterImageParser.parseAddress(address)
                if descriptor.clickJS != nil, let onTapImage = owner.onTapInteractiveImage {
                    onTapImage(descriptor)
                    return
                }
            }
            owner.onTap()
        }

        @objc func doubleTapped(_ gesture: UITapGestureRecognizer) {
            guard let container = zoomContainer, let table else { return }
            if container.zoomScale > 1.05 {
                container.setZoomScale(1.0, animated: true)
            } else {
                let targetScale: CGFloat = 2.4
                let point = gesture.location(in: table)
                let size = CGSize(
                    width: container.bounds.width / targetScale,
                    height: container.bounds.height / targetScale
                )
                let rect = CGRect(
                    x: point.x - size.width / 2,
                    y: point.y - size.height / 2,
                    width: size.width,
                    height: size.height
                )
                container.zoom(to: rect, animated: true)
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if current is UIControl { return false }
                view = current.superview
            }
            return true
        }

        func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { owner.blocks.count }
        func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
            switch owner.blocks[indexPath.row].content {
            case .image:
                return max(100, tableView.bounds.width * (ratios[indexPath.row] ?? 1.4))
            case .text(let text):
                let rect = (text as NSString).boundingRect(with: CGSize(width: max(1, tableView.bounds.width - 32), height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: [.font: UIFont.systemFont(ofSize: owner.fontSize)], context: nil)
                return ceil(rect.height) + 24
            }
        }

        func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
            let cell = tableView.dequeueReusableCell(withIdentifier: "comic", for: indexPath) as! ComicCell
            cell.reset()
            cell.backgroundColor = owner.background
            cell.caption.textColor = owner.foreground
            cell.caption.font = .systemFont(ofSize: owner.fontSize)
            switch owner.blocks[indexPath.row].content {
            case .text(let text): cell.caption.text = text
            case .image(let address):
                let page = owner.blocks.prefix(indexPath.row + 1).filter { if case .image = $0.content { return true }; return false }.count
                cell.picture.accessibilityLabel = "漫画第\(page)张"
                cell.picture.accessibilityIdentifier = "reader.comic.image.\(page)"
                cell.retryIdentifier = "reader.comic.retry.\(page)"
                cell.onRetry = { [weak self, weak cell] in
                    guard let self, let cell else { return }
                    self.load(address, row: indexPath.row, cell: cell)
                }
                load(address, row: indexPath.row, cell: cell)
                prefetchUpcomingImages(after: indexPath.row)
            }
            return cell
        }

        private func prefetchUpcomingImages(after row: Int) {
            let source = owner.source, book = owner.book, chapter = owner.chapter
            let targetWidth = max(table?.bounds.width ?? UIScreen.main.bounds.width, 320)
            var scheduled = 0
            var candidate = row + 1
            while candidate < owner.blocks.count && scheduled < 2 {
                if case .image(let address) = owner.blocks[candidate].content {
                    let keyString = "\(source.id)|\(chapter.url)|\(address)"
                    let key = keyString as NSString
                    if images.object(forKey: key) == nil, prefetchTasks[keyString] == nil {
                        prefetchTasks[keyString] = Task { [weak self] in
                            defer {
                                Task { @MainActor [weak self] in
                                    self?.prefetchTasks.removeValue(forKey: keyString)
                                }
                            }
                            guard let image = try? await ComicImageDecoder.loadImage(
                                address: address,
                                source: source,
                                book: book,
                                chapter: chapter,
                                targetWidth: targetWidth
                            ) else { return }
                            guard !Task.isCancelled else { return }
                            await MainActor.run { [weak self] in
                                guard let self, self.owner.chapter == chapter else { return }
                                self.images.setObject(image, forKey: key, cost: (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0))
                            }
                        }
                    }
                    scheduled += 1
                }
                candidate += 1
            }
        }

        private func load(_ address: String, row: Int, cell: ComicCell) {
            cell.task?.cancel()
            cell.setRetryVisible(false)
            cell.caption.text = nil
            let source = owner.source, book = owner.book, chapter = owner.chapter
            let key = "\(source.id)|\(chapter.url)|\(address)" as NSString
            if let image = images.object(forKey: key) {
                cell.show(image)
                updateSize(image, row: row)
                return
            }
            cell.spinner.startAnimating()
            cell.task = Task { [weak self, weak cell] in
                do {
                    let targetWidth = max(self?.table?.bounds.width ?? UIScreen.main.bounds.width, 320)
                    let image = try await ComicImageDecoder.loadImage(
                        address: address,
                        source: source,
                        book: book,
                        chapter: chapter,
                        targetWidth: targetWidth
                    )
                    try Task.checkCancellation()
                    guard let self, let cell else { return }
                    guard self.owner.chapter == chapter else { return }
                    self.images.setObject(image, forKey: key, cost: (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0))
                    cell.show(image)
                    self.updateSize(image, row: row)
                } catch {
                    guard !Task.isCancelled, let cell else { return }
                    let descriptor = ChapterImageParser.parseAddress(address)
                    if descriptor.clickJS != nil {
                        let fallbackWidth = min(max(self?.table?.bounds.width ?? UIScreen.main.bounds.width, 160), 220)
                        let badge = ReaderAttributedContentBuilder.makeFallbackBadgeImage(
                            title: "查看评论 〉",
                            width: fallbackWidth,
                            fontSize: max(self?.owner.fontSize ?? 16, 13) * 0.85,
                            foreground: self?.owner.foreground ?? .label,
                            scale: UIScreen.main.scale
                        )
                        cell.show(badge)
                        self?.updateSize(badge, row: row)
                        return
                    }
                    cell.spinner.stopAnimating()
                    cell.caption.text = "图片加载失败\n\(error.localizedDescription)"
                    cell.setRetryVisible(true)
                }
            }
        }

        private func updateSize(_ image: UIImage, row: Int) {
            let ratio = image.size.height / max(image.size.width, 1)
            guard ratios[row] != ratio else { return }
            ratios[row] = ratio
            // Do not update table geometry from cellForRowAt.
            DispatchQueue.main.async { [weak self] in
                guard let self, let table = self.table else { return }
                let anchor = table.indexPathsForVisibleRows?.first
                let offset = anchor.map { table.contentOffset.y - table.rectForRow(at: $0).minY } ?? 0
                UIView.performWithoutAnimation {
                    table.beginUpdates()
                    table.endUpdates()
                    if let anchor, anchor.row < self.owner.blocks.count, self.restorePosition == nil {
                        table.contentOffset.y = max(0, min(table.rectForRow(at: anchor).minY + offset,
                            max(0, table.contentSize.height - table.bounds.height)))
                    }
                }
                self.restore()
                self.publishPosition()
            }
        }

        func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
            if let cell = cell as? ComicCell, cell.task?.isCancelled == true { cell.onRetry?() }
        }
        func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
            DispatchQueue.main.async { [weak tableView, weak cell] in
                guard let cell, tableView?.visibleCells.contains(where: { $0 === cell }) != true else { return }
                (cell as? ComicCell)?.task?.cancel()
            }
        }
        func resize() {
            guard let table else { return }
            let position = restorePosition ?? lastPublished.first ?? owner.requestedPosition
            table.reloadData()
            restorePosition = position
            restore()
        }
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            if scrollView === table { restorePosition = nil }
        }
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard scrollView === table, restorePosition == nil else { return }
            publishPosition()
        }
        func restore() {
            guard let table, table.bounds.width > 0, let position = restorePosition, !owner.blocks.isEmpty else { return }
            let row = owner.blocks.lastIndex(where: { $0.range.location <= position }) ?? 0
            table.layoutIfNeeded()
            let range = owner.blocks[row].range
            let fraction = min(max(CGFloat(position - range.location) / CGFloat(max(range.length, 1)), 0), 0.999)
            let rect = table.rectForRow(at: IndexPath(row: row, section: 0))
            table.setContentOffset(CGPoint(x: 0, y: min(rect.minY + rect.height * fraction,
                max(0, table.contentSize.height - table.bounds.height))), animated: false)
            publishPosition()
        }
        private func publishPosition() {
            guard let table, let row = table.indexPathForRow(at: CGPoint(x: 1, y: table.contentOffset.y + 1))?.row,
                  owner.blocks.indices.contains(row) else { return }
            let rect = table.rectForRow(at: IndexPath(row: row, section: 0))
            let range = owner.blocks[row].range
            let fraction = min(max((table.contentOffset.y - rect.minY) / max(rect.height, 1), 0), 0.999)
            let position = range.location + Int(CGFloat(range.length) * fraction)
            let images = owner.blocks.enumerated().filter { if case .image = $0.element.content { return true }; return false }
            let page = max(1, images.filter { $0.offset <= row }.count)
            let values = [position, page, images.count]
            guard lastPublished != values else { return }
            lastPublished = values
            let chapter = owner.chapter
            let callback = owner.onPosition
            DispatchQueue.main.async { [weak self] in
                guard self?.owner.chapter == chapter else { return }
                callback(position, page, images.count)
            }
        }
    }
}

final class ComicZoomContainerView: UIScrollView {
    private weak var hostedTable: UITableView?

    func attachTable(_ table: UITableView) {
        hostedTable = table
        addSubview(table)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let table = hostedTable, zoomScale <= 1.001, bounds.width > 0, bounds.height > 0 else { return }
        if table.frame != bounds {
            table.frame = bounds
            contentSize = bounds.size
        }
    }
}

// MARK: - Horizontal Paged & Landscape Double-Page Comic Reader

struct ReaderComicPagedView: View {
    let blocks: [ChapterContentBlock]
    let source: BookSource
    let book: Book
    let chapter: BookChapter
    let background: UIColor
    let isRTL: Bool
    let doublePageInLandscape: Bool
    let requestedPosition: Int
    let onPosition: (Int, Int, Int) -> Void
    let onTap: () -> Void
    let onNextChapter: () -> Void
    let onPreviousChapter: () -> Void
    var onTapInteractiveImage: ((ChapterImageDescriptor) -> Void)? = nil

    @State private var currentSpreadIndex = 0
    @State private var didRestoreInitial = false

    private struct Spread: Identifiable {
        let id: Int
        let items: [ComicPageItem]
    }

    private var imageItems: [ComicPageItem] {
        var result: [ComicPageItem] = []
        for block in blocks {
            if case .image(let address) = block.content {
                result.append(ComicPageItem(id: result.count, address: address, range: block.range, pageNumber: result.count + 1))
            }
        }
        return result
    }

    var body: some View {
        GeometryReader { proxy in
            let isLandscape = proxy.size.width > proxy.size.height
            let spreads = makeSpreads(isDoublePage: doublePageInLandscape && isLandscape)
            let displaySpreads = isRTL ? Array(spreads.reversed()) : spreads

            if displaySpreads.isEmpty {
                Color(uiColor: background)
                    .onTapGesture(perform: onTap)
            } else {
                TabView(selection: $currentSpreadIndex) {
                    ForEach(Array(displaySpreads.enumerated()), id: \.offset) { offset, spread in
                        ComicSpreadPageView(
                            items: isRTL && spread.items.count == 2 ? Array(spread.items.reversed()) : spread.items,
                            source: source,
                            book: book,
                            chapter: chapter,
                            background: background,
                            onTapCenter: {
                                if spread.items.count == 1,
                                   let item = spread.items.first,
                                   let onTapImage = onTapInteractiveImage {
                                    let descriptor = ChapterImageParser.parseAddress(item.address)
                                    if descriptor.clickJS != nil {
                                        onTapImage(descriptor)
                                        return
                                    }
                                }
                                onTap()
                            },
                            onTapLeft: { stepPage(isRTL ? 1 : -1, totalSpreads: displaySpreads.count) },
                            onTapRight: { stepPage(isRTL ? -1 : 1, totalSpreads: displaySpreads.count) }
                        )
                        .tag(offset)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .background(Color(uiColor: background))
                .onAppear {
                    restoreInitialSpread(displaySpreads: displaySpreads)
                }
                .onChange(of: chapter.id) { _ in
                    didRestoreInitial = false
                    restoreInitialSpread(displaySpreads: displaySpreads)
                }
                .onChange(of: blocks) { _ in
                    didRestoreInitial = false
                    restoreInitialSpread(displaySpreads: displaySpreads)
                }
                .onChange(of: currentSpreadIndex) { newIndex in
                    publishSpread(index: newIndex, displaySpreads: displaySpreads)
                }
            }
        }
    }

    private func makeSpreads(isDoublePage: Bool) -> [Spread] {
        let items = imageItems
        guard !items.isEmpty else { return [] }
        guard isDoublePage else {
            return items.enumerated().map { Spread(id: $0.offset, items: [$0.element]) }
        }
        var spreads: [Spread] = []
        var idx = 0
        while idx < items.count {
            let end = min(idx + 2, items.count)
            spreads.append(Spread(id: spreads.count, items: Array(items[idx..<end])))
            idx = end
        }
        return spreads
    }

    private func restoreInitialSpread(displaySpreads: [Spread]) {
        guard !didRestoreInitial, !displaySpreads.isEmpty else { return }
        didRestoreInitial = true
        if let targetIdx = displaySpreads.firstIndex(where: { spread in
            spread.items.contains { $0.range.location <= requestedPosition && requestedPosition < NSMaxRange($0.range) }
        }) {
            currentSpreadIndex = targetIdx
        } else {
            currentSpreadIndex = isRTL ? max(displaySpreads.count - 1, 0) : 0
        }
        publishSpread(index: currentSpreadIndex, displaySpreads: displaySpreads)
    }

    private func publishSpread(index: Int, displaySpreads: [Spread]) {
        guard displaySpreads.indices.contains(index),
              let first = displaySpreads[index].items.first else { return }
        onPosition(first.range.location, first.pageNumber, imageItems.count)
    }

    private func stepPage(_ delta: Int, totalSpreads: Int) {
        let target = currentSpreadIndex + (isRTL ? -delta : delta)
        if target < 0 {
            if isRTL { onNextChapter() } else { onPreviousChapter() }
        } else if target >= totalSpreads {
            if isRTL { onPreviousChapter() } else { onNextChapter() }
        } else {
            withAnimation(.easeInOut(duration: 0.2)) {
                currentSpreadIndex = target
            }
        }
    }
}

private struct ComicPageItem: Identifiable, Equatable {
    let id: Int
    let address: String
    let range: NSRange
    let pageNumber: Int
}

private struct ComicSpreadPageView: View {
    let items: [ComicPageItem]
    let source: BookSource
    let book: Book
    let chapter: BookChapter
    let background: UIColor
    let onTapCenter: () -> Void
    let onTapLeft: () -> Void
    let onTapRight: () -> Void

    @State private var loadedImages: [Int: UIImage] = [:]
    @State private var failedErrors: [Int: String] = [:]
    @State private var loadingIDs: Set<Int> = []

    var body: some View {
        ZStack {
            Color(uiColor: background)
            if items.allSatisfy({ loadedImages[$0.id] != nil }) {
                ZoomableComicSpreadCanvas(
                    images: items.compactMap { loadedImages[$0.id] },
                    background: background,
                    onTapLeft: onTapLeft,
                    onTapCenter: onTapCenter,
                    onTapRight: onTapRight
                )
            } else if let failed = items.first(where: { failedErrors[$0.id] != nil }),
                      let message = failedErrors[failed.id] {
                ZStack {
                    HStack(spacing: 0) {
                        Color.clear.contentShape(Rectangle()).onTapGesture(perform: onTapLeft)
                        Color.clear.contentShape(Rectangle()).onTapGesture(perform: onTapCenter)
                        Color.clear.contentShape(Rectangle()).onTapGesture(perform: onTapRight)
                    }
                    VStack(spacing: 12) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("第 \(failed.pageNumber) 页加载失败")
                            .font(.headline)
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("重试加载") {
                            Task { await loadAll(force: true) }
                        }
                        .readingSecondaryButtonStyle()
                    }
                    .padding(24)
                }
            } else {
                ZStack {
                    HStack(spacing: 0) {
                        Color.clear.contentShape(Rectangle()).onTapGesture(perform: onTapLeft)
                        Color.clear.contentShape(Rectangle()).onTapGesture(perform: onTapCenter)
                        Color.clear.contentShape(Rectangle()).onTapGesture(perform: onTapRight)
                    }
                    ProgressView("正在加载漫画页…")
                        .allowsHitTesting(false)
                }
            }
        }
        .task(id: items.map(\.address).joined(separator: "|")) {
            await loadAll(force: false)
        }
    }

    private func loadAll(force: Bool) async {
        for item in items {
            if !force, loadedImages[item.id] != nil { continue }
            failedErrors[item.id] = nil
            loadingIDs.insert(item.id)
            do {
                let image = try await ComicImageDecoder.loadImage(
                    address: item.address,
                    source: source,
                    book: book,
                    chapter: chapter,
                    targetWidth: UIScreen.main.bounds.width
                )
                guard !Task.isCancelled else { return }
                loadedImages[item.id] = image
            } catch {
                guard !Task.isCancelled else { return }
                failedErrors[item.id] = error.localizedDescription
            }
            loadingIDs.remove(item.id)
        }
    }
}

private struct ZoomableComicSpreadCanvas: UIViewRepresentable {
    let images: [UIImage]
    let background: UIColor
    let onTapLeft: () -> Void
    let onTapCenter: () -> Void
    let onTapRight: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.minimumZoomScale = 1.0
        scroll.maximumZoomScale = 4.0
        scroll.bouncesZoom = true
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.delegate = context.coordinator
        scroll.backgroundColor = background

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .fill
        stack.distribution = .fillEqually
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.require(toFail: doubleTap)
        scroll.addGestureRecognizer(doubleTap)
        scroll.addGestureRecognizer(singleTap)

        context.coordinator.scrollView = scroll
        context.coordinator.stackView = stack
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        context.coordinator.parent = self
        scroll.backgroundColor = background
        guard let stack = context.coordinator.stackView else { return }
        if context.coordinator.renderedImages != images {
            context.coordinator.renderedImages = images
            stack.arrangedSubviews.forEach { view in
                stack.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            for image in images {
                let imageView = UIImageView(image: image)
                imageView.contentMode = .scaleAspectFit
                imageView.clipsToBounds = true
                stack.addArrangedSubview(imageView)
            }
            scroll.setZoomScale(1.0, animated: false)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: ZoomableComicSpreadCanvas
        weak var scrollView: UIScrollView?
        weak var stackView: UIStackView?
        var renderedImages: [UIImage] = []

        init(_ parent: ZoomableComicSpreadCanvas) {
            self.parent = parent
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { stackView }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView, let stackView else { return }
            if scrollView.zoomScale > 1.05 {
                scrollView.setZoomScale(1.0, animated: true)
            } else {
                let targetScale: CGFloat = 2.5
                let point = gesture.location(in: stackView)
                let size = CGSize(
                    width: scrollView.bounds.width / targetScale,
                    height: scrollView.bounds.height / targetScale
                )
                let rect = CGRect(
                    x: point.x - size.width / 2,
                    y: point.y - size.height / 2,
                    width: size.width,
                    height: size.height
                )
                scrollView.zoom(to: rect, animated: true)
            }
        }

        @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView, scrollView.bounds.width > 0 else { return }
            let ratio = gesture.location(in: scrollView).x / scrollView.bounds.width
            if ratio < 0.28 {
                parent.onTapLeft()
            } else if ratio > 0.72 {
                parent.onTapRight()
            } else {
                parent.onTapCenter()
            }
        }
    }
}

// MARK: - Shared Image Decoder

private enum ComicImageDecoder {
    static func loadImage(
        address: String,
        source: BookSource,
        book: Book,
        chapter: BookChapter,
        targetWidth: CGFloat
    ) async throws -> UIImage {
        let data = try await ChapterImageLoader().load(address, source: source, book: book, chapter: chapter)
        if let decoded = await Task.detached(priority: .userInitiated, operation: { () -> UIImage? in
            guard !Task.isCancelled,
                  let imgSource = CGImageSourceCreateWithData(data as CFData, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(imgSource, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 4096,
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }).value {
            return decoded
        }
        if let svg = await MainActor.run(body: {
            ReaderSVGRenderer.shared.render(svgData: data, targetWidth: targetWidth)
        }) {
            return svg
        }
        throw ChapterImageError.emptyImage
    }
}

private final class ComicCell: UITableViewCell {
    let picture = UIImageView()
    let caption = UILabel()
    let spinner = UIActivityIndicatorView(style: .medium)
    let retry = UIButton(type: .system)
    var task: Task<Void, Never>?
    var onRetry: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        picture.contentMode = .scaleAspectFit
        picture.isAccessibilityElement = true
        caption.numberOfLines = 0
        caption.textAlignment = .center
        retry.setTitle("重试图片", for: .normal)
        retry.addTarget(self, action: #selector(retryImage), for: .touchUpInside)
        for view in [picture, caption, spinner, retry] { contentView.addSubview(view) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = contentView.bounds
        caption.frame = contentView.bounds.insetBy(dx: 16, dy: 12)
        spinner.center = CGPoint(x: bounds.midX, y: bounds.midY)
        retry.frame = CGRect(x: 20, y: max(0, bounds.height - 56), width: bounds.width - 40, height: 44)
    }
    override func prepareForReuse() { super.prepareForReuse(); reset() }
    func reset() {
        task?.cancel(); task = nil; onRetry = nil
        picture.image = nil; picture.isHidden = true
        caption.text = nil; setRetryVisible(false); spinner.stopAnimating()
    }
    func show(_ image: UIImage) {
        picture.image = image; picture.isHidden = false
        caption.text = nil; setRetryVisible(false); spinner.stopAnimating()
    }
    func setRetryVisible(_ visible: Bool) {
        retry.isHidden = !visible
        retry.isAccessibilityElement = visible
        retry.accessibilityElementsHidden = !visible
        retry.accessibilityIdentifier = visible ? retryIdentifier : nil
    }
    var retryIdentifier: String?
    @objc private func retryImage() { onRetry?() }
}

private final class ComicTableView: UITableView {
    var onWidthChanged: (() -> Void)?
    private var lastWidth: CGFloat = 0
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.width != lastWidth else { return }
        lastWidth = bounds.width
        DispatchQueue.main.async { [weak self] in self?.onWidthChanged?() }
    }
}
