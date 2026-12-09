import SwiftUI

struct ExploreView: View {
    @EnvironmentObject private var sourceLibrary: SourceLibraryModel
    @Environment(\.colorScheme) private var colorScheme

    private var sources: [BookSource] {
        sourceLibrary.sources
            .filter { $0.enabled && $0.enabledExplore && !($0.exploreUrl?.isEmpty ?? true) }
            .sorted {
                if $0.customOrder != $1.customOrder { return $0.customOrder < $1.customOrder }
                return $0.bookSourceName.localizedStandardCompare($1.bookSourceName) == .orderedAscending
            }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                VStack(spacing: 0) {
                    introduction
                    sectionHeading
                        .padding(.top, 24)
                        .padding(.bottom, sources.isEmpty ? 0 : 10)
                    if sources.isEmpty {
                        emptyState
                    } else {
                        LazyVStack(spacing: 8) {
                            ForEach(Array(sources.enumerated()), id: \.element.id) { index, source in
                                NavigationLink { ExploreSourceView(source: source) } label: {
                                    ExploreSourceRow(source: source, position: index)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, sources.isEmpty ? 24 : 20)
                .padding(.bottom, 28)
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("explore.scroll")
        .background {
            ReadingTheme.canvas.ignoresSafeArea()
                .overlay(alignment: .top) {
                    ReadingAmbientHeaderBackdrop()
                }
        }
        .navigationBarHidden(true)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("发现")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                NavigationLink { SearchView() } label: {
                    ReadingToolbarIcon(systemName: "magnifyingglass")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("搜索")
                .accessibilityIdentifier("explore.search")
            }
            Text("下一本好书，在这里遇见")
                .font(.subheadline)
                .foregroundStyle(ReadingTheme.secondaryInk)
        }
        .padding(.horizontal, 26)
        .padding(.top, 18)
        .padding(.bottom, 26)
    }

    private var introduction: some View {
        NavigationLink { SourceManagementView() } label: {
            HStack(spacing: 12) {
                Image(systemName: "safari")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(ReadingTheme.ink)
                    .frame(width: 46, height: 46)
                    .background(ReadingTheme.prismSky.opacity(0.15), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(ReadingTheme.prismSubtleBorderGradient, lineWidth: 0.75)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text("从喜欢的书源开始")
                        .font(.headline)
                        .foregroundStyle(ReadingTheme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("浏览分类与榜单，发现更多故事")
                        .font(.caption)
                        .foregroundStyle(ReadingTheme.secondaryInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ReadingTheme.ink.opacity(0.7))
                    .frame(width: 28, height: 28)
                    .background(ReadingTheme.accentSoft.opacity(0.85), in: Circle())
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, sources.isEmpty ? 20 : 22)
            .background(alignment: .trailing) {
                Image("ExploreBookStack")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 112, height: 86)
                    .opacity(colorScheme == .dark ? 0.28 : 0.65)
                    .padding(.trailing, 10)
                    .accessibilityHidden(true)
            }
            .readingFrostedGlass(cornerRadius: 22, prismRim: true, layered: true)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("添加与管理书源")
        .accessibilityIdentifier("explore.manageSources")
    }

    private var sectionHeading: some View {
        HStack(spacing: 10) {
            if !sources.isEmpty {
                Capsule()
                    .fill(ReadingTheme.prismVerticalGradient)
                    .frame(width: 4, height: 18)
                    .accessibilityHidden(true)
            }
            Text("分类与榜单")
                .font(.title3.bold())
                .foregroundStyle(ReadingTheme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            NavigationLink { SourceManagementView() } label: {
                HStack(spacing: 5) {
                    Text("\(sources.count)个书源")
                        .font(.footnote)
                    if !sources.isEmpty {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .medium))
                    }
                }
                .foregroundStyle(ReadingTheme.secondaryInk)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("explore.sourceCount")
        }
        .padding(.horizontal, sources.isEmpty ? 0 : 3)
    }

    private var emptyState: some View {
        VStack(spacing: 0) {
            ZStack {
                if colorScheme == .light {
                    Ellipse()
                        .fill(ReadingTheme.prismGradient.opacity(0.16))
                        .frame(width: 142, height: 32)
                        .blur(radius: 18)
                        .offset(y: 34)
                }
                Image("ExploreEmptyBook")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 168, height: 112)
                    .opacity(colorScheme == .dark ? 0.86 : 1)
            }
            .accessibilityHidden(true)
            Text("暂无发现书源")
                .font(.title3.bold())
                .foregroundStyle(ReadingTheme.ink)
                .padding(.top, 14)
            Text("添加带有发现分类的书源，即可在这里浏览书籍")
                .font(.subheadline)
                .foregroundStyle(ReadingTheme.secondaryInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            NavigationLink { SourceManagementView() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                    Text("添加书源").font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(ReadingTheme.onAccent)
                .frame(width: 172, height: 44)
                .background(ReadingTheme.accentFill, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(ReadingTheme.prismSubtleBorderGradient, lineWidth: 0.75)
                }
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.10), radius: 10, x: 0, y: 4)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("explore.addSource")
            .padding(.top, 28)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
    }
}

private struct ExploreSourceRow: View {
    let source: BookSource
    let position: Int
    @ScaledMetric(relativeTo: .body) private var nameSize: CGFloat = 16

    var body: some View {
        let tint = ReadingTheme.prismTint(for: position)
        HStack(spacing: 15) {
            ExploreSourceIcon(source: source, position: position)
                .frame(width: 24, height: 24)
                .frame(width: 44, height: 44)
                .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(tint.opacity(0.14))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(tint.opacity(0.24), lineWidth: 0.65)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(source.bookSourceName)
                    .font(.system(size: nameSize, weight: .semibold))
                    .foregroundStyle(ReadingTheme.ink)
                    .lineLimit(2)
                Text(source.groups.isEmpty ? (URL(string: source.bookSourceUrl)?.host ?? source.bookSourceUrl) : source.groups.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(ReadingTheme.secondaryInk)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(ReadingTheme.secondaryInk.opacity(0.7))
                .padding(.trailing, 4)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .readingFrostedGlass(cornerRadius: 18)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct ExploreSourceIcon: View {
    let source: BookSource
    let position: Int

    var body: some View {
        Group {
            if source.bookSourceType == 1 {
                Image(systemName: "headphones")
            } else {
                switch position % 7 {
                case 0: Image(systemName: "cloud")
                case 1, 4: ExploreGem().stroke(style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                case 3: Image(systemName: UIImage(systemName: "party.popper") == nil ? "sparkles" : "party.popper")
                case 6: ExploreStackIcon().stroke(style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                default: Image(systemName: "book")
                }
            }
        }
        .font(.system(size: 25, weight: .light))
        .foregroundStyle(ReadingTheme.ink)
    }
}

private struct ExploreGem: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        var path = Path()
        path.move(to: point(0.04, 0.32))
        [point(0.23, 0.08), point(0.77, 0.08), point(0.96, 0.32), point(0.5, 0.94)].forEach { path.addLine(to: $0) }
        path.closeSubpath()
        path.move(to: point(0.04, 0.32)); path.addLine(to: point(0.96, 0.32))
        path.move(to: point(0.37, 0.08)); path.addLine(to: point(0.29, 0.32)); path.addLine(to: point(0.5, 0.94))
        path.move(to: point(0.63, 0.08)); path.addLine(to: point(0.71, 0.32)); path.addLine(to: point(0.5, 0.94))
        return path
    }
}

private struct ExploreStackIcon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for row in 0..<3 {
            let y = rect.minY + rect.height * (0.12 + CGFloat(row) * 0.25)
            let spine = CGRect(x: rect.minX + rect.width * 0.1, y: y,
                               width: rect.width * 0.78, height: rect.height * 0.23)
            path.addRoundedRect(in: spine, cornerSize: CGSize(width: rect.width * 0.1, height: rect.height * 0.1))
            path.move(to: CGPoint(x: spine.maxX - rect.width * 0.14, y: spine.minY))
            path.addQuadCurve(to: CGPoint(x: spine.maxX - rect.width * 0.14, y: spine.maxY),
                              control: CGPoint(x: spine.maxX, y: spine.midY))
        }
        return path
    }
}

private struct ExploreHeaderWave: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.width * 0.23, y: rect.height))
        path.addCurve(to: CGPoint(x: rect.width, y: rect.height * 0.65),
                      control1: CGPoint(x: rect.width * 0.73, y: -rect.height * 0.35),
                      control2: CGPoint(x: rect.width * 0.72, y: rect.height * 0.17))
        path.addLine(to: CGPoint(x: rect.width, y: rect.height))
        path.closeSubpath()
        return path
    }
}

private struct ExploreSourceView: View {
    @StateObject private var model: ExploreSourceViewModel
    @State private var isShowingKindsSheet = false
    @State private var isShowingFiltersSheet = false
    @State private var pendingKindFromSheet: ExploreKind?

    init(source: BookSource) {
        _model = StateObject(wrappedValue: ExploreSourceViewModel(
            source: source,
            demoBooks: ProcessInfo.processInfo.arguments.contains("-uiDemo") ? DemoContent.exploreBooks : nil
        ))
    }

    private var showsStickyHeader: Bool {
        model.kinds.count > 1 || !model.interactiveControls.isEmpty
    }

    private var showsAllKindsButton: Bool {
        model.kinds.count > 4 || model.kindSections.count > 1
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                content
                if model.isLoadingMore { ProgressView("继续加载…").padding(.vertical, 12) }
                if let error = model.paginationError {
                    VStack(spacing: 8) {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                        Button("重试加载下一页") { model.retryNextPage() }
                    }
                    .padding(.vertical, 12)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if showsStickyHeader {
                stickyHeader
            }
        }
        .background(ReadingTheme.canvas)
        .navigationTitle(model.source.bookSourceName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if model.source.loginUrl?.isEmpty == false || model.source.loginUi?.isEmpty == false {
                    NavigationLink {
                        SourceLoginView(source: model.source)
                    } label: {
                        Label("登录", systemImage: "person.badge.key")
                    }
                }
            }
        }
        .sheet(isPresented: $isShowingKindsSheet, onDismiss: {
            if let kind = pendingKindFromSheet {
                pendingKindFromSheet = nil
                Task { await model.select(kind: kind) }
            }
        }) {
            ExploreKindsSheet(model: model) { kind in
                pendingKindFromSheet = kind
            }
        }
        .sheet(isPresented: $isShowingFiltersSheet) {
            ExploreFiltersSheet(model: model)
        }
        .task { await model.load() }
        .refreshable { await model.reload() }
        .onReceive(NotificationCenter.default.publisher(for: AppJavaScriptUIBridge.exploreRefreshNotification)) { notification in
            let sourceID = notification.object as? String ?? ""
            if sourceID.isEmpty || sourceID == model.source.bookSourceUrl {
                Task { await model.reload() }
            }
        }
    }

    private var stickyHeader: some View {
        VStack(spacing: 0) {
            if model.kinds.count > 1 {
                kindTabBar
            }
            if !model.interactiveControls.isEmpty {
                filterChipBar
            }
            if model.isExecutingControlAction {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("正在应用筛选…")
                        .font(.caption)
                        .foregroundStyle(ReadingTheme.secondaryInk)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }
            if let err = model.controlActionError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.caption)
                    Text(err)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        model.controlActionError = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭错误提示")
                }
                .foregroundStyle(.red)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }
            Rectangle()
                .fill(ReadingTheme.separator)
                .frame(height: 0.5)
        }
        .background(ReadingTheme.canvas)
    }

    private var kindTabBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(model.kinds) { kind in
                        let isSelected = model.selectedKind?.id == kind.id
                        Button {
                            Task { await model.select(kind: kind) }
                        } label: {
                            HStack(spacing: 4) {
                                if kind.isBrowserAction {
                                    Image(systemName: "safari")
                                        .font(.caption.weight(.medium))
                                }
                                Text(kind.title)
                                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .frame(minHeight: 40)
                            .foregroundStyle(isSelected ? ReadingTheme.ink : ReadingTheme.secondaryInk)
                            .overlay(alignment: .bottom) {
                                if isSelected {
                                    Capsule()
                                        .fill(ReadingTheme.prismGradient)
                                        .frame(height: 2.5)
                                        .padding(.horizontal, 6)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(kind.id)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.leading, 10)
                .padding(.trailing, showsAllKindsButton ? 56 : 12)
            }
            .frame(height: 40)
            .overlay(alignment: .trailing) {
                if showsAllKindsButton {
                    HStack(spacing: 0) {
                        LinearGradient(
                            colors: [ReadingTheme.canvas.opacity(0), ReadingTheme.canvas],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 24)
                        .allowsHitTesting(false)

                        Button {
                            isShowingKindsSheet = true
                        } label: {
                            Image(systemName: "square.grid.2x2")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(ReadingTheme.ink)
                                .frame(width: 32, height: 32)
                                .background(ReadingTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(ReadingTheme.separator, lineWidth: 0.6)
                                }
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 12)
                        .frame(height: 40)
                        .background(ReadingTheme.canvas)
                        .accessibilityLabel("全部分类")
                        .accessibilityHint("查看并选择全部分类，共\(model.kinds.count)项")
                        .accessibilityIdentifier("explore.allKinds")
                    }
                }
            }
            .onChange(of: model.selectedKind?.id) { newID in
                guard let newID else { return }
                withAnimation(.easeInOut(duration: 0.22)) {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
            .onAppear {
                if let currentID = model.selectedKind?.id {
                    proxy.scrollTo(currentID, anchor: .center)
                }
            }
        }
    }

    private var filterChipBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterSheetTriggerChip
                ForEach(model.interactiveControls) { control in
                    filterControlChip(for: control)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, model.kinds.count > 1 ? 6 : 8)
            .padding(.bottom, 8)
        }
    }

    private var filterSheetTriggerChip: some View {
        let activeCount = model.activeFilterCount
        let isHighlighted = activeCount > 0
        return Button {
            isShowingFiltersSheet = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.caption.weight(.semibold))
                Text("筛选")
                    .font(.caption.weight(.semibold))
                if activeCount > 0 {
                    Text("\(activeCount)")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(ReadingTheme.onAccent.opacity(0.22), in: Capsule())
                }
            }
            .foregroundStyle(isHighlighted ? ReadingTheme.onAccent : ReadingTheme.ink)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(
                isHighlighted ? ReadingTheme.accentFill : ReadingTheme.surface,
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(
                        isHighlighted ? ReadingTheme.selectionBorder.opacity(0.5) : ReadingTheme.separator,
                        lineWidth: 0.65
                    )
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("explore.filters")
        .accessibilityLabel(activeCount > 0 ? "筛选，已修改\(activeCount)项" : "筛选")
    }

    @ViewBuilder
    private func filterControlChip(for control: ExploreKind) -> some View {
        let isModified = model.isModified(control: control)
        switch control.normalizedType {
        case "select":
            let options = control.nonEmptyChars
            if !options.isEmpty {
                let current = model.value(for: control)
                Menu {
                    Section(model.label(for: control)) {
                        ForEach(options, id: \.self) { option in
                            Button {
                                model.selectOption(option, for: control)
                            } label: {
                                if current == option {
                                    Label(option, systemImage: "checkmark")
                                } else {
                                    Text(option)
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(model.compactChipTitle(for: control))
                            .font(.caption.weight(isModified ? .semibold : .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 148, alignment: .leading)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(isModified ? ReadingTheme.ink.opacity(0.8) : ReadingTheme.secondaryInk)
                    }
                    .foregroundStyle(isModified ? ReadingTheme.ink : ReadingTheme.secondaryInk)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background(
                        isModified ? ReadingTheme.accentSoft : ReadingTheme.surface,
                        in: Capsule()
                    )
                    .overlay {
                        Capsule()
                            .strokeBorder(
                                isModified ? ReadingTheme.selectionBorder.opacity(0.6) : ReadingTheme.separator,
                                lineWidth: isModified ? 0.9 : 0.65
                            )
                    }
                }
                .disabled(model.isExecutingControlAction)
                .accessibilityLabel("\(model.label(for: control))：\(current)")
            }
        case "toggle":
            Button {
                model.toggleControl(control)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.2.squarepath")
                        .font(.system(size: 10, weight: .medium))
                    Text(model.compactChipTitle(for: control))
                        .font(.caption.weight(isModified ? .semibold : .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 148, alignment: .leading)
                }
                .foregroundStyle(isModified ? ReadingTheme.ink : ReadingTheme.secondaryInk)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(
                    isModified ? ReadingTheme.accentSoft : ReadingTheme.surface,
                    in: Capsule()
                )
                .overlay {
                    Capsule()
                        .strokeBorder(
                            isModified ? ReadingTheme.selectionBorder.opacity(0.6) : ReadingTheme.separator,
                            lineWidth: isModified ? 0.9 : 0.65
                        )
                }
            }
            .buttonStyle(.plain)
            .disabled(model.isExecutingControlAction)
        case "text":
            Button {
                isShowingFiltersSheet = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "text.cursor")
                        .font(.system(size: 10, weight: .medium))
                    Text(model.compactChipTitle(for: control))
                        .font(.caption.weight(isModified ? .semibold : .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 140, alignment: .leading)
                }
                .foregroundStyle(isModified ? ReadingTheme.ink : ReadingTheme.secondaryInk)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(
                    isModified ? ReadingTheme.accentSoft : ReadingTheme.surface,
                    in: Capsule()
                )
                .overlay {
                    Capsule()
                        .strokeBorder(
                            isModified ? ReadingTheme.selectionBorder.opacity(0.6) : ReadingTheme.separator,
                            lineWidth: isModified ? 0.9 : 0.65
                        )
                }
            }
            .buttonStyle(.plain)
        default: // button
            Button {
                model.tapButtonControl(control)
            } label: {
                Text(model.compactChipTitle(for: control))
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 148)
                    .foregroundStyle(ReadingTheme.ink)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background(ReadingTheme.accentSoft, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(ReadingTheme.separator, lineWidth: 0.65)
                    }
            }
            .buttonStyle(.plain)
            .disabled(model.isExecutingControlAction)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .idle, .loading:
            ProgressView("正在加载小说…")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 80)
        case .empty:
            ReadingUnavailableView(
                "暂无小说",
                systemImage: "books.vertical",
                description: Text("当前书源或分类暂时没有内容，可以下拉刷新。")
            )
            .padding(.vertical, 40)
        case .failed where model.books.isEmpty:
            ReadingUnavailableView(
                "加载失败",
                systemImage: "exclamationmark.triangle",
                description: Text(model.diagnostics.first?.message ?? "书源发现规则解析失败。")
            )
            .padding(.vertical, 40)
        default:
            ForEach(model.books) { book in
                NavigationLink {
                    BookDetailView(searchBook: book, source: model.source)
                } label: {
                    ExploreBookRow(book: book, source: model.source)
                }
                .buttonStyle(.plain)
                .onAppear { model.loadNextPageIfNeeded(current: book) }
            }
        }
    }
}

private struct ExploreBookRow: View {
    let book: SearchBook
    let source: BookSource

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            BookCoverArtwork(title: book.name, author: book.author, remoteURL: book.coverURL, width: 52, height: 74, source: source)
            VStack(alignment: .leading, spacing: 6) {
                Text(book.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(ReadingTheme.ink)
                    .lineLimit(2)
                Text(book.author.isEmpty ? "未知作者" : book.author)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let kind = book.kind, !kind.isEmpty {
                    Text(kind)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let intro = book.intro, !intro.isEmpty {
                    Text(intro)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            Rectangle().fill(ReadingTheme.separator).frame(height: 0.5)
                .padding(.leading, 65)
        }
    }
}

private struct ExploreKindsSheet: View {
    @ObservedObject var model: ExploreSourceViewModel
    let onSelectKind: (ExploreKind) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private let columns = [
        GridItem(.adaptive(minimum: 98), spacing: 8)
    ]

    private var filteredSections: [ExploreKindSection] {
        model.filteredKindSections(matching: searchText)
    }

    var body: some View {
        ReadingNavigationStack {
            VStack(spacing: 0) {
                if model.kinds.count > 12 {
                    searchField
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 10)
                }
                ScrollView {
                    if filteredSections.isEmpty {
                        ReadingUnavailableView(
                            "无匹配分类",
                            systemImage: "magnifyingglass",
                            description: Text("没有找到包含“\(searchText)”的分类。")
                        )
                        .padding(.top, 48)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(filteredSections) { section in
                                VStack(alignment: .leading, spacing: 10) {
                                    if let headerTitle = sectionHeaderTitle(for: section) {
                                        HStack(spacing: 8) {
                                            Capsule()
                                                .fill(ReadingTheme.prismVerticalGradient)
                                                .frame(width: 3, height: 14)
                                                .accessibilityHidden(true)
                                            Text(headerTitle)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(ReadingTheme.ink)
                                            Spacer()
                                            Text("\(section.kinds.count)")
                                                .font(.caption)
                                                .foregroundStyle(ReadingTheme.secondaryInk)
                                        }
                                    }
                                    LazyVGrid(columns: columns, spacing: 8) {
                                        ForEach(section.kinds) { kind in
                                            let isSelected = model.selectedKind?.id == kind.id
                                            Button {
                                                onSelectKind(kind)
                                                dismiss()
                                            } label: {
                                                HStack(spacing: 4) {
                                                    if kind.isBrowserAction {
                                                        Image(systemName: "safari")
                                                            .font(.caption.weight(.medium))
                                                    }
                                                    Text(kind.title)
                                                        .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                                        .lineLimit(1)
                                                        .minimumScaleFactor(0.82)
                                                }
                                                .foregroundStyle(isSelected ? ReadingTheme.onAccent : ReadingTheme.ink)
                                                .frame(maxWidth: .infinity)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 10)
                                                .background(
                                                    isSelected ? ReadingTheme.accentFill : ReadingTheme.surface,
                                                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                )
                                                .overlay {
                                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                        .strokeBorder(
                                                            isSelected ? ReadingTheme.selectionBorder.opacity(0.6) : ReadingTheme.separator,
                                                            lineWidth: 0.65
                                                        )
                                                }
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
                .readingScrollDismissesKeyboard()
            }
            .background(ReadingTheme.canvas)
            .navigationTitle("全部分类（\(model.kinds.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .readingPresentationDetents([.medium, .large])
        .readingPresentationDragIndicator()
    }

    private func sectionHeaderTitle(for section: ExploreKindSection) -> String? {
        if let title = section.title, !title.isEmpty {
            return title
        }
        return filteredSections.count > 1 ? "其他" : nil
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(ReadingTheme.secondaryInk)
                .accessibilityHidden(true)
            TextField("搜索分类…", text: $searchText)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(ReadingTheme.secondaryInk)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(ReadingTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(ReadingTheme.separator, lineWidth: 0.65)
        }
    }
}

private struct ExploreFiltersSheet: View {
    @ObservedObject var model: ExploreSourceViewModel
    @Environment(\.dismiss) private var dismiss

    private var formControls: [ExploreKind] {
        model.interactiveControls.filter { $0.normalizedType == "select" || $0.normalizedType == "text" }
    }

    private var actionControls: [ExploreKind] {
        model.interactiveControls.filter { $0.normalizedType != "select" && $0.normalizedType != "text" }
    }

    var body: some View {
        ReadingNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if model.isExecutingControlAction {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在应用筛选…")
                                .font(.caption)
                                .foregroundStyle(ReadingTheme.secondaryInk)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(ReadingTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if let err = model.controlActionError {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                            Text(err)
                                .font(.caption)
                            Spacer()
                        }
                        .foregroundStyle(.red)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if !formControls.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(formControls.enumerated()), id: \.element.id) { index, control in
                                filterFormRow(for: control)
                                if index < formControls.count - 1 {
                                    Rectangle()
                                        .fill(ReadingTheme.separator)
                                        .frame(height: 0.5)
                                        .padding(.leading, 14)
                                }
                            }
                        }
                        .background(ReadingTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(ReadingTheme.separator, lineWidth: 0.65)
                        }
                    }

                    if !actionControls.isEmpty {
                        VStack(spacing: 10) {
                            ForEach(actionControls) { control in
                                actionControlButton(for: control)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .readingScrollDismissesKeyboard()
            .background(ReadingTheme.canvas)
            .navigationTitle("筛选条件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .readingPresentationDetents([.medium, .large])
        .readingPresentationDragIndicator()
    }

    @ViewBuilder
    private func filterFormRow(for control: ExploreKind) -> some View {
        switch control.normalizedType {
        case "text":
            let textBinding = Binding(
                get: { model.controlValues[control.title] ?? "" },
                set: { model.updateTextControl(control, text: $0) }
            )
            VStack(alignment: .leading, spacing: 8) {
                Text(model.label(for: control))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ReadingTheme.secondaryInk)
                HStack(spacing: 8) {
                    TextField(model.label(for: control), text: textBinding)
                        .font(.subheadline)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit {
                            Task { await model.runControlAction(control) }
                        }
                    if !textBinding.wrappedValue.isEmpty {
                        Button {
                            model.updateTextControl(control, text: "")
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(ReadingTheme.secondaryInk)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(ReadingTheme.groupedCanvas.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        default: // select
            let options = control.nonEmptyChars
            let current = model.value(for: control)
            let isModified = model.isModified(control: control)
            HStack(spacing: 12) {
                Text(model.label(for: control))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(ReadingTheme.ink)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                if !options.isEmpty {
                    Menu {
                        ForEach(options, id: \.self) { option in
                            Button {
                                model.selectOption(option, for: control)
                            } label: {
                                if current == option {
                                    Label(option, systemImage: "checkmark")
                                } else {
                                    Text(option)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(current)
                                .font(.subheadline.weight(isModified ? .medium : .regular))
                                .foregroundStyle(isModified ? ReadingTheme.ink : ReadingTheme.secondaryInk)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(ReadingTheme.secondaryInk)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            isModified ? ReadingTheme.accentSoft : ReadingTheme.groupedCanvas.opacity(0.7),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                    }
                    .disabled(model.isExecutingControlAction)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
    }

    @ViewBuilder
    private func actionControlButton(for control: ExploreKind) -> some View {
        switch control.normalizedType {
        case "toggle":
            Button {
                model.toggleControl(control)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.2.squarepath")
                        .font(.subheadline)
                    Text(model.compactChipTitle(for: control))
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .padding(.horizontal, 14)
                .background(ReadingTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(ReadingTheme.separator, lineWidth: 0.65)
                }
                .foregroundStyle(ReadingTheme.ink)
            }
            .buttonStyle(.plain)
            .disabled(model.isExecutingControlAction)
        default: // button
            Button {
                model.tapButtonControl(control)
            } label: {
                Text(model.label(for: control))
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .padding(.horizontal, 14)
                    .background(ReadingTheme.accentSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(ReadingTheme.separator, lineWidth: 0.65)
                    }
                    .foregroundStyle(ReadingTheme.ink)
            }
            .buttonStyle(.plain)
            .disabled(model.isExecutingControlAction)
        }
    }
}
