import SwiftUI

struct ReadingUnavailableView<Label: View, Description: View, Actions: View>: View {
    private let label: Label
    private let description: Description
    private let actions: Actions

    init(
        @ViewBuilder label: () -> Label,
        @ViewBuilder description: () -> Description,
        @ViewBuilder actions: () -> Actions
    ) {
        self.label = label()
        self.description = description()
        self.actions = actions()
    }

    var body: some View {
        if #available(iOS 17.0, *), !ReadingCompatibility.usesLegacyUI {
            ContentUnavailableView {
                label
            } description: {
                description
            } actions: {
                actions
            }
        } else {
            VStack(spacing: 12) {
                label.labelStyle(ReadingUnavailableLabelStyle())
                description
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                actions.padding(.top, 4)
            }
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

extension ReadingUnavailableView where Label == SwiftUI.Label<Text, Image>, Description == Text?, Actions == EmptyView {
    init(_ title: String, systemImage: String, description: Text? = nil) {
        self.init {
            SwiftUI.Label(title, systemImage: systemImage)
        } description: {
            description
        } actions: {
            EmptyView()
        }
    }

    @ViewBuilder
    static func search(text: String) -> some View {
        if #available(iOS 17.0, *), !ReadingCompatibility.usesLegacyUI {
            ContentUnavailableView.search(text: text)
        } else {
            ReadingUnavailableView(
                "无搜索结果",
                systemImage: "magnifyingglass",
                description: Text("没有找到与“\(text)”相关的内容，请尝试其他关键词。")
            )
        }
    }
}

private struct ReadingUnavailableLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 12) {
            configuration.icon
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            configuration.title.font(.title2.bold())
        }
    }
}

extension View {
    /// Keep filled controls dark in both appearances, independently of icon tint.
    func readingProminentButtonStyle() -> some View {
        buttonStyle(.borderedProminent)
            .tint(ReadingTheme.accentFill)
            .foregroundStyle(ReadingTheme.onAccent)
    }

    func readingSecondaryButtonStyle() -> some View {
        buttonStyle(.bordered)
            .tint(ReadingTheme.accentFill)
            .foregroundStyle(ReadingTheme.accent)
    }

    @ViewBuilder
    func readingChoiceButtonStyle(isSelected: Bool) -> some View {
        if isSelected {
            readingProminentButtonStyle()
                .accessibilityAddTraits(.isSelected)
        } else {
            readingSecondaryButtonStyle()
        }
    }

    func readingSearchable(text: Binding<String>, isPresented: Binding<Bool>, prompt: String) -> some View {
        modifier(ReadingSearchModifier(text: text, isPresented: isPresented, prompt: prompt))
    }

    @ViewBuilder
    func readingListTopMargin(_ margin: CGFloat) -> some View {
        if #available(iOS 17.0, *), !ReadingCompatibility.usesLegacyUI {
            contentMargins(.top, margin, for: .scrollContent)
        } else {
            self
        }
    }

    func readingFrostedGlass(
        cornerRadius: CGFloat = 20,
        prismRim: Bool = false,
        layered: Bool = false
    ) -> some View {
        modifier(ReadingFrostedGlassModifier(
            cornerRadius: cornerRadius,
            prismRim: prismRim,
            layered: layered
        ))
    }
}

private struct ReadingSearchModifier: ViewModifier {
    @Binding var text: String
    @Binding var isPresented: Bool
    let prompt: String
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *), !ReadingCompatibility.usesLegacyUI {
            content.searchable(text: $text, isPresented: $isPresented, prompt: prompt)
        } else {
            content
                .safeAreaInset(edge: .top, spacing: 0) {
                    HStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            TextField(prompt, text: $text)
                                .focused($isFocused)
                                .textInputAutocapitalization(.never)
                                .disableAutocorrection(true)
                                .submitLabel(.search)
                            if !text.isEmpty {
                                Button {
                                    text = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .accessibilityLabel("清除搜索")
                            }
                        }
                        .padding(10)
                        .background(ReadingTheme.groupedCanvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        if isFocused {
                            Button("取消") {
                                text = ""
                                isFocused = false
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(ReadingTheme.canvas)
                }
                .onAppear { isFocused = isPresented }
                .onChange(of: isPresented) { isFocused = $0 }
                .onChange(of: isFocused) { isPresented = $0 }
        }
    }
}

enum ReadingTheme {
    // Primary obsidian ink & controls (high contrast, dark fill preserved in both appearances)
    static let accentUIColor = adaptiveUIColor(0x1E1B24, dark: 0xE6E2EE)
    static let accent = Color(uiColor: accentUIColor)
    static let accentFill = adaptive(0x1E1B24, dark: 0x312C3D)
    static let emphasisSurface = adaptive(0x1B1822, dark: 0x1E1B27)
    static let selectionBorder = adaptive(0x363044, dark: 0x7E7494)
    static let toggleTint = adaptive(0x52AE97, dark: 0x62C3AA)

    // Warm ivory & frosted glass palette inspired by the app icon
    static let accentSoft = adaptive(0xF1ECE5, dark: 0x282631)
    static let coral = adaptive(0xDC7F73, dark: 0xEB9589)
    static let paper = Color(red: 0.972, green: 0.956, blue: 0.922)
    static let ink = adaptive(0x1B191F, dark: 0xF4F1EC)
    static let secondaryInk = adaptive(0x7B7780, dark: 0xA49FA9)
    static let canvas = adaptive(0xFAF8F4, dark: 0x121116)
    static let groupedCanvas = adaptive(0xF3EFE9, dark: 0x1A1920)
    static let surface = adaptive(0xFFFDFA, dark: 0x22202A)
    static let separator = adaptive(0xE8E2D9, dark: 0x34313E)
    static let onAccent = Color.white

    // Iridescent holographic prism accents sampled from the app icon's glass pages & bookmark
    static let prismPeach = adaptive(0xF09B90, dark: 0xE8958A)
    static let prismLavender = adaptive(0xBE92EE, dark: 0xB88CE8)
    static let prismSky = adaptive(0x79CDE0, dark: 0x72C7DA)
    static let prismMint = adaptive(0x84DBCB, dark: 0x78D0C0)
    static let prismChampagne = adaptive(0xE0C5A2, dark: 0xCFAF8A)
    static let prismDetail = adaptive(0x9A86B5, dark: 0xBDAAD6)

    static let glassHighlight = adaptive(0xFFFFFF, dark: 0xFFFFFF)

    static var prismGradient: LinearGradient {
        LinearGradient(
            colors: [prismPeach, prismLavender, prismSky, prismMint, prismChampagne],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    static var prismVerticalGradient: LinearGradient {
        LinearGradient(
            colors: [prismPeach, prismLavender, prismSky, prismMint],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static var prismDiagonalGradient: LinearGradient {
        LinearGradient(
            colors: [prismPeach, prismLavender, prismSky, prismChampagne],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var prismBorderGradient: LinearGradient {
        LinearGradient(
            colors: [
                prismPeach.opacity(0.55),
                prismLavender.opacity(0.45),
                prismSky.opacity(0.45),
                prismChampagne.opacity(0.50)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var prismSubtleBorderGradient: LinearGradient {
        LinearGradient(
            colors: [
                prismPeach.opacity(0.28),
                prismLavender.opacity(0.24),
                prismSky.opacity(0.26),
                prismChampagne.opacity(0.26)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var obsidianHeroGradient: LinearGradient {
        LinearGradient(
            colors: [
                adaptive(0x1B1822, dark: 0x1D1A26),
                adaptive(0x252130, dark: 0x262232),
                adaptive(0x18151F, dark: 0x1A1722)
            ],
            startPoint: .bottomLeading,
            endPoint: .topTrailing
        )
    }

    static func prismTint(for index: Int) -> Color {
        switch abs(index) % 5 {
        case 0: prismPeach
        case 1: prismLavender
        case 2: prismSky
        case 3: prismMint
        default: prismChampagne
        }
    }

    private static func adaptive(_ light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: adaptiveUIColor(light, dark: dark))
    }

    private static func adaptiveUIColor(_ light: UInt32, dark: UInt32) -> UIColor {
        UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xff) / 255,
                green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255,
                alpha: 1
            )
        }
    }
}

/// Delicate holographic bookmark ribbon echoing the app icon's signature motif.
struct PrismBookmarkRibbon: View {
    @AppStorage("themeMode") private var themeMode = "0"
    var width: CGFloat = 14
    var height: CGFloat = 24

    var body: some View {
        let isEInk = themeMode == "3"
        PrismBookmarkShape()
            .fill(
                isEInk
                    ? AnyShapeStyle(ReadingTheme.accent)
                    : AnyShapeStyle(
                        LinearGradient(
                            colors: [
                                ReadingTheme.prismPeach,
                                ReadingTheme.prismLavender,
                                ReadingTheme.prismSky,
                                ReadingTheme.prismMint
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay {
                if !isEInk {
                    PrismBookmarkShape()
                        .fill(
                            LinearGradient(
                                colors: [.white.opacity(0.55), .white.opacity(0.0), .white.opacity(0.22)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    PrismBookmarkShape()
                        .strokeBorder(.white.opacity(0.55), lineWidth: 0.6)
                }
            }
            .frame(width: width, height: height)
            .shadow(color: isEInk ? .clear : ReadingTheme.prismLavender.opacity(0.28), radius: 5, x: 0, y: 3)
            .accessibilityHidden(true)
    }
}

private struct PrismBookmarkShape: InsettableShape {
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        path.addLine(to: CGPoint(x: r.midX, y: r.maxY - r.width * 0.42))
        path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

/// Subtle warm ivory & prism ambient light wash behind top page headers.
struct ReadingAmbientHeaderBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("themeMode") private var themeMode = "0"
    var height: CGFloat = 260

    var body: some View {
        if themeMode != "3" {
            let intensity: Double = colorScheme == .dark ? 0.085 : 0.14
            ZStack {
                RadialGradient(
                    colors: [ReadingTheme.prismPeach.opacity(intensity), .clear],
                    center: UnitPoint(x: 0.14, y: 0.22),
                    startRadius: 10,
                    endRadius: 230
                )
                RadialGradient(
                    colors: [ReadingTheme.prismLavender.opacity(intensity * 0.9), .clear],
                    center: UnitPoint(x: 0.52, y: 0.16),
                    startRadius: 8,
                    endRadius: 210
                )
                RadialGradient(
                    colors: [ReadingTheme.prismSky.opacity(intensity * 0.95), .clear],
                    center: UnitPoint(x: 0.88, y: 0.24),
                    startRadius: 10,
                    endRadius: 220
                )
            }
            .frame(height: height)
            .mask(
                LinearGradient(
                    colors: [.black, .black.opacity(0.5), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct ReadingFrostedGlassModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("themeMode") private var themeMode = "0"
    let cornerRadius: CGFloat
    let prismRim: Bool
    let layered: Bool

    private var isEInk: Bool { themeMode == "3" }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    if layered && !isEInk {
                        RoundedRectangle(cornerRadius: max(12, cornerRadius - 2), style: .continuous)
                            .fill(ReadingTheme.surface.opacity(colorScheme == .dark ? 0.5 : 0.72))
                            .overlay {
                                RoundedRectangle(cornerRadius: max(12, cornerRadius - 2), style: .continuous)
                                    .strokeBorder(ReadingTheme.separator.opacity(0.45), lineWidth: 0.6)
                            }
                            .padding(.horizontal, 10)
                            .offset(y: 6)
                    }
                    if isEInk {
                        shape.fill(ReadingTheme.surface)
                    } else {
                        shape
                            .fill(.ultraThinMaterial)
                            .overlay {
                                shape.fill(ReadingTheme.surface.opacity(colorScheme == .dark ? 0.78 : 0.84))
                            }
                            .overlay {
                                if prismRim {
                                    shape.fill(
                                        LinearGradient(
                                            colors: [
                                                ReadingTheme.prismPeach.opacity(colorScheme == .dark ? 0.045 : 0.055),
                                                ReadingTheme.prismLavender.opacity(colorScheme == .dark ? 0.035 : 0.045),
                                                ReadingTheme.prismSky.opacity(colorScheme == .dark ? 0.04 : 0.05)
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                }
                            }
                    }
                }
            }
            .overlay {
                if isEInk {
                    shape.strokeBorder(ReadingTheme.separator, lineWidth: 0.75)
                } else if prismRim {
                    shape.strokeBorder(ReadingTheme.prismBorderGradient, lineWidth: 1)
                } else {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.14 : 0.88),
                                ReadingTheme.separator.opacity(colorScheme == .dark ? 0.45 : 0.55)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                }
            }
            .shadow(
                color: isEInk
                    ? .clear
                    : Color.black.opacity(colorScheme == .dark ? 0.26 : 0.048),
                radius: layered ? 16 : 12,
                x: 0,
                y: layered ? 8 : 5
            )
    }
}

struct ReadingPageHeader<Actions: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 16) {
                Text(title)
                    .font(.largeTitle.bold())
                    .foregroundStyle(ReadingTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                HStack(spacing: 10) { actions }
            }
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(ReadingTheme.secondaryInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 26)
    }
}

struct ReadingToolbarIcon: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("themeMode") private var themeMode = "0"
    let systemName: String

    var body: some View {
        let isEInk = themeMode == "3"
        Image(systemName: systemName)
            .font(.system(size: 18, weight: .regular))
            .foregroundStyle(ReadingTheme.accent)
            .frame(width: 44, height: 44)
            .background {
                if isEInk {
                    Circle().fill(ReadingTheme.groupedCanvas)
                } else {
                    Circle()
                        .fill(.ultraThinMaterial)
                        .overlay {
                            Circle().fill(ReadingTheme.surface.opacity(colorScheme == .dark ? 0.72 : 0.80))
                        }
                }
            }
            .overlay {
                Circle()
                    .strokeBorder(
                        isEInk
                            ? AnyShapeStyle(ReadingTheme.separator)
                            : AnyShapeStyle(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(colorScheme == .dark ? 0.16 : 0.90),
                                        ReadingTheme.separator.opacity(0.6)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            ),
                        lineWidth: 0.75
                    )
            }
            .shadow(
                color: isEInk ? .clear : Color.black.opacity(colorScheme == .dark ? 0.22 : 0.05),
                radius: 8,
                x: 0,
                y: 3
            )
            .accessibilityHidden(true)
    }
}

enum BookReadingPresentation {
    static func hasStarted(_ book: Book) -> Bool {
        book.durChapterIndex > 0 || book.durChapterPos > 0 || book.durChapterTime > 0
    }

    static func progress(_ book: Book) -> Double {
        guard hasStarted(book), book.totalChapterNum > 0 else { return 0 }
        return min(1, max(0, Double(book.durChapterIndex + 1) / Double(book.totalChapterNum)))
    }

    static func position(_ book: Book) -> String {
        if let title = book.durChapterTitle, !title.isEmpty { return title }
        guard hasStarted(book) else { return "尚未阅读" }
        return book.totalChapterNum > 0
            ? "第\(book.durChapterIndex + 1)章 · 共\(book.totalChapterNum)章"
            : "已读至第\(book.durChapterIndex + 1)章"
    }

    static func progressLabel(_ book: Book) -> String {
        guard hasStarted(book) else { return "尚未阅读" }
        guard book.totalChapterNum > 0 else { return position(book) }
        return "已读\(Int((progress(book) * 100).rounded()))%"
    }
}

struct ReadingProgressLine: View {
    @AppStorage("themeMode") private var themeMode = "0"
    let value: Double

    var body: some View {
        let isEInk = themeMode == "3"
        GeometryReader { geometry in
            let clamped = min(1, max(0, value))
            Capsule()
                .fill(ReadingTheme.separator.opacity(0.75))
                .overlay(alignment: .leading) {
                    if clamped > 0 {
                        Capsule()
                            .fill(isEInk ? AnyShapeStyle(ReadingTheme.accent) : AnyShapeStyle(ReadingTheme.prismGradient))
                            .frame(width: max(4, geometry.size.width * clamped))
                    }
                }
        }
        .frame(height: 3.5)
        .accessibilityHidden(true)
    }
}

struct BookCoverArtwork: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("themeMode") private var themeMode = "0"
    let title: String
    var author: String = ""
    var remoteURL: String?
    var width: CGFloat = 68
    var height: CGFloat = 96

    private var coverStyle: Int {
        switch title {
        case "长夜里的灯": 0
        case "群星沉默时": 1
        case "山海入梦来": 2
        default: title.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 4 }
        }
    }

    private var coverGradient: LinearGradient {
        switch coverStyle {
        case 1:
            LinearGradient(
                colors: [Color(red: 0.24, green: 0.36, blue: 0.47), Color(red: 0.16, green: 0.25, blue: 0.34)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case 2:
            LinearGradient(
                colors: [Color(red: 0.74, green: 0.47, blue: 0.41), Color(red: 0.56, green: 0.34, blue: 0.32)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case 3:
            LinearGradient(
                colors: [Color(red: 0.37, green: 0.32, blue: 0.48), Color(red: 0.24, green: 0.21, blue: 0.34)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        default:
            LinearGradient(
                colors: [Color(red: 0.18, green: 0.17, blue: 0.22), Color(red: 0.11, green: 0.11, blue: 0.15)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    var body: some View {
        let radius: CGFloat = width >= 80 ? 8 : 6
        let isEInk = themeMode == "3"
        Group {
            if let remoteURL, remoteURL.hasPrefix("data:image/"),
               let comma = remoteURL.firstIndex(of: ","),
               let data = Data(base64Encoded: String(remoteURL[remoteURL.index(after: comma)...])),
               let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                AsyncImage(url: remoteURL.flatMap(URL.init(string:))) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        placeholder
                    }
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        // Subtle spine groove on left edge
        .overlay(alignment: .leading) {
            HStack(spacing: 0) {
                Rectangle().fill(.black.opacity(0.18)).frame(width: max(2, width * 0.035))
                Rectangle().fill(.white.opacity(0.18)).frame(width: 0.75)
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        // Subtle translucent page-sheen highlight on top/right rim
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.32), .black.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.65
                )
        }
        .shadow(
            color: isEInk ? .clear : Color.black.opacity(colorScheme == .dark ? 0.34 : 0.11),
            radius: width >= 80 ? 10 : 6,
            x: 0,
            y: width >= 80 ? 5 : 3
        )
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack(alignment: .topLeading) {
            coverGradient
            Canvas { context, size in
                drawArtwork(context: context, size: size)
            }
            VStack(alignment: .leading, spacing: width * 0.10) {
                Text(coverStyle == 0 ? title.map(String.init).joined(separator: "\n") : title)
                    .font(.system(size: max(9, width * (coverStyle == 0 ? 0.16 : 0.18)), weight: .medium, design: .serif))
                    .lineLimit(coverStyle == 0 ? 7 : 4)
                    .minimumScaleFactor(0.65)
                    .frame(maxWidth: coverStyle == 0 ? width * 0.34 : .infinity, alignment: .leading)
                if !author.isEmpty, width >= 50 {
                    Text(author)
                        .font(.system(size: max(7, width * 0.095)))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white.opacity(0.95))
            .padding(width * 0.15)
            .padding(.top, coverStyle == 1 ? height * 0.33 : 0)
        }
    }

    private func drawArtwork(context: GraphicsContext, size: CGSize) {
        if coverStyle == 0 {
            let moon = CGRect(x: size.width * 0.66, y: size.height * 0.17, width: size.width * 0.18, height: size.width * 0.18)
            context.fill(Path(ellipseIn: moon), with: .color(Color(red: 0.94, green: 0.91, blue: 0.85)))
        } else if coverStyle == 1 {
            let normalizedPoints: [CGPoint] = [
                .init(x: 0.12, y: 0.19), .init(x: 0.39, y: 0.11), .init(x: 0.62, y: 0.22),
                .init(x: 0.88, y: 0.13), .init(x: 0.76, y: 0.42), .init(x: 0.33, y: 0.48)
            ]
            let points = normalizedPoints.map { point in
                CGPoint(x: point.x * size.width, y: point.y * size.height)
            }
            var constellation = Path()
            constellation.addLines(points)
            context.stroke(constellation, with: .color(.white.opacity(0.24)), lineWidth: 0.6)
            for point in points {
                context.fill(Path(ellipseIn: CGRect(x: point.x, y: point.y, width: 1.6, height: 1.6)), with: .color(.white.opacity(0.76)))
            }
        } else if coverStyle == 3 {
            let ring = CGRect(x: size.width * 0.30, y: size.height * 0.46, width: size.width * 0.52, height: size.width * 0.52)
            context.stroke(Path(ellipseIn: ring), with: .color(.white.opacity(0.22)), lineWidth: 0.8)
            let inner = ring.insetBy(dx: size.width * 0.08, dy: size.width * 0.08)
            context.fill(Path(ellipseIn: inner), with: .color(.white.opacity(0.14)))
        } else {
            let arch = CGRect(x: size.width * 0.28, y: size.height * 0.40, width: size.width * 0.58, height: size.height * 0.48)
            context.fill(Path(roundedRect: arch, cornerRadius: size.width * 0.29), with: .color(.white.opacity(0.22)))
        }
        for index in 0..<3 {
            var horizon = Path()
            let baseline = size.height * (0.78 + CGFloat(index) * 0.065)
            horizon.move(to: CGPoint(x: 0, y: baseline))
            horizon.addCurve(
                to: CGPoint(x: size.width, y: baseline + 8),
                control1: CGPoint(x: size.width * 0.3, y: baseline + 18),
                control2: CGPoint(x: size.width * 0.6, y: baseline - 20)
            )
            context.stroke(horizon, with: .color(.white.opacity(0.18)), lineWidth: 0.7)
        }
    }
}

struct ReadingCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(20)
            .readingFrostedGlass(cornerRadius: 20)
    }
}

struct StatusPill: View {
    let text: String
    var color: Color = ReadingTheme.accent
    var systemImage: String?

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(ReadingTheme.accentSoft.opacity(0.85), in: Capsule())
        .overlay {
            Capsule().strokeBorder(ReadingTheme.separator.opacity(0.55), lineWidth: 0.5)
        }
    }
}

/// A persistent search field for management pages, including their empty states.
struct ReadingPillSearchField: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("themeMode") private var themeMode = "0"
    let placeholder: String
    @Binding var text: String

    var body: some View {
        let isEInk = themeMode == "3"
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(ReadingTheme.secondaryInk)
                .accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .font(.system(size: 16))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("清除搜索")
                .frame(minWidth: 28, minHeight: 28)
            }
        }
        .foregroundStyle(ReadingTheme.ink)
        .padding(.horizontal, 18)
        .frame(minHeight: 44)
        .background {
            if isEInk {
                Capsule().fill(ReadingTheme.accentSoft)
            } else {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay {
                        Capsule().fill(ReadingTheme.surface.opacity(colorScheme == .dark ? 0.72 : 0.82))
                    }
            }
        }
        .overlay {
            Capsule()
                .strokeBorder(
                    isEInk
                        ? AnyShapeStyle(ReadingTheme.separator)
                        : AnyShapeStyle(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(colorScheme == .dark ? 0.14 : 0.88),
                                    ReadingTheme.separator.opacity(0.65)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        ),
                    lineWidth: 0.75
                )
        }
        .shadow(
            color: isEInk ? .clear : Color.black.opacity(colorScheme == .dark ? 0.18 : 0.035),
            radius: 8,
            x: 0,
            y: 3
        )
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }
}

struct ReadingIllustratedEmptyState<Actions: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let artwork: String
    let title: String
    let message: String
    var bottomBalance: CGFloat = 88
    @ViewBuilder var actions: Actions

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    ZStack {
                        if colorScheme == .light {
                            Ellipse()
                                .fill(ReadingTheme.prismGradient.opacity(0.14))
                                .frame(width: 140, height: 34)
                                .blur(radius: 18)
                                .offset(y: 44)
                        }
                        Image(artwork)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 176, height: 134)
                            .opacity(colorScheme == .dark ? 0.88 : 1)
                    }
                    .accessibilityHidden(true)
                    Text(title)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(ReadingTheme.ink)
                        .padding(.top, 16)
                        .accessibilityAddTraits(.isHeader)
                    Text(message)
                        .font(.system(size: 14))
                        .foregroundStyle(ReadingTheme.secondaryInk)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                    actions
                }
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, bottomBalance + 24)
                .frame(maxWidth: .infinity)
                .frame(minHeight: geometry.size.height)
            }
            .readingScrollDismissesKeyboard()
        }
    }
}

struct ReadingSoftCard<Content: View>: View {
    var prismRim: Bool = false
    var layered: Bool = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .readingFrostedGlass(cornerRadius: 20, prismRim: prismRim, layered: layered)
    }
}
