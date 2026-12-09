import SwiftUI

@MainActor
final class SourceDebugViewModel: ObservableObject {
    @Published var keyword = ""
    @Published private(set) var isRunning = false
    @Published private(set) var report: BookSourceDebugReport?

    private let debugger: BookSourceDebugger
    private var task: Task<Void, Never>?

    init(debugger: BookSourceDebugger = .init()) {
        self.debugger = debugger
    }

    deinit { task?.cancel() }

    func run(source: BookSource) {
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        task?.cancel()
        isRunning = true
        report = nil
        task = Task { [debugger] in
            let value = await debugger.run(source: source, keyword: keyword)
            guard !Task.isCancelled else { return }
            report = value
            isRunning = false
        }
    }
}

struct SourceDebugView: View {
    let source: BookSource
    @StateObject private var model = SourceDebugViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                introCard
                runCard
                if model.isRunning { runningCard }
                if let report = model.report { reportView(report) }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
        .background(ReadingTheme.canvas)
        .navigationTitle("书源调试")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var introCard: some View {
        ReadingCard {
            HStack(spacing: 13) {
                Image(systemName: "stethoscope")
                    .font(.title2).foregroundStyle(ReadingTheme.coral)
                    .frame(width: 46, height: 46)
                    .background(ReadingTheme.coral.opacity(0.11), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 3) {
                    Text(source.bookSourceName).font(.headline)
                    Text("依次验证搜索 → 详情 → 目录 → 第一章正文")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.top, 8)
    }

    private var runCard: some View {
        ReadingCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("样本关键词").font(.caption.bold()).foregroundStyle(.secondary)
                TextField("输入该书源能搜到的书名", text: $model.keyword)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.go)
                    .onSubmit { model.run(source: source) }
                Button { model.run(source: source) } label: {
                    Label(model.isRunning ? "正在调试…" : "运行完整链路", systemImage: "play.fill")
                        .font(.headline).frame(maxWidth: .infinity)
                }
                .readingProminentButtonStyle()
                .disabled(model.isRunning || model.keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var runningCard: some View {
        ReadingCard {
            HStack(spacing: 12) {
                ProgressView()
                VStack(alignment: .leading, spacing: 3) {
                    Text("端到端检查进行中").font(.subheadline.bold())
                    Text("请求只发送给这个书源，最多读取 5 页目录与正文。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
    }

    @ViewBuilder
    private func reportView(_ report: BookSourceDebugReport) -> some View {
        ReadingCard {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(report.passed ? "完整链路通过" : "发现兼容问题").font(.headline)
                    Text(report.passed ? "该样本已成功读取到正文" : "展开失败阶段查看规则诊断")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: report.passed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.title2).foregroundStyle(report.passed ? .green : .orange)
            }
        }
        VStack(spacing: 10) {
            ForEach(report.steps) { step in DebugStepCard(step: step) }
        }
        if let preview = report.contentPreview {
            ReadingCard {
                VStack(alignment: .leading, spacing: 9) {
                    Label(report.sampleChapterTitle ?? "正文样本", systemImage: "text.quote")
                        .font(.headline)
                    Text(preview).font(.footnote).foregroundStyle(.secondary).lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

@MainActor
private final class SourceBatchTestModel: ObservableObject {
    enum Status: Equatable {
        case waiting
        case testing
        case passed(String)
        case failed(String)
    }

    @Published private(set) var statuses: [String: Status] = [:]
    @Published private(set) var completedCount = 0
    @Published private(set) var totalCount = 0
    @Published private(set) var isTesting = false
    @Published var selectedFailedIDs = Set<String>()
    @Published private(set) var resultsByID: [String: BookSourceCheckResult] = [:]

    var failedCount: Int {
        statuses.values.reduce(into: 0) { count, status in
            if case .failed = status { count += 1 }
        }
    }

    var passedCount: Int {
        statuses.values.reduce(into: 0) { count, status in
            if case .passed = status { count += 1 }
        }
    }

    private let checkService: BookSourceCheckService
    private var task: Task<Void, Never>?

    init(checkService: BookSourceCheckService = .init()) {
        self.checkService = checkService
    }

    deinit { task?.cancel() }

    func start(
        sources: [BookSource],
        options: BookSourceCheckOptions,
        onComplete: (@MainActor ([BookSourceCheckResult]) -> Void)? = nil
    ) {
        stop()
        guard !sources.isEmpty else { return }
        statuses = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, .waiting) })
        resultsByID = [:]
        selectedFailedIDs = []
        completedCount = 0
        totalCount = sources.count
        isTesting = true

        task = Task { [checkService] in
            for source in sources.prefix(options.maxConcurrent) { statuses[source.id] = .testing }
            var startedCount = min(options.maxConcurrent, sources.count)
            var collected: [BookSourceCheckResult] = []
            for await result in checkService.checkAll(sources: sources, options: options) {
                guard !Task.isCancelled else { return }
                completedCount += 1
                resultsByID[result.sourceID] = result
                collected.append(result)
                if result.passed {
                    statuses[result.sourceID] = .passed(result.summary)
                } else {
                    statuses[result.sourceID] = .failed(result.summary)
                    selectedFailedIDs.insert(result.sourceID)
                }
                if startedCount < sources.count {
                    statuses[sources[startedCount].id] = .testing
                    startedCount += 1
                }
            }
            guard !Task.isCancelled else { return }
            isTesting = false
            task = nil
            onComplete?(collected)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        isTesting = false
        for (id, status) in statuses where status == .testing || status == .waiting {
            statuses[id] = .waiting
        }
    }

    func toggleSelection(_ sourceID: String) {
        if !selectedFailedIDs.insert(sourceID).inserted { selectedFailedIDs.remove(sourceID) }
    }
}

struct SourceBatchTestView: View {
    private enum CleanupAction: String, Identifiable {
        case disable
        case delete
        var id: String { rawValue }
    }

    @EnvironmentObject private var library: SourceLibraryModel
    @StateObject private var model = SourceBatchTestModel()
    @AppStorage("sourceTestKeyword") private var keyword = "我的"
    @AppStorage("checkSourceSearch") private var checkSearch = true
    @AppStorage("checkSourceExplore") private var checkExplore = false
    @AppStorage("checkSourceInfo") private var checkInfo = true
    @AppStorage("checkSourceToc") private var checkToc = true
    @AppStorage("checkSourceContent") private var checkContent = true
    @AppStorage("checkSourceAutoTag") private var autoWriteTags = true
    @AppStorage("checkSourceTimeout") private var timeoutSeconds = 30
    @State private var includesDisabled = false
    @State private var onlyShowsFailed = false
    @State private var cleanupAction: CleanupAction?
    @State private var savedNotice: String?

    private var testedSources: [BookSource] {
        includesDisabled ? library.sources : library.sources.filter(\.enabled)
    }

    private var visibleSources: [BookSource] {
        guard onlyShowsFailed else { return testedSources }
        return testedSources.filter {
            if case .failed? = model.statuses[$0.id] { return true }
            return false
        }
    }

    var body: some View {
        List {
            Section("校验配置") {
                TextField("默认校验搜索词（单源优先用 checkKeyWord）", text: $keyword)
                    .textInputAutocapitalization(.never)
                Toggle("校验搜索", isOn: $checkSearch).disabled(model.isTesting)
                Toggle("校验发现", isOn: $checkExplore).disabled(model.isTesting)
                Toggle("校验详情", isOn: $checkInfo).disabled(model.isTesting)
                Toggle("校验目录", isOn: $checkToc).disabled(model.isTesting)
                Toggle("校验正文", isOn: $checkContent).disabled(model.isTesting)
                Stepper("单源超时：\(timeoutSeconds) 秒", value: $timeoutSeconds, in: 10...90, step: 5)
                    .disabled(model.isTesting)
                Toggle("自动写回失效分组与响应耗时", isOn: $autoWriteTags).disabled(model.isTesting)
                Toggle("包含已停用书源", isOn: $includesDisabled).disabled(model.isTesting)
                Toggle("只看失败", isOn: $onlyShowsFailed)
            }

            if let savedNotice {
                Section {
                    Label(savedNotice, systemImage: "checkmark.seal.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            if model.totalCount > 0 {
                Section {
                    ProgressView(value: Double(model.completedCount), total: Double(model.totalCount))
                    HStack {
                        Text("已完成 \(model.completedCount)/\(model.totalCount)")
                        Spacer()
                        Text("通过 \(model.passedCount) · 失败 \(model.failedCount)")
                            .foregroundStyle(model.failedCount == 0 ? Color.green : Color.red)
                    }
                    .font(.subheadline.monospacedDigit())
                }
            }

            Section("书源（\(visibleSources.count)）") {
                ForEach(visibleSources) { source in
                    SourceBatchTestRow(
                        source: source,
                        status: model.statuses[source.id] ?? .waiting,
                        selected: model.selectedFailedIDs.contains(source.id),
                        onToggle: { model.toggleSelection(source.id) }
                    )
                }
            }
        }
        .navigationTitle("书源校验")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if model.isTesting {
                    Button("停止", systemImage: "stop.fill") { model.stop() }
                } else {
                    Button("开始", systemImage: "play.fill") {
                        savedNotice = nil
                        let options = BookSourceCheckOptions(
                            keyword: keyword,
                            timeoutSeconds: TimeInterval(timeoutSeconds),
                            checkSearch: checkSearch,
                            checkExplore: checkExplore,
                            checkInfo: checkInfo,
                            checkToc: checkToc,
                            checkContent: checkContent,
                            maxConcurrent: min(ApplicationSettingsStore.shared.settings.concurrentSources, 8)
                        )
                        model.start(sources: testedSources, options: options) { results in
                            if autoWriteTags, !results.isEmpty {
                                Task {
                                    await library.applyCheckResults(results)
                                    savedNotice = "已自动更新 \(results.count) 个书源的失效分组与响应耗时"
                                }
                            }
                        }
                    }
                    .disabled(testedSources.isEmpty || (!checkSearch && !checkExplore))
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !model.isTesting, (!model.selectedFailedIDs.isEmpty || !model.resultsByID.isEmpty) {
                HStack(spacing: 12) {
                    if !autoWriteTags, !model.resultsByID.isEmpty {
                        Button("写回分组", systemImage: "tag") {
                            let results = Array(model.resultsByID.values)
                            Task {
                                await library.applyCheckResults(results)
                                savedNotice = "已更新 \(results.count) 个书源的失效分组与响应耗时"
                            }
                        }
                    }
                    if !model.selectedFailedIDs.isEmpty {
                        Button("停用所选", systemImage: "pause.circle") { cleanupAction = .disable }
                        Spacer()
                        Button("删除所选", systemImage: "trash", role: .destructive) { cleanupAction = .delete }
                    }
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(.ultraThinMaterial)
            }
        }
        .alert(item: $cleanupAction) { action in
            Alert(
                title: Text(action == .delete ? "删除失败书源？" : "停用失败书源？"),
                message: Text("将处理已勾选的 \(model.selectedFailedIDs.count) 个书源。部分书源可能因临时限流或关键词未收录失败，建议删除前核对分组标签。"),
                primaryButton: .destructive(Text(action == .delete ? "删除" : "停用")) {
                    let ids = model.selectedFailedIDs
                    Task {
                        if action == .delete { await library.remove(sourceIDs: ids) }
                        else { await library.setEnabled(false, for: ids) }
                        model.selectedFailedIDs = []
                    }
                },
                secondaryButton: .cancel()
            )
        }
    }
}

private struct SourceBatchTestRow: View {
    let source: BookSource
    let status: SourceBatchTestModel.Status
    let selected: Bool
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(source.bookSourceName).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if case .failed = status {
                Button(action: onToggle) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var detail: String {
        switch status {
        case .waiting: "等待校验"
        case .testing: "正在校验…"
        case .passed(let summary): summary
        case .failed(let message): message
        }
    }

    private var icon: String {
        switch status {
        case .waiting: "clock"
        case .testing: "arrow.triangle.2.circlepath"
        case .passed: "checkmark.circle.fill"
        case .failed: "xmark.circle.fill"
        }
    }

    private var color: Color {
        switch status {
        case .waiting: .secondary
        case .testing: ReadingTheme.accent
        case .passed: .green
        case .failed: .red
        }
    }
}

private struct DebugStepCard: View {
    let step: SourceDebugStep

    var body: some View {
        DisclosureGroup {
            if step.diagnostics.isEmpty {
                Text("该阶段没有规则诊断。")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(step.diagnostics) { diagnostic in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(diagnostic.message).font(.caption)
                            Text(diagnostic.code).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(color)
                    .frame(width: 34, height: 34)
                    .background(color.opacity(0.1), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(step.stage.title).font(.subheadline.bold())
                    Text(step.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                if step.elapsedMilliseconds > 0 {
                    Text("\(step.elapsedMilliseconds) ms")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                }
            }
        }
        .padding(14)
        .background(.background, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(.primary.opacity(0.06)) }
    }

    private var color: Color {
        switch step.status {
        case .passed: .green
        case .warning: .orange
        case .failed: .red
        case .skipped: .secondary
        }
    }

    private var icon: String {
        switch step.status {
        case .passed: "checkmark"
        case .warning: "exclamationmark"
        case .failed: "xmark"
        case .skipped: "forward.end"
        }
    }
}
