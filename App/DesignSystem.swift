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

    // Warm alabaster & deep blue-charcoal obsidian palette
    static let accentSoft = adaptive(0xECE9E4, dark: 0x1D202A)
    static let coral = adaptive(0xDC7F73, dark: 0xEB9589)
    static let paper = Color(red: 0.972, green: 0.956, blue: 0.922)
    static let ink = adaptive(0x18191E, dark: 0xF3F4F7)
    static let secondaryInk = adaptive(0x6D6F78, dark: 0x9CA1AE)
    static let canvas = adaptive(0xF3F1ED, dark: 0x0B0D12)
    static let groupedCanvas = adaptive(0xEBE8E2, dark: 0x131620)
    static let surface = adaptive(0xFDFCFA, dark: 0x171A24)
    static let separator = adaptive(0xE0DDD6, dark: 0x282D3B)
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

/// Refined glass backdrop:
/// - Dark Mode ("深邃暗夜琉璃"): Blue-tinted deep charcoal (#0B0D12) with two ultra-subtle
///   corner glows in deep indigo (#1B2845) and dark violet (#22183A) at ~0.35 opacity.
/// - Light Mode: Clean architectural warm alabaster (#F3F1ED) with restrained tonal depth (zero rainbow).
struct ReadingGlassCanvasBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("themeMode") private var themeMode = "0"

    var body: some View {
        ZStack {
            ReadingTheme.canvas
            if themeMode != "3" {
                let isDark = colorScheme == .dark
                GeometryReader { proxy in
                    let w = proxy.size.width
                    let h = proxy.size.height
                    ZStack {
                        if isDark {
                            // Deep blue-charcoal base (#0B0D12)
                            Color(red: 11.0 / 255.0, green: 13.0 / 255.0, blue: 18.0 / 255.0)

                            // Top-right corner deep indigo glow (#1B2845, opacity ~0.38)
                            Circle()
                                .fill(Color(red: 27.0 / 255.0, green: 40.0 / 255.0, blue: 69.0 / 255.0).opacity(0.42))
                                .frame(width: w * 1.05, height: w * 1.05)
                                .blur(radius: 90)
                                .position(x: w * 0.92, y: h * 0.14)

                            // Bottom-left corner dark twilight violet glow (#22183A, opacity 0.35)
                            Circle()
                                .fill(Color(red: 34.0 / 255.0, green: 24.0 / 255.0, blue: 58.0 / 255.0).opacity(0.35))
                                .frame(width: w * 1.0, height: w * 1.0)
                                .blur(radius: 96)
                                .position(x: w * 0.10, y: h * 0.84)
                        } else {
                            // Serene monochrome warm alabaster — zero rainbow macaron tint
                            LinearGradient(
                                colors: [
                                    Color(red: 0.953, green: 0.945, blue: 0.930),
                                    Color(red: 0.925, green: 0.920, blue: 0.912)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )

                            Circle()
                                .fill(Color(red: 0.87, green: 0.85, blue: 0.82).opacity(0.45))
                                .frame(width: w * 0.95, height: w * 0.95)
                                .blur(radius: 85)
                                .position(x: w * 0.88, y: h * 0.18)

                            Circle()
                                .fill(Color(red: 0.85, green: 0.86, blue: 0.89).opacity(0.40))
                                .frame(width: w * 0.90, height: w * 0.90)
                                .blur(radius: 90)
                                .position(x: w * 0.12, y: h * 0.82)
                        }
                    }
                    .frame(width: w, height: h)
                    .clipped()
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Subtle warm ivory & prism ambient light wash behind top page headers.
struct ReadingAmbientHeaderBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("themeMode") private var themeMode = "0"
    var height: CGFloat = 260

    var body: some View {
        if themeMode != "3" {
            let intensity: Double = colorScheme == .dark ? 0.10 : 0.20
            ZStack {
                RadialGradient(
                    colors: [ReadingTheme.prismPeach.opacity(intensity), .clear],
                    center: UnitPoint(x: 0.14, y: 0.22),
                    startRadius: 10,
                    endRadius: 230
                )
                RadialGradient(
                    colors: [ReadingTheme.prismLavender.opacity(intensity * 0.85), .clear],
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
        let isDark = colorScheme == .dark
        content
            .background {
                ZStack {
                    if layered && !isEInk {
                        // Subtle stacked frosted glass sheet edge echoing layered glass book pages
                        RoundedRectangle(cornerRadius: max(12, cornerRadius - 2), style: .continuous)
                            .fill(.ultraThinMaterial)
                            .overlay {
                                RoundedRectangle(cornerRadius: max(12, cornerRadius - 2), style: .continuous)
                                    .fill(Color.white.opacity(isDark ? 0.04 : 0.30))
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: max(12, cornerRadius - 2), style: .continuous)
                                    .strokeBorder(
                                        Color.white.opacity(isDark ? 0.12 : 0.72),
                                        lineWidth: 0.8
                                    )
                            }
                            .padding(.horizontal, 8)
                            .offset(y: 5)
                    }
                    if isEInk {
                        shape.fill(ReadingTheme.surface)
                    } else {
                        // True translucent frosted glass: real-time blur + light milky frost glaze + specular studio sheen
                        shape
                            .fill(.ultraThinMaterial)
                            .overlay {
                                shape.fill(Color.white.opacity(isDark ? 0.055 : 0.34))
                            }
                            .overlay {
                                shape.fill(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(isDark ? 0.14 : 0.56),
                                            Color.white.opacity(isDark ? 0.03 : 0.12),
                                            Color.white.opacity(0.0),
                                            Color.white.opacity(isDark ? 0.06 : 0.22)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                            }
                    }
                }
            }
            .overlay {
                if isEInk {
                    shape.strokeBorder(ReadingTheme.separator, lineWidth: 0.75)
                } else {
                    ZStack {
                        // Outer bright glass chamfer rim
                        shape.strokeBorder(
                            LinearGradient(
                                colors: prismRim
                                    ? [
                                        Color.white.opacity(isDark ? 0.34 : 0.95),
                                        ReadingTheme.prismLavender.opacity(isDark ? 0.24 : 0.32),
                                        ReadingTheme.prismSky.opacity(isDark ? 0.22 : 0.34),
                                        Color.white.opacity(isDark ? 0.14 : 0.65)
                                    ]
                                    : [
                                        Color.white.opacity(isDark ? 0.28 : 0.94),
                                        Color.white.opacity(isDark ? 0.10 : 0.40),
                                        Color.white.opacity(isDark ? 0.06 : 0.28),
                                        Color.white.opacity(isDark ? 0.16 : 0.62)
                                    ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.15
                        )
                        // Subtle inner glass thickness bevel
                        shape
                            .inset(by: 1.1)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isDark ? 0.10 : 0.45),
                                        Color.clear,
                                        Color.black.opacity(isDark ? 0.28 : 0.045)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.6
                            )
                    }
                }
            }
            .shadow(
                color: isEInk
                    ? .clear
                    : Color(red: 0.20, green: 0.18, blue: 0.26).opacity(isDark ? 0.36 : 0.085),
                radius: layered ? 18 : 14,
                x: 0,
                y: layered ? 9 : 6
            )
            .shadow(
                color: isEInk
                    ? .clear
                    : Color.black.opacity(isDark ? 0.20 : 0.035),
                radius: 2,
                x: 0,
                y: 1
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
        let isDark = colorScheme == .dark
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
                            Circle().fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isDark ? 0.14 : 0.58),
                                        Color.white.opacity(isDark ? 0.04 : 0.24)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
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
                                        Color.white.opacity(isDark ? 0.30 : 0.95),
                                        Color.white.opacity(isDark ? 0.08 : 0.38)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            ),
                        lineWidth: 1.1
                    )
            }
            .shadow(
                color: isEInk ? .clear : Color(red: 0.20, green: 0.18, blue: 0.26).opacity(isDark ? 0.30 : 0.09),
                radius: 10,
                x: 0,
                y: 4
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
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("themeMode") private var themeMode = "0"
    let value: Double

    var body: some View {
        let isEInk = themeMode == "3"
        let isDark = colorScheme == .dark
        GeometryReader { geometry in
            let clamped = min(1, max(0, value))
            Capsule()
                .fill(
                    isEInk
                        ? ReadingTheme.separator
                        : Color.black.opacity(isDark ? 0.32 : 0.075)
                )
                .overlay {
                    if !isEInk {
                        Capsule().strokeBorder(Color.white.opacity(isDark ? 0.10 : 0.55), lineWidth: 0.5)
                    }
                }
                .overlay(alignment: .leading) {
                    if clamped > 0 {
                        Capsule()
                            .fill(
                                isEInk
                                    ? AnyShapeStyle(ReadingTheme.accent)
                                    : AnyShapeStyle(
                                        LinearGradient(
                                            colors: [
                                                ReadingTheme.accent.opacity(isDark ? 0.92 : 0.86),
                                                ReadingTheme.prismDetail.opacity(isDark ? 0.95 : 0.82)
                                            ],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                            )
                            .frame(width: max(5, geometry.size.width * clamped))
                    }
                }
        }
        .frame(height: 4)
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
    var height: CGFloat = 102
    var source: BookSource? = nil
    var cornerRadius: CGFloat? = nil
    var coloredAmbientShadow: Bool = true
    @State private var decodedCover: UIImage?

    static func ambientTint(for title: String) -> Color {
        let style: Int
        switch title {
        case "长夜里的灯": style = 0
        case "群星沉默时": style = 1
        case "山海入梦来": style = 2
        default: style = title.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 4 }
        }
        switch style {
        case 1: return Color(red: 0.36, green: 0.62, blue: 0.78)
        case 2: return Color(red: 0.86, green: 0.56, blue: 0.48)
        case 3: return Color(red: 0.62, green: 0.54, blue: 0.82)
        default: return Color(red: 0.48, green: 0.45, blue: 0.58)
        }
    }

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
        Group {
            if let decodedCover {
                physicalBook(Image(uiImage: decodedCover).resizable().scaledToFill())
            } else if let remoteURL, remoteURL.hasPrefix("data:image/"),
               let comma = remoteURL.firstIndex(of: ","),
               let data = Data(base64Encoded: String(remoteURL[remoteURL.index(after: comma)...])),
               let image = UIImage(data: data) {
                physicalBook(Image(uiImage: image).resizable().scaledToFill())
            } else if let source, source.coverDecodeJs?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
                      let remoteURL, !remoteURL.isEmpty {
                physicalBook(placeholder)
                    .task(id: "\(source.id)|\(remoteURL)") {
                        if let data = try? await ChapterImageLoader().loadCover(remoteURL, source: source),
                           let image = UIImage(data: data) {
                            decodedCover = image
                        }
                    }
            } else {
                AsyncImage(url: remoteURL.flatMap(URL.init(string:))) { phase in
                    if case .success(let image) = phase {
                        physicalBook(image.resizable().scaledToFill())
                    } else {
                        physicalBook(placeholder)
                    }
                }
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }

    private func physicalBook<Cover: View>(_ cover: Cover) -> some View {
        let radius: CGFloat = cornerRadius ?? (width >= 96 ? 7 : 6)
        let isEInk = themeMode == "3"
        let isDark = colorScheme == .dark
        let spineWidth = max(3.5, min(5.5, width * 0.052))

        return ZStack {
            // Colored Ambient Shadow sampled directly from the book's actual cover
            if coloredAmbientShadow && !isEInk {
                cover
                    .frame(width: width * 0.84, height: height * 0.86)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .saturation(isDark ? 1.25 : 1.45)
                    .blur(radius: width >= 85 ? 14 : 9)
                    .opacity(isDark ? 0.56 : 0.42)
                    .offset(y: width >= 85 ? 10 : 6)
                    .allowsHitTesting(false)
            }

            cover
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                // Physical book spine crease along the left edge
                .overlay(alignment: .leading) {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.30), location: 0.0),
                            .init(color: .white.opacity(0.28), location: 0.24),
                            .init(color: .black.opacity(0.26), location: 0.56),
                            .init(color: .white.opacity(0.20), location: 0.78),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: spineWidth)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                }
                // Delicate paper-edge sheen on the right edge
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [.white.opacity(0.22), .white.opacity(0.05)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 0.85)
                        .padding(.vertical, 1)
                }
                // Crisp laminated cover micro-bevel
                .overlay {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    .white.opacity(isDark ? 0.22 : 0.42),
                                    .black.opacity(isDark ? 0.30 : 0.10)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.6
                        )
                }
                // Tight contact shadow directly beneath the book
                .shadow(
                    color: isEInk ? .clear : Color.black.opacity(isDark ? 0.32 : 0.10),
                    radius: 2.5,
                    x: 0,
                    y: 2
                )
        }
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
                let isDark = colorScheme == .dark
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay {
                        Capsule().fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isDark ? 0.10 : 0.52),
                                    Color.white.opacity(isDark ? 0.04 : 0.24)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
            }
        }
        .overlay {
            let isDark = colorScheme == .dark
            Capsule()
                .strokeBorder(
                    isEInk
                        ? AnyShapeStyle(ReadingTheme.separator)
                        : AnyShapeStyle(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isDark ? 0.28 : 0.94),
                                    Color.white.opacity(isDark ? 0.08 : 0.36)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        ),
                    lineWidth: 1.05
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

/// In-memory cover & dominant deep-jewel color cache so crystal book cards
/// tint their bottom frosted glaze with each cover's true rich hue at 120fps.
private final class LiquidGlassCoverEntry: NSObject {
    let image: UIImage
    let deepTint: Color

    init(image: UIImage, deepTint: Color) {
        self.image = image
        self.deepTint = deepTint
    }
}

@MainActor
private enum LiquidGlassCoverCache {
    private static let cache: NSCache<NSString, LiquidGlassCoverEntry> = {
        let value = NSCache<NSString, LiquidGlassCoverEntry>()
        value.countLimit = 120
        return value
    }()

    private static let diskDirectory: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LiquidGlassCovers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static func diskURL(for key: String) -> URL {
        // Stable FNV-1a 64-bit hash for collision-resistant cache filenames across launches
        var hash: UInt64 = 14695981039346656037
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return diskDirectory.appendingPathComponent(String(hash, radix: 16) + ".cover")
    }

    static func entry(for key: String) -> LiquidGlassCoverEntry? {
        if let mem = cache.object(forKey: key as NSString) {
            return mem
        }
        let fileURL = diskURL(for: key)
        guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe),
              let image = UIImage(data: data) else {
            return nil
        }
        let tint = extractDeepJewelColor(from: image)
        let entry = LiquidGlassCoverEntry(image: image, deepTint: tint)
        cache.setObject(entry, forKey: key as NSString)
        return entry
    }

    static func store(_ entry: LiquidGlassCoverEntry, rawData: Data? = nil, for key: String) {
        cache.setObject(entry, forKey: key as NSString)
        guard let rawData else { return }
        let targetURL = diskURL(for: key)
        Task.detached(priority: .utility) {
            try? rawData.write(to: targetURL, options: .atomic)
        }
    }

    nonisolated static func extractDeepJewelColor(from image: UIImage) -> Color {
        guard let cgImage = image.cgImage else {
            return Color(red: 0.08, green: 0.11, blue: 0.18)
        }
        let sampleSize = 10
        var bytes = [UInt8](repeating: 0, count: sampleSize * sampleSize * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &bytes,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return Color(red: 0.08, green: 0.11, blue: 0.18)
        }
        // Focus on the lower 65% of the cover where the progressive frosted glaze lives
        let cropY = Int(Double(cgImage.height) * 0.35)
        let cropRect = CGRect(x: 0, y: cropY, width: cgImage.width, height: max(1, cgImage.height - cropY))
        let targetCG = cgImage.cropping(to: cropRect) ?? cgImage
        context.interpolationQuality = .low
        context.draw(targetCG, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

        var sumR = 0.0
        var sumG = 0.0
        var sumB = 0.0
        var sumWeight = 0.0

        for idx in stride(from: 0, to: bytes.count, by: 4) {
            let a = Double(bytes[idx + 3]) / 255.0
            guard a > 0.15 else { continue }
            let r = min(1.0, (Double(bytes[idx]) / 255.0) / a)
            let g = min(1.0, (Double(bytes[idx + 1]) / 255.0) / a)
            let b = min(1.0, (Double(bytes[idx + 2]) / 255.0) / a)
            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let sat = maxC > 0.001 ? (maxC - minC) / maxC : 0.0
            // Weight saturated pixels higher so white cover margins don't wash out the hue
            let weight = 0.20 + sat * 1.4
            sumR += r * weight
            sumG += g * weight
            sumB += b * weight
            sumWeight += weight
        }

        guard sumWeight > 0.001 else {
            return Color(red: 0.08, green: 0.11, blue: 0.18)
        }
        let uiColor = UIColor(
            red: CGFloat(sumR / sumWeight),
            green: CGFloat(sumG / sumWeight),
            blue: CGFloat(sumB / sumWeight),
            alpha: 1
        )
        var hue: CGFloat = 0
        var sat: CGFloat = 0
        var bri: CGFloat = 0
        var alpha: CGFloat = 0
        uiColor.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)

        let jewelSat = sat > 0.08 ? min(1.0, max(sat * 1.30, 0.46)) : sat
        let jewelBri = min(max(bri * 0.34, 0.11), 0.22)
        return Color(hue: Double(hue), saturation: Double(jewelSat), brightness: Double(jewelBri))
    }
}

/// Monolithic 18pt crystal / liquid-glass book card:
/// - Full-bleed cover filling the entire slab
/// - Bottom 35% progressive blur + cover-extracted deep jewel glaze (translucent colored glass, never muddy black)
/// - Crisp 8pt optical edge refraction + micro RGB chromatic edge + razor-sharp 1pt 45° glass bevel
/// - Subtle diagonal specular glint (`blendMode: .overlay`)
/// - Enlarged blurred matching-cover translucent underglow (`opacity: 0.4`, `blur: 22`)
struct LiquidGlassBookCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("themeMode") private var themeMode = "0"
    let book: Book
    var source: BookSource? = nil
    var columnCount: Int = 3
    @State private var loadedEntry: LiquidGlassCoverEntry?

    private static func makeCacheKey(coverURL: String?, source: BookSource?) -> String {
        let needsDecode = source?.coverDecodeJs?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        return needsDecode ? "\(source?.id ?? "")|\(coverURL ?? "")" : (coverURL ?? "")
    }

    init(book: Book, source: BookSource? = nil, columnCount: Int = 3) {
        self.book = book
        self.source = source
        self.columnCount = columnCount
        if let remoteURL = book.coverUrl, !remoteURL.isEmpty {
            let key = Self.makeCacheKey(coverURL: remoteURL, source: source)
            _loadedEntry = State(initialValue: LiquidGlassCoverCache.entry(for: key))
        } else {
            _loadedEntry = State(initialValue: nil)
        }
    }

    private let cornerRadius: CGFloat = 18
    private var isSpacious: Bool { columnCount <= 2 }
    private var progressValue: Double { BookReadingPresentation.progress(book) }
    private var progressShortLabel: String {
        guard BookReadingPresentation.hasStarted(book) else { return "未读" }
        guard book.totalChapterNum > 0 else { return "阅读中" }
        return "\(Int((progressValue * 100).rounded()))%"
    }

    private var cacheKey: String {
        Self.makeCacheKey(coverURL: book.coverUrl, source: source)
    }

    private var activeDeepTint: Color {
        loadedEntry?.deepTint ?? placeholderDeepJewelTint
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let coverView: AnyView = if let image = loadedEntry?.image {
                AnyView(Image(uiImage: image).resizable().scaledToFill())
            } else {
                AnyView(artisticPlaceholder)
            }
            crystalSlab(cover: coverView, size: size)
        }
        .aspectRatio(0.68, contentMode: .fit)
        .frame(maxWidth: 210)
        .frame(maxWidth: .infinity)
        .task(id: cacheKey) {
            await loadCoverAndPalette()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(book.name)
        .accessibilityValue(BookReadingPresentation.progressLabel(book))
    }

    private func loadCoverAndPalette() async {
        guard let remoteURL = book.coverUrl, !remoteURL.isEmpty else {
            loadedEntry = nil
            return
        }
        if let cached = LiquidGlassCoverCache.entry(for: cacheKey) {
            loadedEntry = cached
            return
        }

        let imageData: Data?
        if remoteURL.hasPrefix("data:image/"),
           let comma = remoteURL.firstIndex(of: ",") {
            imageData = Data(base64Encoded: String(remoteURL[remoteURL.index(after: comma)...]))
        } else if let source, source.coverDecodeJs?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
            imageData = try? await ChapterImageLoader().loadCover(remoteURL, source: source)
        } else if let url = URL(string: remoteURL) {
            imageData = try? await URLSession.shared.data(from: url).0
        } else {
            imageData = nil
        }

        guard !Task.isCancelled, let imageData else { return }
        let decoded: (UIImage, Color)? = await Task.detached(priority: .userInitiated) {
            guard let img = UIImage(data: imageData) else { return nil }
            let tint = LiquidGlassCoverCache.extractDeepJewelColor(from: img)
            return (img, tint)
        }.value

        guard !Task.isCancelled, let (img, tint) = decoded else { return }
        let entry = LiquidGlassCoverEntry(image: img, deepTint: tint)
        LiquidGlassCoverCache.store(entry, rawData: imageData, for: cacheKey)
        loadedEntry = entry
    }

    private func crystalSlab(cover: AnyView, size: CGSize) -> some View {
        let isEInk = themeMode == "3"
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        return ZStack {
            if !isEInk {
                underGlowLayer(cover: cover, size: size, shape: shape)
            }

            ZStack(alignment: .bottom) {
                opticalCoverLayer(cover: cover, size: size, shape: shape, isEInk: isEInk)
                if !isEInk {
                    diagonalSheenOverlay(shape: shape)
                }
                crystalFooterContent
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .overlay(alignment: .topTrailing) {
                updateBadgeOverlay
            }
            .overlay {
                crystalBevelOverlay(shape: shape, isEInk: isEInk)
            }
            .shadow(
                color: isEInk ? .clear : Color.black.opacity(colorScheme == .dark ? 0.42 : 0.14),
                radius: 8,
                x: 0,
                y: 5
            )
        }
        .frame(width: size.width, height: size.height)
    }

    private func underGlowLayer(cover: AnyView, size: CGSize, shape: RoundedRectangle) -> some View {
        cover
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .scaleEffect(1.06)
            .saturation(colorScheme == .dark ? 1.45 : 1.25)
            .blur(radius: 22)
            .opacity(colorScheme == .dark ? 0.46 : 0.36)
            .offset(y: 7)
            .allowsHitTesting(false)
    }

    private func opticalCoverLayer(
        cover: AnyView,
        size: CGSize,
        shape: RoundedRectangle,
        isEInk: Bool
    ) -> some View {
        let deepTint = activeDeepTint
        return ZStack {
            cover
                .frame(width: size.width, height: size.height)

            if !isEInk {
                edgeRefractionAndDispersion(cover: cover, size: size, shape: shape)
                progressiveBottomBlur(cover: cover, size: size)
            }

            // Cover-matched deep jewel glaze (translucent colored glass, never dirty gray-black)
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.48),
                    .init(color: deepTint.opacity(0.42), location: 0.72),
                    .init(color: deepTint.opacity(0.86), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
    }

    @ViewBuilder
    private func edgeRefractionAndDispersion(
        cover: AnyView,
        size: CGSize,
        shape: RoundedRectangle
    ) -> some View {
        // Tightened 8pt crisp optical lens rim (no milky white jelly bloom)
        cover
            .frame(width: size.width, height: size.height)
            .scaleEffect(1.055)
            .mask {
                shape
                    .strokeBorder(.black, lineWidth: 8)
                    .blur(radius: 1.4)
            }
            .allowsHitTesting(false)

        // Razor-fine 4pt RGB micro-dispersion along the crystal facet edge
        cover
            .frame(width: size.width, height: size.height)
            .scaleEffect(1.075)
            .colorMultiply(Color(red: 1.0, green: 0.32, blue: 0.32))
            .blendMode(.plusLighter)
            .opacity(0.14)
            .mask {
                shape
                    .strokeBorder(.black, lineWidth: 4)
                    .blur(radius: 0.7)
            }
            .allowsHitTesting(false)

        cover
            .frame(width: size.width, height: size.height)
            .scaleEffect(1.035)
            .colorMultiply(Color(red: 0.25, green: 0.85, blue: 1.0))
            .blendMode(.plusLighter)
            .opacity(0.14)
            .mask {
                shape
                    .strokeBorder(.black, lineWidth: 4)
                    .blur(radius: 0.7)
            }
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private func progressiveBottomBlur(cover: AnyView, size: CGSize) -> some View {
        cover
            .frame(width: size.width, height: size.height)
            .blur(radius: 5)
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.50),
                        .init(color: .black, location: 0.74),
                        .init(color: .black, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

        cover
            .frame(width: size.width, height: size.height)
            .blur(radius: 13)
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.58),
                        .init(color: .black, location: 0.84),
                        .init(color: .black, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

        cover
            .frame(width: size.width, height: size.height)
            .blur(radius: 22)
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.66),
                        .init(color: .black, location: 0.92),
                        .init(color: .black, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

        Rectangle()
            .fill(.ultraThinMaterial)
            .opacity(0.62)
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.56),
                        .init(color: .black.opacity(0.42), location: 0.76),
                        .init(color: .black.opacity(0.88), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
    }

    private func diagonalSheenOverlay(shape: RoundedRectangle) -> some View {
        // Crisp, restrained diagonal glass reflection glint (never milky)
        LinearGradient(
            stops: [
                .init(color: .white.opacity(0.26), location: 0.0),
                .init(color: .white.opacity(0.08), location: 0.18),
                .init(color: .clear, location: 0.36),
                .init(color: .white.opacity(0.08), location: 0.56),
                .init(color: .clear, location: 0.72),
                .init(color: .white.opacity(0.14), location: 1.0)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .blendMode(.overlay)
        .clipShape(shape)
        .allowsHitTesting(false)
    }

    private var crystalFooterContent: some View {
        VStack(alignment: .leading, spacing: isSpacious ? 7 : 5) {
            Text(book.name)
                .font(.system(size: isSpacious ? 15 : 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: activeDeepTint.opacity(0.75), radius: 4, x: 0, y: 1)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            HStack(spacing: 6) {
                GeometryReader { barGeo in
                    let clamped = min(1, max(0, progressValue))
                    Capsule()
                        .fill(Color.white.opacity(0.24))
                        .overlay(alignment: .leading) {
                            if clamped > 0 {
                                Capsule()
                                    .fill(Color.white.opacity(0.95))
                                    .frame(width: max(3, barGeo.size.width * clamped))
                                    .shadow(color: .white.opacity(0.45), radius: 2.5, x: 0, y: 0)
                            }
                        }
                }
                .frame(height: isSpacious ? 3 : 2.5)

                Text(progressShortLabel)
                    .font(.system(size: isSpacious ? 10.5 : 9.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.90))
                    .fixedSize()
            }
        }
        .padding(.horizontal, isSpacious ? 13 : 10)
        .padding(.bottom, isSpacious ? 12 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var updateBadgeOverlay: some View {
        if book.lastCheckCount > 0 {
            Text("+\(book.lastCheckCount)")
                .font(.system(size: isSpacious ? 10 : 9, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, isSpacious ? 7 : 5.5)
                .padding(.vertical, 2.5)
                .background {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay {
                            Capsule().fill(ReadingTheme.coral.opacity(0.84))
                        }
                }
                .overlay {
                    Capsule().strokeBorder(Color.white.opacity(0.78), lineWidth: 0.7)
                }
                .padding(isSpacious ? 9 : 7)
                .accessibilityLabel("更新 \(book.lastCheckCount) 章")
        }
    }

    @ViewBuilder
    private func crystalBevelOverlay(shape: RoundedRectangle, isEInk: Bool) -> some View {
        if isEInk {
            shape.strokeBorder(ReadingTheme.separator, lineWidth: 1)
        } else {
            ZStack {
                // Hard, crisp 1pt cut-crystal specular edge (steep falloff, zero pillow softness)
                shape.strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(0.90), location: 0.0),
                            .init(color: .white.opacity(0.18), location: 0.22),
                            .init(color: .clear, location: 0.50),
                            .init(color: .white.opacity(0.12), location: 0.80),
                            .init(color: .white.opacity(0.50), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )
                // Subtle hairline inner facet catch only at the top-left corner
                shape
                    .inset(by: 1.0)
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: .white.opacity(0.24), location: 0.0),
                                .init(color: .clear, location: 0.24),
                                .init(color: .clear, location: 0.84),
                                .init(color: .white.opacity(0.10), location: 1.0)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.5
                    )
            }
            .allowsHitTesting(false)
        }
    }

    private var coverStyle: Int {
        switch book.name {
        case "长夜里的灯": 0
        case "群星沉默时": 1
        case "山海入梦来": 2
        default: book.name.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 4 }
        }
    }

    private var placeholderDeepJewelTint: Color {
        switch coverStyle {
        case 1: Color(red: 0.04, green: 0.13, blue: 0.24) // deep royal indigo
        case 2: Color(red: 0.26, green: 0.09, blue: 0.08) // deep crimson-mahogany
        case 3: Color(red: 0.13, green: 0.08, blue: 0.24) // deep amethyst
        default: Color(red: 0.08, green: 0.07, blue: 0.16) // deep starlight obsidian-indigo
        }
    }

    /// Gallery-grade full-bleed art placeholder (without duplicated bottom title text).
    private var artisticPlaceholder: some View {
        ZStack {
            Group {
                switch coverStyle {
                case 1:
                    LinearGradient(
                        colors: [
                            Color(red: 0.19, green: 0.34, blue: 0.50),
                            Color(red: 0.28, green: 0.45, blue: 0.58),
                            Color(red: 0.12, green: 0.21, blue: 0.32)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                case 2:
                    LinearGradient(
                        colors: [
                            Color(red: 0.82, green: 0.50, blue: 0.42),
                            Color(red: 0.71, green: 0.42, blue: 0.40),
                            Color(red: 0.46, green: 0.26, blue: 0.31)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                case 3:
                    LinearGradient(
                        colors: [
                            Color(red: 0.43, green: 0.35, blue: 0.60),
                            Color(red: 0.31, green: 0.27, blue: 0.48),
                            Color(red: 0.19, green: 0.16, blue: 0.31)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                default:
                    LinearGradient(
                        colors: [
                            Color(red: 0.16, green: 0.16, blue: 0.25),
                            Color(red: 0.24, green: 0.21, blue: 0.33),
                            Color(red: 0.10, green: 0.10, blue: 0.17)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            Canvas { context, size in
                if coverStyle == 0 {
                    let glow = CGRect(x: size.width * 0.44, y: size.height * 0.12, width: size.width * 0.42, height: size.width * 0.42)
                    context.fill(Path(ellipseIn: glow), with: .color(Color(red: 0.98, green: 0.92, blue: 0.80).opacity(0.14)))
                    let moon = CGRect(x: size.width * 0.55, y: size.height * 0.17, width: size.width * 0.20, height: size.width * 0.20)
                    context.fill(Path(ellipseIn: moon), with: .color(Color(red: 0.98, green: 0.94, blue: 0.85)))
                } else if coverStyle == 1 {
                    let normalized: [CGPoint] = [
                        CGPoint(x: 0.16, y: 0.22), CGPoint(x: 0.42, y: 0.14), CGPoint(x: 0.66, y: 0.26),
                        CGPoint(x: 0.84, y: 0.17), CGPoint(x: 0.72, y: 0.44), CGPoint(x: 0.32, y: 0.48)
                    ]
                    let pts = normalized.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
                    var line = Path()
                    line.addLines(pts)
                    context.stroke(line, with: .color(.white.opacity(0.32)), lineWidth: 0.8)
                    for p in pts {
                        context.fill(Path(ellipseIn: CGRect(x: p.x - 1.5, y: p.y - 1.5, width: 3, height: 3)), with: .color(.white.opacity(0.88)))
                    }
                } else if coverStyle == 3 {
                    let ring = CGRect(x: size.width * 0.22, y: size.height * 0.18, width: size.width * 0.56, height: size.width * 0.56)
                    context.stroke(Path(ellipseIn: ring), with: .color(.white.opacity(0.28)), lineWidth: 1.0)
                    context.fill(Path(ellipseIn: ring.insetBy(dx: size.width * 0.08, dy: size.width * 0.08)), with: .color(.white.opacity(0.16)))
                } else {
                    let arch = CGRect(x: size.width * 0.20, y: size.height * 0.18, width: size.width * 0.60, height: size.height * 0.46)
                    context.fill(Path(roundedRect: arch, cornerRadius: size.width * 0.30), with: .color(Color(red: 1.0, green: 0.92, blue: 0.84).opacity(0.26)))
                }
                for index in 0..<3 {
                    var wave = Path()
                    let baseline = size.height * (0.56 + CGFloat(index) * 0.085)
                    wave.move(to: CGPoint(x: 0, y: baseline))
                    wave.addCurve(
                        to: CGPoint(x: size.width, y: baseline + 10),
                        control1: CGPoint(x: size.width * 0.32, y: baseline + 20),
                        control2: CGPoint(x: size.width * 0.65, y: baseline - 22)
                    )
                    context.stroke(wave, with: .color(.white.opacity(0.22)), lineWidth: 0.9)
                }
            }
        }
    }
}
