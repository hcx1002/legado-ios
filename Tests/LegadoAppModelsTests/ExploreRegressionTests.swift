import Foundation
import Testing
import LegadoCore
@testable import LegadoAppModels

@MainActor
struct ExploreRegressionTests {
    @Test func failedPageCanBeRetriedWithoutDroppingResultsOrSkippingThePage() async throws {
        let transport = ControlledExploreTransport()
        defer { Task { await transport.cancelAll() } }
        let model = model(transport)
        let initial = Task { await model.load() }
        try await waitUntil { await transport.count == 1 }
        try await transport.succeed(0, name: "first")
        await initial.value
        let first = try #require(model.books.last)

        model.loadNextPageIfNeeded(current: first)
        try await waitUntil { await transport.count == 2 }
        try await transport.fail(1)
        try await waitUntil { !model.isLoadingMore }
        #expect(model.books.map(\.name) == ["first"])
        #expect(model.paginationError != nil)
        #expect(model.state == .ready)

        model.retryNextPage()
        try await waitUntil { await transport.count == 3 }
        try await transport.succeed(2, name: "second")
        try await waitUntil { !model.isLoadingMore }

        #expect(model.books.map(\.name) == ["first", "second"])
        #expect(model.paginationError == nil)
        #expect(await transport.urls() == [
            "https://explore-model.test/a?page=1",
            "https://explore-model.test/a?page=2",
            "https://explore-model.test/a?page=2"
        ])
    }

    @Test func switchingAwayAndBackIgnoresTheEarlierRequestForTheSameKind() async throws {
        let transport = ControlledExploreTransport()
        defer { Task { await transport.cancelAll() } }
        let model = model(transport)
        let firstA = Task { await model.select(kind: kind("a")) }
        try await waitUntil { await transport.count == 1 }
        let middleB = Task { await model.select(kind: kind("b")) }
        try await waitUntil { await transport.count == 2 }
        let latestA = Task { await model.select(kind: kind("a")) }
        try await waitUntil { await transport.count == 3 }

        try await transport.succeed(2, name: "latest-a")
        await latestA.value
        try await transport.succeed(0, name: "obsolete-a")
        await firstA.value
        try await transport.succeed(1, name: "obsolete-b")
        await middleB.value

        #expect(model.selectedKind == kind("a"))
        #expect(model.books.map(\.name) == ["latest-a"])
        #expect(model.state == .ready)
    }

    @Test func cancelledOldPageCannotClearTheNewKindsLoadingState() async throws {
        let transport = ControlledExploreTransport()
        defer { Task { await transport.cancelAll() } }
        let model = model(transport)
        let initialA = Task { await model.select(kind: kind("a")) }
        try await waitUntil { await transport.count == 1 }
        try await transport.succeed(0, name: "a-first")
        await initialA.value
        model.loadNextPageIfNeeded(current: try #require(model.books.last))
        try await waitUntil { await transport.count == 2 }

        let initialB = Task { await model.select(kind: kind("b")) }
        try await waitUntil { await transport.count == 3 }
        #expect(!model.isLoadingMore)
        try await transport.succeed(2, name: "b-first")
        await initialB.value
        model.loadNextPageIfNeeded(current: try #require(model.books.last))
        try await waitUntil { await transport.count == 4 }
        try await transport.succeed(1, name: "a-obsolete-page")
        // Let the cancelled request unwind while B's next page is still held.
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.isLoadingMore)
        #expect(model.books.map(\.name) == ["b-first"])

        try await transport.succeed(3, name: "b-second")
        try await waitUntil { !model.isLoadingMore }
        #expect(model.books.map(\.name) == ["b-first", "b-second"])
    }

    @Test func kindSectionsPreserveLegadoGroupHeadersAndSupportSearch() {
        let rawKinds: [ExploreKind] = [
            .init(title: "线路", type: "select", chars: ["https://v5.langge.uk"]),
            .init(title: "个人中心", url: "/profile"),
            .init(title: "榜单", url: nil),
            .init(title: "推荐榜", url: "/rank/recommend"),
            .init(title: "完本榜", url: "/rank/finish"),
            .init(title: "   ", url: ""),
            .init(title: "男频分类", url: ""),
            .init(title: "玄幻", url: "/male/xuanhuan"),
            .init(title: "都市", url: "/male/dushi")
        ]

        let sections = ExploreSourceViewModel.buildKindSections(from: rawKinds)
        #expect(sections.count == 3)
        #expect(sections[0].title == nil)
        #expect(sections[0].kinds.map(\.title) == ["个人中心"])
        #expect(sections[1].title == "榜单")
        #expect(sections[1].kinds.map(\.title) == ["推荐榜", "完本榜"])
        #expect(sections[2].title == "男频分类")
        #expect(sections[2].kinds.map(\.title) == ["玄幻", "都市"])
    }

    @Test func compactFilterChipFormattingAndActiveCount() async throws {
        let transport = ControlledExploreTransport()
        defer { Task { await transport.cancelAll() } }
        var source = BookSource(bookSourceUrl: "https://explore-filter-\(UUID().uuidString).test", bookSourceName: "筛选测试")
        source.exploreUrl = """
        [
            {"title":"线路","type":"select","chars":["https://v5.langge.uk","https://v6.langge.uk"]},
            {"title":"字数","type":"select","chars":["不限","100万以上"]},
            {"title":"状态","type":"select","chars":["不限","完本"]},
            {"title":"推荐榜","url":"/rank?page={{page}}"}
        ]
        """
        source.ruleExplore = .init(bookList: "$.books", name: "$.name", bookUrl: "$.url")
        let model = ExploreSourceViewModel(source: source, service: .init(transport: transport, networkPolicy: .init()))

        let loadTask = Task { await model.load() }
        try await waitUntil { await transport.count == 1 }
        try await transport.succeed(0, name: "book-1")
        await loadTask.value

        #expect(model.interactiveControls.count == 3)
        let route = model.interactiveControls[0]
        let wordCount = model.interactiveControls[1]
        let status = model.interactiveControls[2]

        #expect(model.compactChipTitle(for: route) == "线路：v5.langge.uk")
        #expect(model.compactChipTitle(for: wordCount) == "字数")
        #expect(model.compactChipTitle(for: status) == "状态")
        #expect(model.activeFilterCount == 0)

        model.selectOption("100万以上", for: wordCount)
        #expect(model.compactChipTitle(for: wordCount) == "字数：100万以上")
        #expect(model.isModified(control: wordCount))
        #expect(model.activeFilterCount == 1)
    }

    @Test func utilityPersonalCenterKindIsSkippedOnInitialLoadAndFilterReload() async throws {
        let transport = ControlledExploreTransport()
        defer { Task { await transport.cancelAll() } }
        var source = BookSource(bookSourceUrl: "https://explore-utility-\(UUID().uuidString).test", bookSourceName: "个人中心测试")
        source.exploreUrl = """
        [
            {"title":"模式","type":"select","chars":["小说","漫画"],"default":"小说"},
            {"title":"大灰狼个人中心","url":"/get_book_shelf"},
            {"title":"登录番茄","url":"{{java.startBrowser(\\"https://fanqienovel.com/\\",\\"番茄登录\\");}}"},
            {"title":"排行榜","url":""},
            {"title":"推荐榜","url":"/rank?page={{page}}"},
            {"title":"玄幻","url":"/xuanhuan?page={{page}}"}
        ]
        """
        source.ruleExplore = .init(bookList: "$.books", name: "$.name", bookUrl: "$.url")
        let model = ExploreSourceViewModel(source: source, service: .init(transport: transport, networkPolicy: .init()))

        // Initial load should skip 大灰狼个人中心 and land on 推荐榜.
        let loadTask = Task { await model.load() }
        try await waitUntil { await transport.count == 1 }
        try await transport.succeed(0, name: "rank-book")
        await loadTask.value

        #expect(model.selectedKind?.title == "推荐榜")
        #expect(model.books.map(\.name) == ["rank-book"])

        // User can still explicitly tap 大灰狼个人中心.
        let profileKind = try #require(model.kinds.first(where: { $0.title == "大灰狼个人中心" }))
        let selectProfile = Task { await model.select(kind: profileKind) }
        try await waitUntil { await transport.count == 2 }
        try await transport.succeed(1, name: "shelf-book")
        await selectProfile.value
        #expect(model.selectedKind?.title == "大灰狼个人中心")

        // Regular pull-to-refresh keeps the manually selected 大灰狼个人中心.
        let manualReload = Task { await model.reload() }
        try await waitUntil { await transport.count == 3 }
        try await transport.succeed(2, name: "shelf-book-2")
        await manualReload.value
        #expect(model.selectedKind?.title == "大灰狼个人中心")

        // Filter-driven reload must NOT stay stuck on 大灰狼个人中心; it switches to 推荐榜.
        let filterReload = Task { await model.reload(fromFilterChange: true) }
        try await waitUntil { await transport.count == 4 }
        try await transport.succeed(3, name: "rank-book-2")
        await filterReload.value
        #expect(model.selectedKind?.title == "推荐榜")
        #expect(model.books.map(\.name) == ["rank-book-2"])
    }

    @Test func deduplicatesIdenticalExploreKindsAndSelectOptions() {
        let control = ExploreKind(
            title: "平台",
            type: "select",
            chars: ["全免漫画", "番茄", "漫画屋", "漫画屋", "", nil]
        )
        #expect(control.nonEmptyChars == ["全免漫画", "番茄", "漫画屋"])

        let rawKinds: [ExploreKind] = [
            .init(title: "热门标签", url: ""),
            .init(title: "玄幻", url: "/discover?type=7&gender=1"),
            .init(title: "都市", url: "/discover?type=1&gender=1"),
            .init(title: "出版书", url: ""),
            .init(title: "玄幻", url: "/discover?type=7&gender=1"),
            .init(title: "玄幻", url: "/discover?type=7&gender=0")
        ]
        let sections = ExploreSourceViewModel.buildKindSections(from: rawKinds)
        #expect(sections.count == 2)
        #expect(sections[0].kinds.map(\.title) == ["玄幻", "都市"])
        // Identical (title, url) duplicate is dropped; different url is preserved.
        #expect(sections[1].kinds.map(\.url) == ["/discover?type=7&gender=0"])
    }

    @Test func dynamicExploreReloadSyncsDependentSelectControlDefaults() async throws {
        let transport = ControlledExploreTransport()
        defer { Task { await transport.cancelAll() } }
        let sourceID = "https://explore-dynamic-sync-\(UUID().uuidString).test"
        var source = BookSource(bookSourceUrl: sourceID, bookSourceName: "动态筛选同步测试")
        source.exploreUrl = """
        <js>
        var raw = source.getVariable();
        var state = raw ? JSON.parse(raw) : { tab: "小说", platform: "七猫" };
        var platforms = state.tab === "漫画" ? ["全免漫画", "番茄", "漫客栈"] : ["番茄", "七猫"];
        JSON.stringify([
            { title: "模式", type: "select", chars: ["小说", "漫画"], default: state.tab },
            { title: "平台", type: "select", chars: platforms, default: state.platform },
            { title: "推荐", url: "/list?tab=" + state.tab + "&p=" + state.platform + "&page={{page}}" }
        ]);
        </js>
        """
        source.ruleExplore = .init(bookList: "$.books", name: "$.name", bookUrl: "$.url")
        let model = ExploreSourceViewModel(source: source, service: .init(transport: transport, networkPolicy: .init()))

        let loadTask = Task { await model.load() }
        try await waitUntil { await transport.count == 1 }
        try await transport.succeed(0, name: "novel-1")
        await loadTask.value

        let platformControl = try #require(model.interactiveControls.first(where: { $0.title == "平台" }))
        #expect(model.value(for: platformControl) == "七猫")

        // Simulate switching mode to 漫画 where source resets platform to 全免漫画.
        BookSourceRuntimeStore.shared.put(
            sourceID: sourceID,
            key: "__sourceVariable",
            value: #"{"tab":"漫画","platform":"全免漫画"}"#
        )
        let reloadTask = Task { await model.reload(fromFilterChange: true) }
        try await waitUntil { await transport.count == 2 }
        try await transport.succeed(1, name: "comic-1")
        await reloadTask.value

        let updatedMode = try #require(model.interactiveControls.first(where: { $0.title == "模式" }))
        let updatedPlatform = try #require(model.interactiveControls.first(where: { $0.title == "平台" }))
        #expect(model.value(for: updatedMode) == "漫画")
        #expect(model.value(for: updatedPlatform) == "全免漫画")
        #expect(model.books.map(\.name) == ["comic-1"])
    }

    @Test func platformWithOnlyNoticeAndPersonalCenterShowsNoticeWithoutHijackingToBookshelf() async throws {
        let transport = ControlledExploreTransport()
        defer { Task { await transport.cancelAll() } }
        var source = BookSource(bookSourceUrl: "https://explore-empty-platform-\(UUID().uuidString).test", bookSourceName: "未开发平台测试")
        source.exploreUrl = """
        [
            {"title":"模式","type":"select","chars":["小说","漫画"],"default":"漫画"},
            {"title":"平台","type":"select","chars":["全免漫画","漫画屋"],"default":"漫画屋"},
            {"title":"大灰狼个人中心","url":"/get_book_shelf"},
            {"title":"当前为: 漫画屋 [漫画] 频道: 男频","url":""},
            {"title":"当前来源暂发现页未开发，敬请期待","url":""}
        ]
        """
        source.ruleExplore = .init(bookList: "$.books", name: "$.name", bookUrl: "$.url")
        let model = ExploreSourceViewModel(source: source, service: .init(transport: transport, networkPolicy: .init()))

        await model.load()

        #expect(model.interactiveControls.count == 2)
        #expect(model.kinds.map(\.title) == ["大灰狼个人中心"])
        #expect(model.selectedKind == nil)
        #expect(model.state == .empty)
        #expect(model.emptyNotice == "当前来源暂发现页未开发，敬请期待")
        #expect(await transport.count == 0)
    }

    @Test func javaScriptEvaluatorAcceptsLargeCatalogJSONOverTwoMegabytes() throws {
        let payload = String(repeating: "a", count: 4_200_000)
        let result = try JavaScriptRuleEvaluator().evaluate(
            script: "result",
            result: .string(payload),
            executionContext: .init()
        )
        #expect(result.value.stringValue.utf8.count == 4_200_000)
    }

    @Test func reloadPreservesSelectedKindByTitle() async throws {
        let transport = ControlledExploreTransport()
        defer { Task { await transport.cancelAll() } }
        let model = model(transport)

        let loadTask = Task { await model.load() }
        try await waitUntil { await transport.count == 1 }
        try await transport.succeed(0, name: "a-1")
        await loadTask.value

        let selectB = Task { await model.select(kind: kind("b")) }
        try await waitUntil { await transport.count == 2 }
        try await transport.succeed(1, name: "b-1")
        await selectB.value
        #expect(model.selectedKind?.title == "b")

        let reloadTask = Task { await model.reload() }
        try await waitUntil { await transport.count == 3 }
        try await transport.succeed(2, name: "b-2")
        await reloadTask.value

        #expect(model.selectedKind?.title == "b")
        #expect(model.books.map(\.name) == ["b-2"])
    }

    @Test func browserActionKindIsSkippedOnInitialLoadAndPreservesCurrentBooks() async throws {
        let transport = ControlledExploreTransport()
        defer { Task { await transport.cancelAll() } }
        var source = BookSource(bookSourceUrl: "https://explore-browser-\(UUID().uuidString).test", bookSourceName: "浏览器分类测试")
        source.exploreUrl = """
        [
            {"title":"登录大灰狼书源","url":"{{java.startBrowser(\\"https://v5.langge.uk/login\\",\\"登录书源\\");}}"},
            {"title":"登录番茄","url":"{{java.startBrowser(\\"https://fanqienovel.com/\\",\\"番茄登录\\");}}"},
            {"title":"推荐榜","url":"/rank?page={{page}}"}
        ]
        """
        source.ruleExplore = .init(bookList: "$.books", name: "$.name", bookUrl: "$.url")
        let model = ExploreSourceViewModel(source: source, service: .init(transport: transport, networkPolicy: .init()))

        let loadTask = Task { await model.load() }
        try await waitUntil { await transport.count == 1 }
        try await transport.succeed(0, name: "rank-book-1")
        await loadTask.value

        #expect(model.kinds.count == 3)
        #expect(model.kinds[0].isBrowserAction)
        #expect(model.kinds[1].isBrowserAction)
        #expect(!model.kinds[2].isBrowserAction)
        #expect(model.selectedKind?.title == "推荐榜")
        #expect(model.books.map(\.name) == ["rank-book-1"])

        // Selecting a pure browser-action kind must not wipe current books or show URL parse failure.
        await model.select(kind: model.kinds[1])
        #expect(model.selectedKind?.title == "推荐榜")
        #expect(model.books.map(\.name) == ["rank-book-1"])
        #expect(model.state == .ready)
        #expect(model.controlActionError == nil)
        #expect(await transport.count == 1)
    }

    private func kind(_ name: String) -> ExploreKind {
        .init(title: name, url: "/\(name)?page={{page}}")
    }

    private func model(_ transport: ControlledExploreTransport) -> ExploreSourceViewModel {
        var source = BookSource(bookSourceUrl: "https://explore-model.test", bookSourceName: "发现测试")
        source.exploreUrl = "a::/a?page={{page}}&&b::/b?page={{page}}"
        source.ruleExplore = .init(bookList: "$.books", name: "$.name", bookUrl: "$.url")
        return .init(source: source, service: .init(transport: transport, networkPolicy: .init()))
    }

    private func waitUntil(_ condition: @MainActor () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while await !condition() {
            try #require(ContinuousClock.now < deadline, "Explore request did not settle")
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

private actor ControlledExploreTransport: HTTPTransport {
    private var requests: [URLRequest] = []
    private var pending: [Int: CheckedContinuation<HTTPResponse, Error>] = [:]
    var count: Int { requests.count }

    func data(for request: URLRequest) async throws -> HTTPResponse {
        let index = requests.count
        requests.append(request)
        // Intentionally allow a response after cancellation to reproduce the
        // common case where a transport cannot stop work already in progress.
        return try await withCheckedThrowingContinuation { pending[index] = $0 }
    }

    func succeed(_ index: Int, name: String) throws {
        let pendingContinuation = pending.removeValue(forKey: index)
        let continuation = try #require(pendingContinuation)
        let url = try #require(requests[index].url)
        continuation.resume(returning: .init(
            data: Data(#"{"books":[{"name":"\#(name)","url":"/book/\#(name)"}]}"#.utf8),
            statusCode: 200, headers: [:], finalURL: url
        ))
    }

    func fail(_ index: Int) throws {
        let pendingContinuation = pending.removeValue(forKey: index)
        let continuation = try #require(pendingContinuation)
        continuation.resume(throwing: URLError(.notConnectedToInternet))
    }

    func urls() -> [String] { requests.compactMap(\.url).map(\.absoluteString) }

    func cancelAll() {
        let values = pending.values
        pending = [:]
        for value in values { value.resume(throwing: CancellationError()) }
    }
}
