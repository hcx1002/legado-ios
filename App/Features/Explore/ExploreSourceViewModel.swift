import Foundation
import SwiftUI
#if SWIFT_PACKAGE
import LegadoCore
#endif

struct ExploreKindSection: Identifiable, Hashable, Sendable {
    let id: String
    let title: String?
    let kinds: [ExploreKind]
}

@MainActor
final class ExploreSourceViewModel: ObservableObject {
    enum State: Equatable { case idle, loading, ready, empty, failed }

    let source: BookSource
    @Published private(set) var kinds: [ExploreKind] = []
    @Published private(set) var kindSections: [ExploreKindSection] = []
    @Published private(set) var interactiveControls: [ExploreKind] = []
    @Published private(set) var emptyNotice: String?
    @Published var controlValues: [String: String] = [:]
    @Published private(set) var controlLabels: [String: String] = [:]
    @Published private(set) var isExecutingControlAction = false
    @Published var controlActionError: String?
    @Published private(set) var selectedKind: ExploreKind?
    @Published private(set) var books: [SearchBook] = []
    @Published private(set) var diagnostics: [RuleDiagnostic] = []
    @Published private(set) var state: State = .idle
    @Published private(set) var isLoadingMore = false
    @Published private(set) var paginationError: String?

    private let service: BookExploreService
    private let demoBooks: [SearchBook]?
    private var page = 1
    private var canLoadMore = false
    private var generation = UUID()
    private var paginationTask: Task<Void, Never>?
    private var textActionTasks: [String: Task<Void, Never>] = [:]
    private var lastControlDefaults: [String: String] = [:]
    private var activeControlActionCount = 0
    private var pendingFilterReload = false

    private var hasDynamicExploreRule: Bool {
        let trimmed = source.exploreUrl?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return trimmed.hasPrefix("@js:") || trimmed.hasPrefix("<js>")
    }

    init(source: BookSource, service: BookExploreService = .init(), demoBooks: [SearchBook]? = nil) {
        self.source = source
        self.service = service
        self.demoBooks = demoBooks
        self.controlValues = Self.loadStoredInfoMap(sourceID: source.bookSourceUrl)
    }

    deinit {
        paginationTask?.cancel()
        textActionTasks.values.forEach { $0.cancel() }
    }

    func load() async {
        guard state == .idle else { return }
        await reload()
    }

    func reload(fromFilterChange: Bool = false) async {
        let resetUtilitySelection = fromFilterChange || activeControlActionCount > 0 || pendingFilterReload
        pendingFilterReload = false
        let requestID = beginRequest()
        let previousSelected = selectedKind
        books = []
        diagnostics = []
        page = 1
        canLoadMore = false
        state = .loading

        let report = await service.kinds(for: source)
        guard generation == requestID else { return }
        guard !Task.isCancelled else { state = .idle; return }
        let fetchedControls = report.kinds.filter(\.isInteractiveControl)
        let hasKindError = report.diagnostics.contains(where: { $0.severity == .error })
        // Keep existing filter controls if a transient error returned an empty
        // explore list so the user can always switch routes/platforms to recover.
        if !fetchedControls.isEmpty || !hasKindError || interactiveControls.isEmpty {
            interactiveControls = fetchedControls
        }
        kindSections = Self.buildKindSections(from: report.kinds)
        kinds = kindSections.flatMap(\.kinds)
        emptyNotice = Self.extractEmptyNotice(from: report.kinds)
        diagnostics = report.diagnostics
        syncControlValues(for: interactiveControls)
        await resolveControlLabels(for: interactiveControls)
        guard generation == requestID else { return }
        let firstDiscoveryKind = kinds.first(where: { !$0.isUtilityAction })
        let fallbackKind: ExploreKind? = if firstDiscoveryKind != nil {
            firstDiscoveryKind
        } else if emptyNotice != nil || !interactiveControls.isEmpty {
            // When the selected platform has no discovery categories (only
            // utility entries like "个人中心" plus a notice such as
            // "当前来源暂发现页未开发"), show the notice instead of hijacking
            // the page into the user's cloud bookshelf.
            nil
        } else {
            kinds.first(where: { !$0.isBrowserAction }) ?? kinds.first
        }
        let targetKind: ExploreKind? = if let previousSelected,
                                          !(resetUtilitySelection && previousSelected.isUtilityAction) {
            kinds.first(where: { $0.id == previousSelected.id && !$0.isBrowserAction })
                ?? kinds.first(where: { $0.title == previousSelected.title && !$0.isBrowserAction })
                ?? fallbackKind
        } else {
            fallbackKind
        }
        guard let targetKind else {
            selectedKind = nil
            state = hasKindError ? .failed : .empty
            return
        }
        if targetKind.isBrowserAction {
            state = .empty
            return
        }
        await select(kind: targetKind)
    }

    func reloadFromJavaScriptRefresh() async {
        await reload(fromFilterChange: activeControlActionCount > 0 || pendingFilterReload)
    }

    func value(for control: ExploreKind) -> String {
        if let existing = controlValues[control.title], !existing.isEmpty {
            return existing
        }
        return defaultValue(for: control)
    }

    func defaultValue(for control: ExploreKind) -> String {
        if let def = control.defaultValue, !def.isEmpty {
            return def
        }
        return control.nonEmptyChars.first ?? ""
    }

    func isModified(control: ExploreKind) -> Bool {
        switch control.normalizedType {
        case "select", "toggle":
            let current = value(for: control).trimmingCharacters(in: .whitespacesAndNewlines)
            let def = defaultValue(for: control).trimmingCharacters(in: .whitespacesAndNewlines)
            return !current.isEmpty && !def.isEmpty && current != def
        case "text":
            return !(controlValues[control.title]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        default:
            return false
        }
    }

    var activeFilterCount: Int {
        interactiveControls.filter { isModified(control: $0) }.count
    }

    func compactChipParts(for control: ExploreKind) -> (label: String?, value: String) {
        let labelText = label(for: control).trimmingCharacters(in: .whitespacesAndNewlines)
        switch control.normalizedType {
        case "select":
            let compact = Self.compactDisplayText(value(for: control))
            if compact.isEmpty
                || Self.genericDefaultValues.contains(compact.lowercased())
                || compact == labelText {
                return (nil, labelText.isEmpty ? compact : labelText)
            }
            if labelText.isEmpty {
                return (nil, compact)
            }
            return (labelText, compact)
        case "toggle":
            let current = Self.compactDisplayText(value(for: control))
            let combined = control.style?.layout_justifySelf == "right"
                ? "\(labelText)\(current)"
                : "\(current)\(labelText)"
            return (nil, combined)
        case "text":
            let current = (controlValues[control.title] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if current.isEmpty { return (nil, labelText) }
            return (labelText.isEmpty ? nil : labelText, current)
        default:
            return (nil, labelText)
        }
    }

    func compactChipTitle(for control: ExploreKind) -> String {
        let parts = compactChipParts(for: control)
        guard let prefix = parts.label, !prefix.isEmpty else {
            return parts.value
        }
        return "\(prefix)：\(parts.value)"
    }

    func filteredKindSections(matching query: String) -> [ExploreKindSection] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return kindSections }
        return kindSections.compactMap { section in
            if let title = section.title, title.localizedCaseInsensitiveContains(trimmed) {
                return section
            }
            let matched = section.kinds.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
            guard !matched.isEmpty else { return nil }
            return ExploreKindSection(id: section.id, title: section.title, kinds: matched)
        }
    }

    func label(for control: ExploreKind) -> String {
        controlLabels[control.id] ?? control.displayTitle
    }

    private static let genericDefaultValues: Set<String> = ["不限", "全部", "默认", "无", "all", "default"]

    static func compactDisplayText(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://"] {
            if text.lowercased().hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count))
                break
            }
        }
        while text.hasSuffix("/") {
            text.removeLast()
        }
        return text
    }

    static func buildKindSections(from rawKinds: [ExploreKind]) -> [ExploreKindSection] {
        var sections: [ExploreKindSection] = []
        var currentTitle: String?
        var currentItems: [ExploreKind] = []
        var seenKindIDs = Set<String>()

        func flush() {
            guard !currentItems.isEmpty else { return }
            let id = "\(sections.count)\u{0}\(currentTitle ?? "")"
            sections.append(ExploreKindSection(id: id, title: currentTitle, kinds: currentItems))
            currentItems = []
        }

        for kind in rawKinds {
            if kind.isInteractiveControl { continue }
            if kind.navigableURL != nil {
                if seenKindIDs.insert(kind.id).inserted {
                    currentItems.append(kind)
                }
            } else {
                let heading = kind.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !heading.isEmpty {
                    flush()
                    currentTitle = heading
                }
            }
        }
        flush()
        return sections
    }

    static func extractEmptyNotice(from rawKinds: [ExploreKind]) -> String? {
        let notices = rawKinds.compactMap { kind -> String? in
            guard !kind.isInteractiveControl, kind.navigableURL == nil else { return nil }
            let text = kind.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text != "--", text != "-" else { return nil }
            return text
        }
        guard !notices.isEmpty else { return nil }
        if let informative = notices.last(where: { !$0.hasPrefix("当前为:") && !$0.hasPrefix("当前为：") }) {
            return informative
        }
        return notices.last
    }

    func updateTextControl(_ control: ExploreKind, text: String) {
        controlValues[control.title] = text
        Self.persistInfoMap(controlValues, sourceID: source.bookSourceUrl)
        guard let action = control.action, !action.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        textActionTasks[control.id]?.cancel()
        textActionTasks[control.id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.runControlAction(control)
        }
    }

    func selectOption(_ option: String, for control: ExploreKind) {
        guard controlValues[control.title] != option else { return }
        controlValues[control.title] = option
        Self.persistInfoMap(controlValues, sourceID: source.bookSourceUrl)
        Task { await runControlAction(control) }
    }

    func toggleControl(_ control: ExploreKind) {
        let options = control.nonEmptyChars
        if !options.isEmpty {
            let current = value(for: control)
            let nextIndex = ((options.firstIndex(of: current) ?? -1) + 1) % options.count
            controlValues[control.title] = options[nextIndex]
            Self.persistInfoMap(controlValues, sourceID: source.bookSourceUrl)
        }
        Task { await runControlAction(control) }
    }

    func tapButtonControl(_ control: ExploreKind) {
        Task { await runControlAction(control) }
    }

    func runControlAction(_ control: ExploreKind) async {
        guard let action = control.action?.trimmingCharacters(in: .whitespacesAndNewlines), !action.isEmpty else {
            return
        }
        activeControlActionCount += 1
        pendingFilterReload = true
        isExecutingControlAction = true
        controlActionError = nil
        let sentInfoMap = controlValues
        defer {
            activeControlActionCount = max(0, activeControlActionCount - 1)
            isExecutingControlAction = activeControlActionCount > 0
        }
        do {
            let updated = try await service.executeControlAction(
                source: source,
                kind: control,
                infoMap: sentInfoMap
            )
            // Merge only keys explicitly mutated by the action script so we
            // don't clobber fresh defaults synchronized by a concurrent
            // `java.refreshExplore()` reload.
            var merged = controlValues
            var changed = false
            for (k, v) in updated where sentInfoMap[k] != v {
                if merged[k] != v {
                    merged[k] = v
                    changed = true
                }
            }
            if changed {
                controlValues = merged
                Self.persistInfoMap(merged, sourceID: source.bookSourceUrl)
            }
        } catch {
            pendingFilterReload = false
            controlActionError = error.localizedDescription
        }
    }

    private func syncControlValues(for controls: [ExploreKind]) {
        var changed = false
        let dynamicExplore = hasDynamicExploreRule
        for control in controls {
            guard control.normalizedType == "select" || control.normalizedType == "toggle" else {
                if controlValues[control.title] == nil, let def = control.defaultValue, !def.isEmpty {
                    controlValues[control.title] = def
                    changed = true
                }
                continue
            }
            let options = control.nonEmptyChars
            let rawDefault = control.defaultValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let existing = controlValues[control.title]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let previousDefault = lastControlDefaults[control.title]
            let isInvalidChoice = !options.isEmpty && !existing.isEmpty && !options.contains(existing)

            if !rawDefault.isEmpty,
               existing.isEmpty || isInvalidChoice || dynamicExplore || previousDefault != rawDefault {
                if controlValues[control.title] != rawDefault {
                    controlValues[control.title] = rawDefault
                    changed = true
                }
            } else if existing.isEmpty || isInvalidChoice {
                if let firstChar = options.first, controlValues[control.title] != firstChar {
                    controlValues[control.title] = firstChar
                    changed = true
                }
            }
            lastControlDefaults[control.title] = rawDefault
        }
        if changed {
            Self.persistInfoMap(controlValues, sourceID: source.bookSourceUrl)
        }
    }

    private func resolveControlLabels(for controls: [ExploreKind]) async {
        for control in controls {
            guard let raw = control.viewName?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                continue
            }
            if raw.count >= 2, raw.first == "'", raw.last == "'" {
                controlLabels[control.id] = String(raw.dropFirst().dropLast())
            } else {
                let evaluated = await service.evaluateControlViewName(source: source, kind: control, infoMap: controlValues)
                controlLabels[control.id] = evaluated
            }
        }
    }

    private static func loadStoredInfoMap(sourceID: String) -> [String: String] {
        let raw = BookSourceRuntimeStore.shared.get(sourceID: sourceID, key: "__exploreInfoMap")
        guard let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return dict.mapValues { $0 is NSNull ? "" : String(describing: $0) }
    }

    private static func persistInfoMap(_ map: [String: String], sourceID: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: map, options: [.sortedKeys]),
              let raw = String(data: data, encoding: .utf8) else {
            return
        }
        BookSourceRuntimeStore.shared.put(sourceID: sourceID, key: "__exploreInfoMap", value: raw)
    }

    func select(kind: ExploreKind) async {
        guard kind.navigableURL != nil else { return }
        var effectiveKind = kind
        if kind.isPureJavaScriptURL {
            isExecutingControlAction = true
            controlActionError = nil
            do {
                let resolvedURL = try await service.executeActionKind(source: source, kind: kind)
                isExecutingControlAction = false
                guard let resolvedURL else {
                    // Pure side-effect JS entry (e.g. `{{java.startBrowser(...)}}` for login/web pages):
                    // keep the current selected kind and book list untouched.
                    return
                }
                effectiveKind.url = resolvedURL
            } catch {
                isExecutingControlAction = false
                controlActionError = error.localizedDescription
                return
            }
        }
        let requestID = beginRequest()
        selectedKind = kind
        books = []
        diagnostics = []
        page = 1
        canLoadMore = false
        state = .loading

        if let demoBooks {
            books = demoBooks
            state = .ready
            canLoadMore = true
            return
        }

        let outcome = await service.explore(source: source, kind: effectiveKind, page: page)
        guard generation == requestID else { return }
        guard !Task.isCancelled else { state = .idle; return }
        diagnostics = outcome.diagnostics
        books = outcome.books
        canLoadMore = !outcome.books.isEmpty
        state = books.isEmpty ? (outcome.diagnostics.isEmpty ? .empty : .failed) : .ready
    }

    func loadNextPageIfNeeded(current book: SearchBook) {
        guard state == .ready, book.id == books.last?.id,
              canLoadMore, !isLoadingMore, paginationError == nil,
              let kind = selectedKind else { return }
        isLoadingMore = true
        let nextPage = page + 1
        let requestID = generation
        paginationTask = Task { [service, source] in
            defer {
                // A cancelled older page must not clear a newer page's state.
                if generation == requestID {
                    isLoadingMore = false
                    paginationTask = nil
                }
            }
            if demoBooks != nil {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled, generation == requestID else { return }
                canLoadMore = false
                return
            }
            let outcome = await service.explore(source: source, kind: kind, page: nextPage)
            guard !Task.isCancelled, generation == requestID else { return }
            diagnostics += outcome.diagnostics
            if let error = outcome.diagnostics.first(where: { $0.severity == .error }) {
                // Keep both the prior results and page number for an explicit
                // retry. A partial or failed page must never be skipped.
                paginationError = error.message
                return
            }
            var knownURLs = Set(books.map(\.bookURL))
            books.append(contentsOf: outcome.books.filter { knownURLs.insert($0.bookURL).inserted })
            page = nextPage
            canLoadMore = !outcome.books.isEmpty
        }
    }

    func retryNextPage() {
        guard paginationError != nil, let last = books.last else { return }
        paginationError = nil
        loadNextPageIfNeeded(current: last)
    }

    private func beginRequest() -> UUID {
        generation = UUID()
        paginationTask?.cancel()
        paginationTask = nil
        isLoadingMore = false
        paginationError = nil
        return generation
    }
}
