import SwiftUI
import UIKit

struct ReaderTextPage {
    let offset: CGFloat
    let height: CGFloat
    let characterRange: NSRange

    /// TextKit line fragments include line/paragraph spacing and mixed fonts.
    /// A page break must fall between these fragments, never through a glyph.
    @MainActor static func layout(in view: UITextView, height: CGFloat) -> [ReaderTextPage] {
        let manager = view.layoutManager
        manager.ensureLayout(for: view.textContainer)
        var pages: [ReaderTextPage] = []
        var startY: CGFloat = 0
        var endY: CGFloat = 0
        var startGlyph = 0
        var endGlyph = 0
        func appendPage() {
            guard endGlyph > startGlyph else { return }
            let glyphs = NSRange(location: startGlyph, length: endGlyph - startGlyph)
            let characters = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            pages.append(.init(offset: startY, height: endY - startY, characterRange: characters))
        }
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) {
            rect, _, _, glyphs, _ in
            if endGlyph > startGlyph, rect.maxY - startY > height + 0.01 {
                appendPage()
                startY = rect.minY
                startGlyph = glyphs.location
            }
            endY = rect.maxY
            endGlyph = NSMaxRange(glyphs)
        }
        appendPage()
        return pages
    }
}

private final class ReaderLayoutTextView: UITextView {
    var onLayout: ((UITextView) -> Void)?
    var onCopied: ((String) -> Void)?
    private var reportedSize = CGSize.zero
    private var reportedContentSize = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0,
              bounds.size != reportedSize || contentSize != reportedContentSize else { return }
        reportedSize = bounds.size
        reportedContentSize = contentSize
        onLayout?(self)
    }

    override func copy(_ sender: Any?) {
        let range = selectedRange
        guard range.length > 0, NSMaxRange(range) <= textStorage.length else {
            super.copy(sender)
            return
        }
        let raw = (textStorage.string as NSString).substring(with: range)
        let cleaned = Self.cleanCopiedText(raw)
        UIPasteboard.general.string = cleaned
        onCopied?(cleaned)
    }

    static func cleanCopiedText(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\u{FFFC}", with: "")
            .replacingOccurrences(of: "\u{2009}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ReaderTextView: UIViewRepresentable {
    let text: String
    let title: String
    let previousTitle: String?
    let previousText: String
    let isPreviousReady: Bool
    let continuationTitle: String?
    let continuationText: String
    let isContinuationReady: Bool
    let isVolume: Bool
    let fontSize: Double
    let fontPath: String
    var fontRevision = 0
    let letterSpacing: Double
    let lineSpacing: Double
    let paragraphSpacing: Double
    let paragraphIndent: String
    let paddingLeft: Double
    let paddingRight: Double
    let paddingTop: Double
    let paddingBottom: Double
    let headerInset: Double
    let footerInset: Double
    let fontWeight: Int
    let titleMode: Int
    let titleSize: Double
    let titleTopSpacing: Double
    let titleBottomSpacing: Double
    let underlineMode: Int
    let isSelectable: Bool
    let fullJustify: Bool
    let pageAnimation: Int
    let isEInkMode: Bool
    let clickActions: [Int]
    let backgroundColor: UIColor
    let foregroundColor: UIColor
    let requestedPosition: Int
    let jumpPosition: Int?
    let renderRevision: Int
    @Binding var readerPosition: Int
    @Binding var pageRanges: [NSRange]
    @Binding var currentPage: Int
    @Binding var totalPages: Int
    let isAutoReading: Bool
    let isAutoReadPaused: Bool
    let isLoadingNextChapter: Bool
    let secondsPerScreen: Double
    let onReachedEnd: (Int) -> Void
    let onReachedStart: (Int) -> Void
    let onEnteredPrevious: (Int) -> Void
    let onEnteredContinuation: (Int) -> Void
    let onDeferredRender: () -> Void
    let onCancelNextLoading: () -> Void
    let onPageChanged: () -> Void
    let onTapAction: (Int) -> Void
    var holdsDisplayedPage = false
    var chapterGeneration = 0
    var pageTurnRequest: ReaderPageTurnRequest? = nil
    var onTapInteractiveImage: ((ChapterImageDescriptor) -> Void)? = nil
    var imageBaseURL: URL? = nil
    var defaultImageStyle: String? = nil
    var imageSource: BookSource? = nil
    var imageBook: Book? = nil
    var imageChapter: BookChapter? = nil
    var onCopyText: ((String) -> Void)? = nil
    var onAddReplaceRule: ((String, Bool) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UITextView {
        // Pagination uses NSLayoutManager. Start in TextKit 1 rather than
        // switching a TextKit 2 view after its content size has been computed.
        let view: ReaderLayoutTextView
        if #available(iOS 16.0, *) {
            view = ReaderLayoutTextView(usingTextLayoutManager: false)
        } else {
            view = ReaderLayoutTextView(frame: .zero)
        }
        view.onLayout = { [weak coordinator = context.coordinator] view in
            guard let coordinator, !coordinator.parent.holdsDisplayedPage, !coordinator.isApplyingContent else { return }
            coordinator.restorePendingPage(in: view)
            coordinator.reapplySettlingPageIfNeeded(in: view, clearAfter: true)
            coordinator.reportPage(in: view)
            coordinator.reportPageRanges(in: view)
        }
        view.onCopied = { [weak coordinator = context.coordinator] text in
            guard let coordinator else { return }
            coordinator.parent.onCopyText?(text)
            if let textView = coordinator.activeTextView {
                coordinator.exitSelectionMode(in: textView)
            }
        }
        view.accessibilityIdentifier = "reader.text"
        let effectivePageAnimation = isEInkMode ? 4 : pageAnimation
        view.backgroundColor = backgroundColor
        view.isOpaque = backgroundColor != .clear
        view.delegate = context.coordinator
        view.isEditable = false
        view.isSelectable = false
        view.alwaysBounceVertical = effectivePageAnimation == 3
        view.isScrollEnabled = true
        view.panGestureRecognizer.isEnabled = effectivePageAnimation == 3
        view.textContainer.lineFragmentPadding = 4
        view.showsVerticalScrollIndicator = false
        view.contentInsetAdjustmentBehavior = .never
        view.isPagingEnabled = false
        view.decelerationRate = effectivePageAnimation == 3 ? .normal : .fast
        context.coordinator.installDisplayLink(for: view)
        context.coordinator.installGestures(on: view)
        context.coordinator.updateInteractionMode(on: view, isScrollMode: effectivePageAnimation == 3)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let wasHoldingPage = context.coordinator.parent.holdsDisplayedPage
        context.coordinator.parent = self
        if holdsDisplayedPage {
            if let request = pageTurnRequest {
                context.coordinator.lastPageTurnRequestID = request.id
            }
            if context.coordinator.isSelectingText {
                context.coordinator.exitSelectionMode(in: view)
            }
            if !wasHoldingPage { context.coordinator.holdDisplayedPage() }
            return
        }
        let chapterChanged = context.coordinator.appliedChapterGeneration != chapterGeneration
        if chapterChanged, context.coordinator.isSelectingText {
            context.coordinator.exitSelectionMode(in: view)
        }
        let viewportSizeChanged = view.bounds.size != .zero
            && context.coordinator.lastViewportSize != view.bounds.size
        if viewportSizeChanged {
            context.coordinator.lastViewportSize = view.bounds.size
        }
        let effectivePageAnimation = isEInkMode ? 4 : pageAnimation
        let selecting = context.coordinator.isSelectingText
        view.alwaysBounceVertical = effectivePageAnimation == 3
        view.isScrollEnabled = true
        view.panGestureRecognizer.isEnabled = effectivePageAnimation == 3 && !selecting
        view.showsVerticalScrollIndicator = false
        view.isPagingEnabled = false
        view.decelerationRate = effectivePageAnimation == 3 ? .normal : .fast
        context.coordinator.updateInteractionMode(on: view, isScrollMode: effectivePageAnimation == 3)
        view.backgroundColor = backgroundColor
        view.isOpaque = backgroundColor != .clear
        if !selecting {
            view.isSelectable = false
            view.selectedRange = NSRange(location: 0, length: 0)
            view.resignFirstResponder()
        }
        view.textContainerInset = .init(
            top: CGFloat(paddingTop + headerInset),
            left: CGFloat(paddingLeft),
            bottom: CGFloat(paddingBottom + footerInset),
            right: CGFloat(paddingRight)
        )
        let contentKey = text.hashValue
        let textLength = text.utf16.count
        let showsContinuation = effectivePageAnimation == 3 && isContinuationReady && continuationTitle != nil
        let showsPrevious = showsContinuation && isPreviousReady && previousTitle != nil
        let adjacentContentKey = "\(showsPrevious)|\(previousTitle ?? "")|\(previousText)|\(showsContinuation)|\(continuationTitle ?? "")|\(continuationText)".hashValue
        let displaysTitle = titleMode != 2 || isVolume
        let titlePrefix = displaysTitle && !title.isEmpty ? title + "\n" : ""
        let availableWidth = view.bounds.width > 0 ? view.bounds.width : UIScreen.main.bounds.width
        let availableHeight = view.bounds.height > 0 ? view.bounds.height : UIScreen.main.bounds.height * 0.78
        let contentWidth = max(availableWidth - CGFloat(paddingLeft + paddingRight) - 8, 120)
        let maxImageHeight: CGFloat? = effectivePageAnimation == 3
            ? nil
            : max(availableHeight - CGFloat(paddingTop + paddingBottom + headerInset + footerInset), 160)
        let hasInlineImages = ReaderAttributedContentBuilder.containsImageMarkup(text)
            || (showsPrevious && ReaderAttributedContentBuilder.containsImageMarkup(previousText))
            || (showsContinuation && ReaderAttributedContentBuilder.containsImageMarkup(continuationText))
        let imageWidthKey = hasInlineImages
            ? "|imgW:\(Int(contentWidth.rounded()))|imgH:\(maxImageHeight.map { Int($0.rounded()) } ?? 0)|imgS:\(defaultImageStyle ?? "")"
            : ""
        let styleKey = "\(contentKey)|\(adjacentContentKey)|\(title)|\(isVolume)|\(fontSize)|\(fontPath)|\(fontRevision)|\(letterSpacing)|\(lineSpacing)|\(paragraphSpacing)|\(paragraphIndent)|\(paddingLeft)|\(paddingRight)|\(paddingTop)|\(paddingBottom)|\(headerInset)|\(footerInset)|\(fontWeight)|\(titleMode)|\(titleSize)|\(titleTopSpacing)|\(titleBottomSpacing)|\(underlineMode)|\(isSelectable)|\(fullJustify)|\(effectivePageAnimation)|\(foregroundColor.hash)\(imageWidthKey)"
        if chapterChanged || context.coordinator.styleKey != styleKey {
            if context.coordinator.shouldDeferRender(in: view) {
                context.coordinator.needsDeferredRender = true
                return
            }
            let primaryContentChanged = chapterChanged
                || context.coordinator.contentKey != contentKey
                || context.coordinator.primaryTitle != title
                || context.coordinator.primaryTextLength != textLength
            let position = primaryContentChanged ? requestedPosition : context.coordinator.pendingPagePosition
                ?? context.coordinator.settlingPagePosition
                ?? context.coordinator.contentCharacter(at: view.contentOffset, in: view)
            context.coordinator.resetAutoReadForPageChange()
            context.coordinator.resetPageRangeRetry()
            context.coordinator.contentKey = contentKey
            context.coordinator.primaryTitle = title
            context.coordinator.primaryTextLength = textLength
            context.coordinator.appliedChapterGeneration = chapterGeneration
            context.coordinator.styleKey = styleKey
            let typography = ReaderTypography(configuration: self)
            let bodyAttributes = typography.bodyAttributes
            let displayScale = view.traitCollection.displayScale > 0 ? view.traitCollection.displayScale : UIScreen.main.scale
            let rendered = NSMutableAttributedString(string: "")
            context.coordinator.previousBodyStart = nil
            context.coordinator.previousBodyEnd = nil
            context.coordinator.continuationSectionStart = nil
            context.coordinator.continuationBodyStart = nil
            if showsPrevious {
                let previousHeading = displaysTitle ? (previousTitle ?? "") + "\n" : ""
                rendered.append(NSAttributedString(string: previousHeading, attributes: typography.headingAttributes))
                context.coordinator.previousBodyStart = rendered.length
                if previousText.isEmpty {
                    rendered.append(NSAttributedString(string: String(repeating: "\n", count: 80), attributes: bodyAttributes))
                } else {
                    rendered.append(ReaderAttributedContentBuilder.build(
                        body: previousText, bodyAttributes: bodyAttributes,
                        contentWidth: contentWidth, fontSize: CGFloat(fontSize),
                        displayScale: displayScale, foregroundColor: foregroundColor,
                        baseURL: imageBaseURL, maxImageHeight: maxImageHeight,
                        defaultImageStyle: defaultImageStyle, source: imageSource,
                        book: imageBook, chapter: imageChapter
                    ))
                }
                context.coordinator.previousBodyEnd = rendered.length
                rendered.append(NSAttributedString(string: "\n\n", attributes: bodyAttributes))
            }
            context.coordinator.currentSectionStart = rendered.length
            if !titlePrefix.isEmpty {
                rendered.append(NSAttributedString(string: titlePrefix, attributes: typography.headingAttributes))
            }
            context.coordinator.renderedPrefixLength = rendered.length
            rendered.append(ReaderAttributedContentBuilder.build(
                body: text, bodyAttributes: bodyAttributes,
                contentWidth: contentWidth, fontSize: CGFloat(fontSize),
                displayScale: displayScale, foregroundColor: foregroundColor,
                baseURL: imageBaseURL, maxImageHeight: maxImageHeight,
                defaultImageStyle: defaultImageStyle, source: imageSource,
                book: imageBook, chapter: imageChapter
            ))
            context.coordinator.currentBodyEnd = rendered.length
            if showsContinuation {
                rendered.append(NSAttributedString(string: "\n\n", attributes: bodyAttributes))
                context.coordinator.continuationSectionStart = rendered.length
                let continuationHeading = displaysTitle ? (continuationTitle ?? "") + "\n" : ""
                rendered.append(NSAttributedString(string: continuationHeading, attributes: typography.headingAttributes))
                context.coordinator.continuationBodyStart = rendered.length
                if continuationText.isEmpty {
                    rendered.append(NSAttributedString(string: String(repeating: "\n", count: 80), attributes: bodyAttributes))
                } else {
                    rendered.append(ReaderAttributedContentBuilder.build(
                        body: continuationText, bodyAttributes: bodyAttributes,
                        contentWidth: contentWidth, fontSize: CGFloat(fontSize),
                        displayScale: displayScale, foregroundColor: foregroundColor,
                        baseURL: imageBaseURL, maxImageHeight: maxImageHeight,
                        defaultImageStyle: defaultImageStyle, source: imageSource,
                        book: imageBook, chapter: imageChapter
                    ))
                }
            }
            context.coordinator.isApplyingContent = true
            if primaryContentChanged, effectivePageAnimation != 3 {
                context.coordinator.invalidatePagination()
                view.contentInset.bottom = 0
                view.setContentOffset(.zero, animated: false)
            }
            view.textStorage.setAttributedString(rendered)
            view.selectedRange = NSRange(location: 0, length: 0)
            context.coordinator.isApplyingContent = false
            context.coordinator.scroll(to: position, in: view)
            let generation = context.coordinator.layoutGeneration
            DispatchQueue.main.async { [weak coordinator = context.coordinator] in
                guard let coordinator, coordinator.layoutGeneration == generation else { return }
                coordinator.reapplySettlingPageIfNeeded(in: view, clearAfter: true)
                coordinator.reportPage(in: view)
                coordinator.reportPageRanges(in: view)
            }
        } else if viewportSizeChanged {
            context.coordinator.scroll(
                to: context.coordinator.pendingPagePosition
                    ?? context.coordinator.settlingPagePosition
                    ?? readerPosition,
                in: view
            )
            let generation = context.coordinator.layoutGeneration
            DispatchQueue.main.async { [weak coordinator = context.coordinator] in
                guard let coordinator, coordinator.layoutGeneration == generation else { return }
                coordinator.reapplySettlingPageIfNeeded(in: view, clearAfter: true)
                coordinator.reportPage(in: view)
                coordinator.reportPageRanges(in: view)
            }
        }
        if let jumpPosition, context.coordinator.lastJumpPosition != jumpPosition {
            context.coordinator.lastJumpPosition = jumpPosition
            context.coordinator.scroll(to: jumpPosition, in: view)
        } else if jumpPosition == nil {
            context.coordinator.lastJumpPosition = nil
        }
        context.coordinator.updateLoadingFooter(in: view, visible: isLoadingNextChapter)
        context.coordinator.updateAutoRead(
            isRunning: isAutoReading,
            isPaused: isAutoReadPaused,
            secondsPerScreen: secondsPerScreen
        )
        // SwiftUI can reset the bindings after the chapter's TextKit layout has
        // already completed. Reconcile them even when the text/style is unchanged.
        if view.bounds.width > 0, view.bounds.height > 0 {
            context.coordinator.reportPage(in: view)
            if pageRanges.isEmpty { context.coordinator.reportPageRanges(in: view) }
        }
        if let request = pageTurnRequest, context.coordinator.lastPageTurnRequestID != request.id {
            context.coordinator.lastPageTurnRequestID = request.id
            let direction = request.direction
            Task { @MainActor [weak coordinator = context.coordinator] in
                coordinator?.turnPage(direction)
            }
        }
    }

    static func dismantleUIView(_ view: UITextView, coordinator: Coordinator) {
        coordinator.invalidate()
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var parent: ReaderTextView
        var contentKey = 0
        var primaryTitle = ""
        var primaryTextLength = 0
        var appliedChapterGeneration: Int?
        var styleKey = ""
        var renderedPrefixLength = 0
        var currentSectionStart = 0
        var currentBodyEnd = 0
        var previousBodyStart: Int?
        var previousBodyEnd: Int?
        var continuationSectionStart: Int?
        var continuationBodyStart: Int?
        var lastJumpPosition: Int?
        private(set) var pendingPagePosition: Int?
        private(set) var settlingPagePosition: Int?
        private(set) var layoutGeneration = 0
        var lastViewportSize = CGSize.zero

        private var isScrollMode: Bool {
            (parent.isEInkMode ? 4 : parent.pageAnimation) == 3
        }

        func invalidatePagination() {
            paginationKey = ""
            cachedPages = []
        }
        private var isAutoReading = false
        private var isAutoReadPaused = false
        private var secondsPerScreen = 10.0
        private weak var textView: UITextView?
        private var displayLink: CADisplayLink?
        private var lastTimestamp: CFTimeInterval = 0
        private var isUserDragging = false
        private var lastDragOffsetY: CGFloat = 0
        private var dragDirection = 0
        private var didReachEnd = false
        private var didReachStart = false
        private var didEnterPrevious = false
        private var didEnterContinuation = false
        private var pendingPreviousPosition: Int?
        private var pendingContinuationPosition: Int?
        var needsDeferredRender = false
        var isApplyingContent = false
        private var isTurningPage = false
        private var isRenderingAutoPage = false
        private var lastReportedPage: Int?
        private var autoPageProgress: CGFloat = 0
        private var eInkElapsed: CFTimeInterval = 0
        private var eInkPageInterval: CFTimeInterval = 10
        private var autoPageTarget: CGFloat?
        private weak var autoPageOverlay: UIImageView?
        private var pageRangeRetryCount = 0
        private weak var nextSwipe: UISwipeGestureRecognizer?
        private weak var previousSwipe: UISwipeGestureRecognizer?
        private weak var readerTap: UITapGestureRecognizer?
        private weak var readerLongPress: UILongPressGestureRecognizer?
        private weak var loadingFooter: UIView?
        private weak var selectionActionBar: UIView?
        private(set) var isSelectingText = false
        private var selectionLockedOffsetY: CGFloat?
        private var isUpdatingSelectionProgrammatically = false
        var activeTextView: UITextView? { textView }
        private var didRequestLoadingCancellation = false
        private var cachedPages: [ReaderTextPage] = []
        private var paginationKey = ""
        private let pageMask = CAShapeLayer()
        var lastPageTurnRequestID: UUID?

        init(parent: ReaderTextView) { self.parent = parent }

        func installDisplayLink(for view: UITextView) {
            textView = view
            let link = CADisplayLink(target: self, selector: #selector(step(_:)))
            link.isPaused = true
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        func installGestures(on view: UITextView) {
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
            tap.delaysTouchesBegan = false
            tap.cancelsTouchesInView = false
            tap.delegate = self
            view.addGestureRecognizer(tap)
            readerTap = tap
            let longPress = UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
            longPress.minimumPressDuration = 0.42
            longPress.delegate = self
            view.addGestureRecognizer(longPress)
            readerLongPress = longPress
            let next = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            next.direction = .left
            view.addGestureRecognizer(next)
            let previous = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            previous.direction = .right
            view.addGestureRecognizer(previous)
            nextSwipe = next
            previousSwipe = previous
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if let bar = selectionActionBar, let touched = touch.view, touched.isDescendant(of: bar) {
                return false
            }
            if gestureRecognizer === readerLongPress, isSelectingText {
                return false
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if isSelectingText {
                return gestureRecognizer === readerTap || otherGestureRecognizer === readerTap
            }
            return gestureRecognizer === readerTap || otherGestureRecognizer === readerTap
        }

        func updateInteractionMode(on view: UITextView, isScrollMode: Bool) {
            // The scroll reader owns the vertical pan gesture. Horizontal
            // swipe recognizers must be disabled there or UIKit can cancel the
            // pan before the user reaches the end of a long chapter.
            nextSwipe?.isEnabled = !isScrollMode && !isSelectingText
            previousSwipe?.isEnabled = !isScrollMode && !isSelectingText
            view.panGestureRecognizer.isEnabled = isScrollMode && !isSelectingText
            view.alwaysBounceVertical = isScrollMode
            view.isPagingEnabled = false
            view.showsVerticalScrollIndicator = false
        }

        func updateLoadingFooter(in view: UITextView, visible: Bool) {
            if parent.pageAnimation != 3 {
                loadingFooter?.removeFromSuperview()
                loadingFooter = nil
                return
            }
            if !visible {
                loadingFooter?.removeFromSuperview()
                loadingFooter = nil
                view.contentInset.bottom = 0
                didRequestLoadingCancellation = false
                return
            }
            let footer: UIView
            if let loadingFooter {
                footer = loadingFooter
            } else {
                let container = UIView()
                container.isUserInteractionEnabled = false
                let indicator = UIActivityIndicatorView(style: .medium)
                indicator.color = parent.foregroundColor.withAlphaComponent(0.65)
                indicator.startAnimating()
                let label = UILabel()
                label.text = "正在加载下一章…"
                label.textColor = parent.foregroundColor.withAlphaComponent(0.65)
                label.font = .systemFont(ofSize: 13)
                let stack = UIStackView(arrangedSubviews: [indicator, label])
                stack.axis = .horizontal
                stack.spacing = 8
                stack.alignment = .center
                stack.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(stack)
                NSLayoutConstraint.activate([
                    stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
                    stack.centerYAnchor.constraint(equalTo: container.centerYAnchor)
                ])
                view.addSubview(container)
                loadingFooter = container
                footer = container
            }
            view.contentInset.bottom = 64
            footer.frame = CGRect(x: 0, y: view.contentSize.height, width: view.bounds.width, height: 52)
        }

        func shouldDeferRender(in view: UITextView) -> Bool {
            parent.pageAnimation == 3 && (isUserDragging || view.isDragging || view.isDecelerating)
        }

        func holdDisplayedPage() {
            layoutGeneration &+= 1
            isAutoReadPaused = true
            displayLink?.isPaused = true
        }

        func invalidate() {
            layoutGeneration &+= 1
            resetAutoPage()
            displayLink?.invalidate()
            displayLink = nil
        }

        func updateAutoRead(isRunning: Bool, isPaused: Bool, secondsPerScreen: Double) {
            let wasRunning = isAutoReading
            let wasPaused = isAutoReadPaused
            self.isAutoReading = isRunning
            isAutoReadPaused = isPaused
            self.secondsPerScreen = max(1, secondsPerScreen)
            if wasRunning && !isRunning {
                resetAutoPage()
            } else if !wasRunning && isRunning {
                didReachEnd = false
                lastTimestamp = 0
                eInkPageInterval = self.secondsPerScreen
            } else if isPaused || wasPaused != isPaused {
                lastTimestamp = 0
            }
            displayLink?.isPaused = !(isRunning && !isPaused)
        }

        func resetAutoReadForPageChange() {
            didReachEnd = false
            didReachStart = false
            lastReportedPage = nil
            didEnterPrevious = false
            didEnterContinuation = false
            pendingPreviousPosition = nil
            pendingContinuationPosition = nil
            resetAutoPage()
        }

        func scroll(to characterPosition: Int, in view: UITextView) {
            guard !view.text.isEmpty else { return }
            layoutGeneration &+= 1
            if !isScrollMode {
                // Another layout pass may already be reading the visible page when
                // this update returns. Apply the chapter position before that pass,
                // and keep it locked across UIKit's deferred text layout settle.
                pendingPagePosition = characterPosition
                settlingPagePosition = characterPosition
                restorePendingPage(in: view)
                return
            }
            settlingPagePosition = nil
            let generation = layoutGeneration
            let prefix = characterPosition == 0 ? currentSectionStart : renderedPrefixLength
            let location = ReaderPositionResolver.renderedLocation(
                position: characterPosition,
                prefixLength: prefix,
                renderedLength: view.text.utf16.count
            )
            DispatchQueue.main.async { [weak self] in
                guard let self, self.layoutGeneration == generation else { return }
                view.layoutManager.ensureLayout(for: view.textContainer)
                let glyph = view.layoutManager.glyphIndexForCharacter(at: location)
                var point = view.layoutManager.boundingRect(
                    forGlyphRange: NSRange(location: glyph, length: 1),
                    in: view.textContainer
                ).origin
                point.y += view.textContainerInset.top
                let limits = self.scrollLimits(for: view)
                let target = min(
                    max(point.y - view.adjustedContentInset.top, limits.minimum),
                    limits.maximum
                )
                view.setContentOffset(CGPoint(x: 0, y: target), animated: false)
            }
        }

        private func targetPage(for position: Int, in view: UITextView, pages: [ReaderTextPage]) -> ReaderTextPage? {
            guard let first = pages.first, let last = pages.last else { return nil }
            let location = ReaderPositionResolver.renderedLocation(
                position: position, prefixLength: renderedPrefixLength, renderedLength: view.textStorage.length
            )
            // Chapter start includes the heading, even when it fills a page of its own.
            return position == 0 ? first : pages.first { NSLocationInRange(location, $0.characterRange) } ?? last
        }

        func restorePendingPage(in view: UITextView) {
            guard let position = pendingPagePosition, !isApplyingContent,
                  view.bounds.width > 0, view.bounds.height > 0 else { return }
            isApplyingContent = true
            defer {
                isApplyingContent = false
                if pendingPagePosition == nil { scrollViewDidScroll(view) }
            }
            let pages = pages(in: view)
            guard let page = targetPage(for: position, in: view, pages: pages) else { return }
            lastViewportSize = view.bounds.size
            view.setContentOffset(CGPoint(x: 0, y: page.offset), animated: false)
            pendingPagePosition = nil
        }

        func reapplySettlingPageIfNeeded(in view: UITextView, clearAfter: Bool = false) {
            guard !isScrollMode, let position = settlingPagePosition, pendingPagePosition == nil,
                  !isApplyingContent, view.bounds.width > 0, view.bounds.height > 0 else { return }
            if clearAfter { settlingPagePosition = nil }
            let pages = pages(in: view)
            guard let page = targetPage(for: position, in: view, pages: pages) else { return }
            guard abs(view.contentOffset.y - page.offset) > 0.5 else { return }
            DiagnosticLog.shared.record(
                category: "翻页",
                message: "章节重排偏移修正：\(Int(view.contentOffset.y.rounded())) -> \(Int(page.offset.rounded()))（position=\(position), pages=\(pages.count)）"
            )
            isApplyingContent = true
            view.setContentOffset(CGPoint(x: 0, y: page.offset), animated: false)
            isApplyingContent = false
        }

        private func readingViewportHeight(for view: UITextView) -> CGFloat {
            if !isScrollMode {
                return max(view.bounds.height - view.textContainerInset.top - view.textContainerInset.bottom, 1)
            }
            return max(
                view.bounds.height
                    - view.adjustedContentInset.top
                    - view.adjustedContentInset.bottom
                    - view.textContainerInset.top
                    - view.textContainerInset.bottom,
                1
            )
        }

        private func scrollLimits(for view: UITextView) -> (minimum: CGFloat, maximum: CGFloat) {
            if !isScrollMode {
                return (0, pages(in: view).last?.offset ?? 0)
            }
            let minimum = -view.adjustedContentInset.top
            let maximum = max(
                view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom,
                minimum
            )
            return (minimum, maximum)
        }

        private func pageMetrics(for view: UITextView) -> (current: Int, total: Int) {
            if !isScrollMode {
                let pages = pages(in: view)
                return (pageIndex(in: view, pages: pages) + 1, max(pages.count, 1))
            }
            let pageHeight = readingViewportHeight(for: view)
            if isScrollMode, currentBodyEnd > currentSectionStart {
                view.layoutManager.ensureLayout(for: view.textContainer)
                let glyphCount = view.layoutManager.numberOfGlyphs
                if glyphCount > 0 {
                    let first = min(view.layoutManager.glyphIndexForCharacter(at: currentSectionStart), glyphCount - 1)
                    let last = min(view.layoutManager.glyphIndexForCharacter(at: currentBodyEnd - 1), glyphCount - 1)
                    let start = view.layoutManager.boundingRect(
                        forGlyphRange: NSRange(location: first, length: 1), in: view.textContainer
                    ).minY + view.textContainerInset.top - view.adjustedContentInset.top
                    let end = view.layoutManager.boundingRect(
                        forGlyphRange: NSRange(location: last, length: 1), in: view.textContainer
                    ).maxY + view.textContainerInset.top - view.adjustedContentInset.top
                    let total = max(Int(ceil((end - start) / pageHeight)), 1)
                    let position = max(view.contentOffset.y - start, 0)
                    return (min(Int(floor(position / pageHeight)) + 1, total), total)
                }
            }
            let limits = scrollLimits(for: view)
            let scrollRange = max(limits.maximum - limits.minimum, 0)
            let total = max(Int(ceil(scrollRange / pageHeight)) + 1, 1)
            guard total > 1 else { return (1, 1) }
            let position = min(max(view.contentOffset.y - limits.minimum, 0), scrollRange)
            let current = position >= scrollRange - 0.5
                ? total
                : min(Int(floor(position / pageHeight)) + 1, total)
            return (current, total)
        }

        private func pages(in view: UITextView) -> [ReaderTextPage] {
            let key = "\(styleKey)|\(view.bounds.size)|\(view.textContainerInset)|\(view.textContainer.size.width)"
            if paginationKey != key || cachedPages.isEmpty {
                cachedPages = ReaderTextPage.layout(in: view, height: readingViewportHeight(for: view))
                paginationKey = key
            }
            // The last page also starts at a complete line, even when it
            // contains less than a screen of text. Keep this after relayouts.
            let measuredHeight = view.layoutManager.usedRect(for: view.textContainer).maxY
                + view.textContainerInset.top + view.textContainerInset.bottom
            let effectiveContentHeight = max(view.contentSize.height, measuredHeight)
            let bottom = max(0, (cachedPages.last?.offset ?? 0) + view.bounds.height - effectiveContentHeight)
            if abs(view.contentInset.bottom - bottom) > 0.01 { view.contentInset.bottom = bottom }
            return cachedPages
        }

        private func pageIndex(in view: UITextView, pages: [ReaderTextPage]) -> Int {
            pages.lastIndex { $0.offset <= view.contentOffset.y + 0.5 } ?? 0
        }

        private func nextPageOffset(in view: UITextView, direction: Int = 1) -> CGFloat {
            let pages = pages(in: view)
            guard !pages.isEmpty else { return 0 }
            return pages[min(max(pageIndex(in: view, pages: pages) + direction, 0), pages.count - 1)].offset
        }

        private func updatePageMask(in view: UITextView) {
            guard !isScrollMode else {
                view.layer.mask = nil
                return
            }
            let pages = pages(in: view)
            guard !pages.isEmpty else { return }
            let page = pages[pageIndex(in: view, pages: pages)]
            // UITextView lays out one continuous document. Hide neighboring
            // lines in the per-page margins instead of showing partial lines.
            let rect = CGRect(x: view.bounds.minX, y: view.bounds.minY + view.textContainerInset.top,
                              width: view.bounds.width, height: min(page.height, readingViewportHeight(for: view)))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pageMask.path = UIBezierPath(rect: rect).cgPath
            view.layer.mask = pageMask
            CATransaction.commit()
        }

        private func renderedCharacter(at offset: CGPoint, in view: UITextView) -> Int {
            guard !view.text.isEmpty else { return 0 }
            if !isScrollMode {
                let pages = pages(in: view)
                return pages.isEmpty ? 0 : pages[pageIndex(in: view, pages: pages)].characterRange.location
            }
            let point = CGPoint(
                x: view.textContainerInset.left + 1,
                y: offset.y + view.textContainerInset.top + 1
            )
            let glyphCount = view.layoutManager.numberOfGlyphs
            guard glyphCount > 0 else { return 0 }
            let glyph = min(view.layoutManager.glyphIndex(for: point, in: view.textContainer), glyphCount - 1)
            let character = view.layoutManager.characterIndexForGlyph(at: glyph)
            return min(max(character, 0), view.text.utf16.count)
        }

        func contentCharacter(at offset: CGPoint, in view: UITextView) -> Int {
            let character = renderedCharacter(at: offset, in: view)
            return min(max(character - renderedPrefixLength, 0), parent.text.utf16.count)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if isSelectingText, !isScrollMode, let lockedY = selectionLockedOffsetY,
               abs(scrollView.contentOffset.y - lockedY) > 0.5 {
                scrollView.setContentOffset(CGPoint(x: 0, y: lockedY), animated: false)
                return
            }
            guard !parent.holdsDisplayedPage, !isRenderingAutoPage, !isApplyingContent, pendingPagePosition == nil else { return }
            guard let view = scrollView as? UITextView, !view.text.isEmpty else { return }
            if parent.isLoadingNextChapter, !didRequestLoadingCancellation {
                let textBottom = max(
                    view.contentSize.height - view.bounds.height
                        + view.adjustedContentInset.bottom - view.contentInset.bottom,
                    -view.adjustedContentInset.top
                )
                if view.contentOffset.y < textBottom - 44 {
                    didRequestLoadingCancellation = true
                    DispatchQueue.main.async { [weak self] in self?.parent.onCancelNextLoading() }
                }
            }
            if isUserDragging {
                let delta = scrollView.contentOffset.y - lastDragOffsetY
                if abs(delta) > 0.5 { dragDirection = delta > 0 ? 1 : -1 }
                lastDragOffsetY = scrollView.contentOffset.y
            }
            let metrics = pageMetrics(for: view)
            reportPage(in: view)
            if let lastReportedPage, lastReportedPage != metrics.current {
                self.lastReportedPage = metrics.current
                let generation = layoutGeneration
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.layoutGeneration == generation else { return }
                    self.parent.onPageChanged()
                }
            } else if lastReportedPage == nil {
                lastReportedPage = metrics.current
            }
            let contentCharacter = contentCharacter(at: scrollView.contentOffset, in: view)
            let renderedCharacter = renderedCharacter(at: scrollView.contentOffset, in: view)
            if let previousBodyStart,
               let previousBodyEnd,
               renderedCharacter < currentSectionStart {
                pendingContinuationPosition = nil
                let position = min(max(renderedCharacter - previousBodyStart, 0), max(previousBodyEnd - previousBodyStart - 1, 0))
                if isUserDragging || view.isDecelerating {
                    pendingPreviousPosition = position
                    return
                }
                guard !didEnterPrevious else { return }
                didEnterPrevious = true
                let generation = layoutGeneration
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.layoutGeneration == generation else { return }
                    self.parent.onEnteredPrevious(position)
                }
                return
            }
            if let continuationSectionStart,
               let continuationBodyStart,
               renderedCharacter >= continuationSectionStart {
                pendingPreviousPosition = nil
                let position = max(renderedCharacter - continuationBodyStart, 0)
                if isUserDragging || view.isDecelerating {
                    pendingContinuationPosition = position
                    return
                }
                guard !didEnterContinuation else { return }
                didEnterContinuation = true
                let generation = layoutGeneration
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.layoutGeneration == generation else { return }
                    self.parent.onEnteredContinuation(position)
                }
                return
            }
            pendingPreviousPosition = nil
            pendingContinuationPosition = nil
            guard contentCharacter != parent.readerPosition else { return }
            let generation = layoutGeneration
            DispatchQueue.main.async { [weak self] in
                guard let self, self.layoutGeneration == generation else { return }
                self.parent.readerPosition = contentCharacter
            }
        }

        func reportPage(in view: UITextView) {
            guard view.bounds.width > 0, view.bounds.height > 0 else { return }
            updatePageMask(in: view)
            let metrics = pageMetrics(for: view)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-uiPagingDiagnostics") {
                view.accessibilityLabel = "bounds=\(view.bounds.size) frame=\(view.convert(view.bounds, to: nil)) offset=\(view.contentOffset) clip=\(view.clipsToBounds) mask=\(pageMask.path?.boundingBoxOfPath ?? .zero) content=\(view.contentSize) used=\(view.layoutManager.usedRect(for: view.textContainer)) mode=\(parent.pageAnimation) pages=\(metrics.total)"
            }
            #endif
            guard metrics.current != parent.currentPage || metrics.total != parent.totalPages else { return }
            let generation = layoutGeneration
            DispatchQueue.main.async { [weak self] in
                guard let self, self.layoutGeneration == generation else { return }
                self.parent.currentPage = metrics.current
                self.parent.totalPages = metrics.total
            }
        }

        func reportPageRanges(in view: UITextView) {
            guard view.bounds.width > 0, view.bounds.height > 0 else { return }
            if parent.pageAnimation == 3 {
                let ranges = parent.text.isEmpty
                    ? []
                    : [NSRange(location: 0, length: parent.text.utf16.count)]
                guard ranges != parent.pageRanges else { return }
                DispatchQueue.main.async { [weak self] in self?.parent.pageRanges = ranges }
                return
            }
            guard !view.text.isEmpty else { return }
            var ranges: [NSRange] = []
            for page in pages(in: view) {
                let characterRange = page.characterRange
                let start = max(characterRange.location - renderedPrefixLength, 0)
                let end = min(
                    characterRange.location + characterRange.length - renderedPrefixLength,
                    parent.text.utf16.count
                )
                ranges.append(NSRange(location: start, length: max(end - start, 0)))
            }
            if ranges.isEmpty {
                guard pageRangeRetryCount < 10 else { return }
                pageRangeRetryCount += 1
                let generation = layoutGeneration
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    guard let self, self.layoutGeneration == generation else { return }
                    self.reportPageRanges(in: view)
                }
                return
            }
            pageRangeRetryCount = 0
            guard ranges != parent.pageRanges else { return }
            let generation = layoutGeneration
            DispatchQueue.main.async { [weak self] in
                guard let self, self.layoutGeneration == generation else { return }
                self.parent.pageRanges = ranges
            }
        }

        func resetPageRangeRetry() {
            pageRangeRetryCount = 0
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            settlingPagePosition = nil
            isUserDragging = true
            lastDragOffsetY = scrollView.contentOffset.y
            dragDirection = 0
            didReachEnd = false
            didReachStart = false
        }
        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if parent.pageAnimation == 3, let view = scrollView as? UITextView {
                triggerChapterBoundaryIfNeeded(in: view)
            }
            if !decelerate {
                isUserDragging = false
                flushPendingChapterTransition()
                requestDeferredRenderIfNeeded()
            }
        }
        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            if parent.pageAnimation == 3, let view = scrollView as? UITextView {
                triggerChapterBoundaryIfNeeded(in: view)
            }
            isUserDragging = false
            flushPendingChapterTransition()
            requestDeferredRenderIfNeeded()
        }

        private func requestDeferredRenderIfNeeded() {
            guard needsDeferredRender else { return }
            needsDeferredRender = false
            DispatchQueue.main.async { [weak self] in self?.parent.onDeferredRender() }
        }

        private func flushPendingChapterTransition() {
            let previous = pendingPreviousPosition
            let continuation = pendingContinuationPosition
            pendingPreviousPosition = nil
            pendingContinuationPosition = nil
            let generation = layoutGeneration
            if let previous, !didEnterPrevious {
                didEnterPrevious = true
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.layoutGeneration == generation else { return }
                    self.parent.onEnteredPrevious(previous)
                }
            } else if let continuation, !didEnterContinuation {
                didEnterContinuation = true
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.layoutGeneration == generation else { return }
                    self.parent.onEnteredContinuation(continuation)
                }
            }
        }

        private func triggerChapterBoundaryIfNeeded(in view: UITextView) {
            let (minimum, maximum) = scrollLimits(for: view)
            let atEnd = view.contentOffset.y >= maximum - 0.5
            let atStart = view.contentOffset.y <= minimum + 0.5
            if atEnd, dragDirection > 0, continuationSectionStart == nil, !didReachEnd {
                didReachEnd = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                parent.onReachedEnd(contentCharacter(at: view.contentOffset, in: view))
            } else if atStart, dragDirection < 0, previousBodyStart == nil, !didReachStart {
                didReachStart = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                parent.onReachedStart(contentCharacter(at: view.contentOffset, in: view))
            }
        }

        @objc private func tapped(_ gesture: UITapGestureRecognizer) {
            guard let view = textView, gesture.state == .ended else { return }
            let point = gesture.location(in: view)
            if isSelectingText {
                if !isPointInsideSelection(point, in: view) {
                    exitSelectionMode(in: view)
                }
                return
            }
            if let descriptor = interactiveImage(at: point, in: view),
               let onTapImage = parent.onTapInteractiveImage {
                onTapImage(descriptor)
                return
            }
            // UIScrollView changes its bounds origin as content scrolls, and
            // gesture locations use that content coordinate space. Convert
            // back to viewport coordinates before dividing the visible screen
            // into the 3×3 tap grid.
            let viewportX = point.x - view.bounds.minX
            let viewportY = point.y - view.bounds.minY
            let column = min(max(Int(viewportX / max(view.bounds.width / 3, 1)), 0), 2)
            let row = min(max(Int(viewportY / max(view.bounds.height / 3, 1)), 0), 2)
            let index = row * 3 + column
            let action = index == 4
                ? 0
                : (parent.clickActions.indices.contains(index) ? parent.clickActions[index] : 0)

            if parent.pageAnimation == 3, action == 1 || action == 2 {
                return
            }
            switch action {
            case 1: turnPage(1)
            case 2: turnPage(-1)
            case -1: break
            default: parent.onTapAction(action)
            }
        }

        private func interactiveImage(at point: CGPoint, in view: UITextView) -> ChapterImageDescriptor? {
            let manager = view.layoutManager
            guard manager.numberOfGlyphs > 0 else { return nil }
            let containerPoint = CGPoint(
                x: point.x - view.textContainerInset.left,
                y: point.y - view.textContainerInset.top
            )
            var fraction: CGFloat = 0
            let glyphIndex = manager.glyphIndex(
                for: containerPoint,
                in: view.textContainer,
                fractionOfDistanceThroughGlyph: &fraction
            )
            guard glyphIndex < manager.numberOfGlyphs else { return nil }
            let charIndex = manager.characterIndexForGlyph(at: glyphIndex)
            guard charIndex < view.textStorage.length,
                  let descriptor = view.textStorage.attribute(.legadoInteractiveImage, at: charIndex, effectiveRange: nil) as? ChapterImageDescriptor,
                  descriptor.clickJS != nil else {
                return nil
            }
            // In paged mode, ignore glyphs belonging to off-page content hidden by pageMask.
            if !isScrollMode {
                let allPages = pages(in: view)
                if !allPages.isEmpty {
                    let current = allPages[pageIndex(in: view, pages: allPages)]
                    guard NSLocationInRange(charIndex, current.characterRange) else { return nil }
                }
            }
            let hitRect: CGRect
            let isCompactInline: Bool
            if let attachment = view.textStorage.attribute(.attachment, at: charIndex, effectiveRange: nil) as? NSTextAttachment {
                let lineRect = manager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
                let glyphLocation = manager.location(forGlyphAt: glyphIndex)
                let size = attachment.bounds.size
                let originX = lineRect.minX + glyphLocation.x
                let originY = lineRect.minY + max(0, (lineRect.height - size.height) / 2)
                hitRect = CGRect(x: originX, y: originY, width: size.width, height: size.height)
                isCompactInline = size.width < 72 && size.height < 48
            } else {
                hitRect = manager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: view.textContainer)
                isCompactInline = false
            }
            let expanded = isCompactInline ? hitRect.insetBy(dx: -12, dy: -10) : hitRect.insetBy(dx: -4, dy: -4)
            guard expanded.contains(containerPoint) else { return nil }
            return descriptor
        }

        // MARK: - Long-Press Text Selection & Copy

        @objc private func longPressed(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let view = textView, !parent.holdsDisplayedPage else { return }
            let point = gesture.location(in: view)
            guard let targetRange = selectableRange(at: point, in: view), targetRange.length > 0 else { return }
            enterSelectionMode(range: targetRange, in: view)
        }

        private func selectableRange(at point: CGPoint, in view: UITextView) -> NSRange? {
            let manager = view.layoutManager
            guard manager.numberOfGlyphs > 0, view.textStorage.length > 0 else { return nil }
            let containerPoint = CGPoint(
                x: point.x - view.textContainerInset.left,
                y: point.y - view.textContainerInset.top
            )
            var fraction: CGFloat = 0
            let glyphIndex = manager.glyphIndex(
                for: containerPoint,
                in: view.textContainer,
                fractionOfDistanceThroughGlyph: &fraction
            )
            guard glyphIndex < manager.numberOfGlyphs else { return nil }
            let charIndex = manager.characterIndexForGlyph(at: glyphIndex)
            guard charIndex < view.textStorage.length else { return nil }
            // Do not start text selection on an interactive/inline image attachment itself.
            if view.textStorage.attribute(.attachment, at: charIndex, effectiveRange: nil) != nil {
                return nil
            }
            let pageLimit: NSRange
            if !isScrollMode {
                let allPages = pages(in: view)
                guard !allPages.isEmpty else { return nil }
                let current = allPages[pageIndex(in: view, pages: allPages)]
                guard NSLocationInRange(charIndex, current.characterRange) else { return nil }
                pageLimit = current.characterRange
            } else {
                pageLimit = NSRange(location: 0, length: view.textStorage.length)
            }
            let nsString = view.textStorage.string as NSString
            let paragraphRange = nsString.paragraphRange(for: NSRange(location: charIndex, length: 1))
            let clippedParagraph = NSIntersectionRange(paragraphRange, pageLimit)
            guard clippedParagraph.length > 0 else { return nil }

            // Select the sentence/clause containing the long-pressed character (matching Android Legado's word/sentence select).
            let delimiters = CharacterSet(charactersIn: "。！？；…!?\n\r\u{FFFC}")
            var start = charIndex
            while start > clippedParagraph.location {
                let prev = nsString.character(at: start - 1)
                if let scalar = UnicodeScalar(prev), delimiters.contains(scalar) { break }
                start -= 1
            }
            var end = charIndex + 1
            let maxEnd = NSMaxRange(clippedParagraph)
            while end < maxEnd {
                let ch = nsString.character(at: end)
                if let scalar = UnicodeScalar(ch), delimiters.contains(scalar) {
                    if ch != 0x0A && ch != 0x0D && ch != 0xFFFC { end += 1 }
                    break
                }
                end += 1
            }
            let rawRange = NSRange(location: start, length: max(end - start, 1))
            return trimmedSelectableRange(rawRange, in: nsString)
        }

        private func trimmedSelectableRange(_ range: NSRange, in nsString: NSString) -> NSRange? {
            var start = range.location
            var end = NSMaxRange(range)
            let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FFFC}\u{2009}"))
            while start < end, let scalar = UnicodeScalar(nsString.character(at: start)), trimSet.contains(scalar) {
                start += 1
            }
            while end > start, let scalar = UnicodeScalar(nsString.character(at: end - 1)), trimSet.contains(scalar) {
                end -= 1
            }
            guard end > start else { return nil }
            return NSRange(location: start, length: end - start)
        }

        private func enterSelectionMode(range: NSRange, in view: UITextView) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            isSelectingText = true
            selectionLockedOffsetY = view.contentOffset.y
            updateInteractionMode(on: view, isScrollMode: isScrollMode)
            isUpdatingSelectionProgrammatically = true
            view.isSelectable = true
            view.becomeFirstResponder()
            view.selectedRange = range
            isUpdatingSelectionProgrammatically = false
            showSelectionActionBar(for: range, in: view)
        }

        func exitSelectionMode(in view: UITextView) {
            guard isSelectingText || selectionActionBar != nil else { return }
            isSelectingText = false
            selectionLockedOffsetY = nil
            selectionActionBar?.removeFromSuperview()
            selectionActionBar = nil
            isUpdatingSelectionProgrammatically = true
            view.selectedRange = NSRange(location: 0, length: 0)
            view.resignFirstResponder()
            view.isSelectable = false
            isUpdatingSelectionProgrammatically = false
            updateInteractionMode(on: view, isScrollMode: isScrollMode)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard isSelectingText, !isUpdatingSelectionProgrammatically else { return }
            let range = textView.selectedRange
            if range.length == 0 {
                exitSelectionMode(in: textView)
                return
            }
            showSelectionActionBar(for: range, in: textView)
        }

        private func isPointInsideSelection(_ point: CGPoint, in view: UITextView) -> Bool {
            guard let textRange = view.selectedTextRange else { return false }
            let rects = view.selectionRects(for: textRange)
            return rects.contains { $0.rect.insetBy(dx: -16, dy: -16).contains(point) }
        }

        private func showSelectionActionBar(for range: NSRange, in view: UITextView) {
            let bar: UIView
            if let existing = selectionActionBar {
                bar = existing
            } else {
                let container = UIView()
                container.layer.cornerRadius = 20
                container.layer.shadowColor = UIColor.black.cgColor
                container.layer.shadowOpacity = 0.22
                container.layer.shadowRadius = 10
                container.layer.shadowOffset = CGSize(width: 0, height: 4)

                let stack = UIStackView()
                stack.axis = .horizontal
                stack.spacing = 4
                stack.alignment = .center
                stack.layoutMargins = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
                stack.isLayoutMarginsRelativeArrangement = true
                stack.translatesAutoresizingMaskIntoConstraints = false

                let copyBtn = makeSelectionActionButton(title: "复制", action: #selector(copySelectedTextAction), id: "reader.selection.copy")
                let purifyBtn = makeSelectionActionButton(title: "净化", action: #selector(purifySelectedTextAction), id: "reader.selection.purify")
                let paraBtn = makeSelectionActionButton(title: "复制本段", action: #selector(copyParagraphTextAction), id: "reader.selection.copyParagraph")
                let cancelBtn = makeSelectionActionButton(title: "取消", action: #selector(cancelSelectionAction), id: "reader.selection.cancel")
                stack.addArrangedSubview(copyBtn)
                stack.addArrangedSubview(makeSelectionDivider())
                stack.addArrangedSubview(purifyBtn)
                stack.addArrangedSubview(makeSelectionDivider())
                stack.addArrangedSubview(paraBtn)
                stack.addArrangedSubview(makeSelectionDivider())
                stack.addArrangedSubview(cancelBtn)

                container.addSubview(stack)
                NSLayoutConstraint.activate([
                    stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                    stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                    stack.topAnchor.constraint(equalTo: container.topAnchor),
                    stack.bottomAnchor.constraint(equalTo: container.bottomAnchor)
                ])
                view.addSubview(container)
                selectionActionBar = container
                bar = container
            }

            let isDarkBackground: Bool = {
                var white: CGFloat = 1
                parent.backgroundColor.getWhite(&white, alpha: nil)
                return white < 0.4
            }()
            bar.backgroundColor = isDarkBackground
                ? UIColor(white: 0.22, alpha: 0.96)
                : UIColor(white: 0.14, alpha: 0.94)

            let barSize = bar.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            let maxAllowedWidth = max(view.bounds.width - 24, 220)
            let barWidth = min(max(barSize.width, 220), maxAllowedWidth)
            let barHeight = max(barSize.height, 40)

            let selectionRect: CGRect
            if let startPos = view.position(from: view.beginningOfDocument, offset: range.location),
               let endPos = view.position(from: startPos, offset: range.length),
               let textRange = view.textRange(from: startPos, to: endPos) {
                let rects = view.selectionRects(for: textRange).map(\.rect).filter { $0.width > 0 || $0.height > 0 }
                selectionRect = rects.reduce(CGRect.null) { $0.union($1) }
            } else {
                selectionRect = .null
            }

            let minVisibleY = view.bounds.minY + view.textContainerInset.top + 6
            let maxVisibleY: CGFloat
            if !isScrollMode {
                let allPages = pages(in: view)
                let pageH = allPages.isEmpty ? readingViewportHeight(for: view) : min(allPages[pageIndex(in: view, pages: allPages)].height, readingViewportHeight(for: view))
                maxVisibleY = view.bounds.minY + view.textContainerInset.top + pageH - barHeight - 6
            } else {
                maxVisibleY = view.bounds.maxY - barHeight - 12
            }

            let targetX: CGFloat
            let targetY: CGFloat
            if !selectionRect.isNull {
                targetX = min(max(selectionRect.midX - barWidth / 2, 12), max(12, view.bounds.width - barWidth - 12))
                let aboveY = selectionRect.minY - barHeight - 12
                let belowY = selectionRect.maxY + 12
                if aboveY >= minVisibleY {
                    targetY = min(aboveY, max(minVisibleY, maxVisibleY))
                } else if belowY <= maxVisibleY {
                    targetY = max(belowY, minVisibleY)
                } else {
                    targetY = minVisibleY
                }
            } else {
                targetX = (view.bounds.width - barWidth) / 2
                targetY = minVisibleY
            }
            bar.frame = CGRect(x: targetX, y: targetY, width: barWidth, height: barHeight)
            view.bringSubviewToFront(bar)
        }

        private func makeSelectionActionButton(title: String, action: Selector, id: String? = nil) -> UIButton {
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal)
            button.setTitleColor(.white, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
            button.contentEdgeInsets = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
            button.accessibilityIdentifier = id
            button.addTarget(self, action: action, for: .touchUpInside)
            return button
        }

        private func makeSelectionDivider() -> UIView {
            let divider = UIView()
            divider.backgroundColor = UIColor.white.withAlphaComponent(0.24)
            divider.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                divider.widthAnchor.constraint(equalToConstant: 0.5),
                divider.heightAnchor.constraint(equalToConstant: 16)
            ])
            return divider
        }

        @objc private func copySelectedTextAction() {
            guard let view = textView else { return }
            let range = view.selectedRange
            guard range.length > 0, NSMaxRange(range) <= view.textStorage.length else {
                exitSelectionMode(in: view)
                return
            }
            let raw = (view.textStorage.string as NSString).substring(with: range)
            let cleaned = ReaderLayoutTextView.cleanCopiedText(raw)
            if !cleaned.isEmpty {
                UIPasteboard.general.string = cleaned
                parent.onCopyText?(cleaned)
            }
            exitSelectionMode(in: view)
        }

        @objc private func purifySelectedTextAction() {
            guard let view = textView else { return }
            let range = view.selectedRange
            guard range.length > 0, NSMaxRange(range) <= view.textStorage.length else {
                exitSelectionMode(in: view)
                return
            }
            let raw = (view.textStorage.string as NSString).substring(with: range)
            let cleaned = ReaderLayoutTextView.cleanCopiedText(raw)
            let isTitle = range.location >= currentSectionStart
                && NSMaxRange(range) <= renderedPrefixLength
                && renderedPrefixLength > currentSectionStart
            exitSelectionMode(in: view)
            if !cleaned.isEmpty {
                parent.onAddReplaceRule?(cleaned, isTitle)
            }
        }

        @objc private func copyParagraphTextAction() {
            guard let view = textView else { return }
            let range = view.selectedRange
            guard range.location < view.textStorage.length else {
                exitSelectionMode(in: view)
                return
            }
            let nsString = view.textStorage.string as NSString
            let paraRange = nsString.paragraphRange(for: NSRange(location: range.location, length: max(range.length, 1)))
            let raw = nsString.substring(with: paraRange)
            let cleaned = ReaderLayoutTextView.cleanCopiedText(raw)
            if !cleaned.isEmpty {
                UIPasteboard.general.string = cleaned
                parent.onCopyText?(cleaned)
            }
            exitSelectionMode(in: view)
        }

        @objc private func cancelSelectionAction() {
            guard let view = textView else { return }
            exitSelectionMode(in: view)
        }

        @objc private func swiped(_ gesture: UISwipeGestureRecognizer) {
            turnPage(gesture.direction == .left ? 1 : -1)
        }

        func turnPage(_ direction: Int) {
            guard !isTurningPage, let view = textView else { return }
            settlingPagePosition = nil
            if isAutoReading { resetAutoReadForPageChange() }
            let (minimum, maximum) = scrollLimits(for: view)
            let allPages = isScrollMode ? [] : pages(in: view)
            let currentIdx = isScrollMode ? 0 : pageIndex(in: view, pages: allPages)
            let target = nextPageOffset(in: view, direction: direction)
            if direction < 0, ((!isScrollMode && (allPages.isEmpty || currentIdx <= 0)) || view.contentOffset.y <= minimum + 0.5) {
                parent.onReachedStart(contentCharacter(at: view.contentOffset, in: view))
                return
            }
            if direction > 0, ((!isScrollMode && (allPages.isEmpty || currentIdx >= allPages.count - 1)) || view.contentOffset.y >= maximum - 0.5) {
                parent.onReachedEnd(contentCharacter(at: view.contentOffset, in: view))
                return
            }
            isTurningPage = true
            let completion: (Bool) -> Void = { [weak self] _ in self?.isTurningPage = false }
            switch parent.isEInkMode ? 4 : parent.pageAnimation {
            case 4:
                view.setContentOffset(CGPoint(x: 0, y: target), animated: false)
                isTurningPage = false
            case 0:
                let transition = CATransition()
                transition.duration = 0.3
                transition.type = direction > 0 ? .reveal : .moveIn
                transition.subtype = direction > 0 ? .fromRight : .fromLeft
                view.layer.add(transition, forKey: "reader-cover")
                view.setContentOffset(CGPoint(x: 0, y: target), animated: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.31) { [weak self] in self?.isTurningPage = false }
            case 1:
                let transition = CATransition()
                transition.duration = 0.3
                transition.type = .push
                transition.subtype = direction > 0 ? .fromRight : .fromLeft
                view.layer.add(transition, forKey: "reader-slide")
                view.setContentOffset(CGPoint(x: 0, y: target), animated: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.31) { [weak self] in self?.isTurningPage = false }
            case 2:
                UIView.transition(
                    with: view,
                    duration: 0.38,
                    options: direction > 0 ? .transitionCurlUp : .transitionCurlDown,
                    animations: { view.setContentOffset(CGPoint(x: 0, y: target), animated: false) },
                    completion: completion
                )
            default:
                view.setContentOffset(CGPoint(x: 0, y: target), animated: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in self?.isTurningPage = false }
            }
        }

        private func resetAutoPage() {
            autoPageProgress = 0
            eInkElapsed = 0
            eInkPageInterval = secondsPerScreen
            autoPageTarget = nil
            autoPageOverlay?.removeFromSuperview()
            autoPageOverlay = nil
            lastTimestamp = 0
        }

        private func prepareAutoPage(in view: UITextView) -> Bool {
            let maximum = scrollLimits(for: view).maximum
            guard view.contentOffset.y < maximum - 0.5 else { return false }
            let target = nextPageOffset(in: view)
            let originalOffset = view.contentOffset
            isRenderingAutoPage = true
            view.setContentOffset(CGPoint(x: 0, y: target), animated: false)
            view.layoutIfNeeded()
            updatePageMask(in: view)
            let renderer = UIGraphicsImageRenderer(bounds: view.bounds)
            let image = renderer.image { context in view.layer.render(in: context.cgContext) }
            view.setContentOffset(originalOffset, animated: false)
            updatePageMask(in: view)
            isRenderingAutoPage = false

            let overlay = UIImageView(image: image)
            overlay.isUserInteractionEnabled = false
            overlay.contentMode = .top
            overlay.clipsToBounds = true
            overlay.layer.borderColor = view.tintColor.cgColor
            overlay.layer.borderWidth = 0
            overlay.frame = CGRect(x: 0, y: originalOffset.y, width: view.bounds.width, height: 0)
            view.addSubview(overlay)
            autoPageOverlay = overlay
            autoPageTarget = target
            return true
        }

        private func advancePagedAutoRead(in view: UITextView, elapsed: CFTimeInterval) {
            if autoPageOverlay == nil, !prepareAutoPage(in: view) {
                guard !didReachEnd else { return }
                didReachEnd = true
                parent.onReachedEnd(contentCharacter(at: view.contentOffset, in: view))
                return
            }
            didReachEnd = false
            let pageHeight = readingViewportHeight(for: view)
            autoPageProgress += pageHeight / CGFloat(secondsPerScreen) * CGFloat(elapsed)
            let revealedHeight = min(autoPageProgress, pageHeight)
            if let overlay = autoPageOverlay {
                overlay.frame = CGRect(
                    x: 0,
                    y: view.contentOffset.y,
                    width: view.bounds.width,
                    height: revealedHeight
                )
                overlay.layer.borderWidth = revealedHeight > 0 ? 0.5 : 0
            }
            guard autoPageProgress >= pageHeight, let target = autoPageTarget else { return }
            autoPageOverlay?.removeFromSuperview()
            autoPageOverlay = nil
            autoPageTarget = nil
            autoPageProgress = 0
            settlingPagePosition = nil
            view.setContentOffset(CGPoint(x: 0, y: target), animated: false)
        }

        private func advanceEInkAutoRead(in view: UITextView, elapsed: CFTimeInterval) {
            eInkElapsed += elapsed
            guard eInkElapsed >= eInkPageInterval else { return }
            eInkElapsed = 0
            eInkPageInterval = secondsPerScreen
            let maximum = scrollLimits(for: view).maximum
            guard view.contentOffset.y < maximum - 0.5 else {
                guard !didReachEnd else { return }
                didReachEnd = true
                parent.onReachedEnd(contentCharacter(at: view.contentOffset, in: view))
                return
            }
            didReachEnd = false
            let target = nextPageOffset(in: view)
            settlingPagePosition = nil
            view.setContentOffset(CGPoint(x: 0, y: target), animated: false)
        }

        @objc private func step(_ link: CADisplayLink) {
            guard isAutoReading, !isAutoReadPaused, !isUserDragging, let view = textView else {
                lastTimestamp = link.timestamp
                return
            }
            guard lastTimestamp > 0 else {
                lastTimestamp = link.timestamp
                return
            }
            let elapsed = link.timestamp - lastTimestamp
            lastTimestamp = link.timestamp
            if parent.isEInkMode {
                advanceEInkAutoRead(in: view, elapsed: elapsed)
                return
            }
            if parent.pageAnimation != 3 {
                advancePagedAutoRead(in: view, elapsed: elapsed)
                return
            }
            let maximum = scrollLimits(for: view).maximum
            let next = view.contentOffset.y
                + readingViewportHeight(for: view) / CGFloat(secondsPerScreen) * CGFloat(elapsed)
            if next >= maximum - 0.5 {
                view.setContentOffset(CGPoint(x: 0, y: maximum), animated: false)
                guard !didReachEnd else { return }
                didReachEnd = true
                parent.onReachedEnd(contentCharacter(at: view.contentOffset, in: view))
            } else {
                didReachEnd = false
                view.setContentOffset(CGPoint(x: 0, y: next), animated: false)
            }
        }
    }
}
