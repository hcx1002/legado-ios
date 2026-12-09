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

    func reload() async {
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
        interactiveControls = report.kinds.filter(\.isInteractiveControl)
        kindSections = Self.buildKindSections(from: report.kinds)
        kinds = kindSections.flatMap(\.kinds)
        diagnostics = report.diagnostics
        seedControlDefaults(for: interactiveControls)
        await resolveControlLabels(for: interactiveControls)
        guard generation == requestID else { return }
        let defaultKind = kinds.first(where: { !$0.isBrowserAction }) ?? kinds.first
        let targetKind: ExploreKind? = if let previousSelected {
            kinds.first(where: { $0.id == previousSelected.id && !$0.isBrowserAction })
                ?? kinds.first(where: { $0.title == previousSelected.title && !$0.isBrowserAction })
                ?? defaultKind
        } else {
            defaultKind
        }
        guard let targetKind else {
            selectedKind = nil
            state = diagnostics.contains(where: { $0.severity == .error }) ? .failed : .empty
            return
        }
        if targetKind.isBrowserAction {
            state = .empty
            return
        }
        await select(kind: targetKind)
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

    func compactChipTitle(for control: ExploreKind) -> String {
        let labelText = label(for: control).trimmingCharacters(in: .whitespacesAndNewlines)
        switch control.normalizedType {
        case "select":
            let compact = Self.compactDisplayText(value(for: control))
            if compact.isEmpty
                || Self.genericDefaultValues.contains(compact.lowercased())
                || compact == labelText {
                return labelText.isEmpty ? compact : labelText
            }
            if !labelText.isEmpty && compact.allSatisfy(\.isNumber) {
                return "\(labelText) \(compact)"
            }
            return compact
        case "toggle":
            let current = Self.compactDisplayText(value(for: control))
            return control.style?.layout_justifySelf == "right"
                ? "\(labelText)\(current)"
                : "\(current)\(labelText)"
        case "text":
            let current = (controlValues[control.title] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return current.isEmpty ? labelText : current
        default:
            return labelText
        }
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

        func flush() {
            guard !currentItems.isEmpty else { return }
            let id = "\(sections.count)\u{0}\(currentTitle ?? "")"
            sections.append(ExploreKindSection(id: id, title: currentTitle, kinds: currentItems))
            currentItems = []
        }

        for kind in rawKinds {
            if kind.isInteractiveControl { continue }
            if kind.navigableURL != nil {
                currentItems.append(kind)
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
        isExecutingControlAction = true
        controlActionError = nil
        defer { isExecutingControlAction = false }
        do {
            let updated = try await service.executeControlAction(
                source: source,
                kind: control,
                infoMap: controlValues
            )
            controlValues = updated
            Self.persistInfoMap(updated, sourceID: source.bookSourceUrl)
        } catch {
            controlActionError = error.localizedDescription
        }
    }

    private func seedControlDefaults(for controls: [ExploreKind]) {
        var changed = false
        for control in controls {
            let existing = controlValues[control.title]
            if existing == nil || existing?.isEmpty == true {
                if let def = control.defaultValue, !def.isEmpty {
                    controlValues[control.title] = def
                    changed = true
                } else if let firstChar = control.nonEmptyChars.first,
                          control.normalizedType == "select" || control.normalizedType == "toggle" {
                    controlValues[control.title] = firstChar
                    changed = true
                }
            }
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
