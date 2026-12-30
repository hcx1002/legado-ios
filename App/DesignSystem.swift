import ImageIO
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
        cornerRadius: CGFloat = 16
    ) -> some View {
        modifier(ReadingCardSurfaceModifier(cornerRadius: cornerRadius))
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

/// Clean solid canvas backdrop (zero multi-layer gradients or live blur passes).
struct ReadingGlassCanvasBackdrop: View {
    var body: some View {
        ReadingTheme.canvas
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct ReadingCardSurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("themeMode") private var themeMode = "0"
    let cornerRadius: CGFloat

    private var isEInk: Bool { themeMode == "3" }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let borderOpacity = isEInk ? 1.0 : (colorScheme == .dark ? 0.85 : 0.7)
        content
            .background(ReadingTheme.surface, in: shape)
            .overlay {
                shape.strokeBorder(
                    ReadingTheme.separator.opacity(borderOpacity),
                    lineWidth: isEInk ? 0.75 : 0.5
                )
            }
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
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 17, weight: .regular))
            .foregroundStyle(ReadingTheme.accent)
            .frame(width: 42, height: 42)
            .background(ReadingTheme.surface, in: Circle())
            .overlay {
                Circle().strokeBorder(ReadingTheme.separator.opacity(0.8), lineWidth: 0.5)
            }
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
    let value: Double

    var body: some View {
        let clamped = min(1, max(0, value))
        Capsule()
            .fill(ReadingTheme.separator.opacity(0.65))
            .overlay(alignment: .leading) {
                if clamped > 0 {
                    Capsule()
                        .fill(ReadingTheme.accent)
                        .scaleEffect(x: max(0.03, clamped), y: 1, anchor: .leading)
                }
            }
            .frame(height: 4)
            .accessibilityHidden(true)
    }
}

/// Fast hardware-downsampled book cover cache (memory + disk).
/// Uses ImageIO thumbnailing completely off the main thread with zero CoreImage blur overhead.
@MainActor
private enum BookCoverImageCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let value = NSCache<NSString, UIImage>()
        value.countLimit = 180
        value.totalCostLimit = 48 * 1024 * 1024
        return value
    }()

    nonisolated private static let diskDirectory: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BookCovers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    nonisolated static func diskURL(for key: String) -> URL {
        var hash: UInt64 = 14695981039346656037
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return diskDirectory.appendingPathComponent(String(hash, radix: 16) + ".img")
    }

    static func cacheKey(coverURL: String?, source: BookSource?) -> String {
        guard let coverURL, !coverURL.isEmpty else { return "" }
        let needsDecode = source?.coverDecodeJs?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        return needsDecode ? "\(source?.id ?? "")|\(coverURL)" : coverURL
    }

    private static func memoryKey(for key: String, maxPixelSize: Int) -> NSString {
        "\(key)|\(maxPixelSize)" as NSString
    }

    static func memoryImage(for key: String, maxPixelSize: Int) -> UIImage? {
        guard !key.isEmpty else { return nil }
        return cache.object(forKey: memoryKey(for: key, maxPixelSize: maxPixelSize))
    }

    static func store(_ image: UIImage, rawData: Data? = nil, for key: String, maxPixelSize: Int) {
        guard !key.isEmpty else { return }
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: memoryKey(for: key, maxPixelSize: maxPixelSize), cost: max(cost, 1))
        guard let rawData else { return }
        let targetURL = diskURL(for: key)
        Task.detached(priority: .utility) {
            try? rawData.write(to: targetURL, options: .atomic)
        }
    }

    static func loadImage(coverURL: String?, source: BookSource?, maxPixelSize: Int) async -> UIImage? {
        guard let remoteURL = coverURL, !remoteURL.isEmpty else { return nil }
        let key = cacheKey(coverURL: remoteURL, source: source)
        if let cached = memoryImage(for: key, maxPixelSize: maxPixelSize) {
            return cached
        }

        if !remoteURL.hasPrefix("data:image/") {
            let diskImage = await Task.detached(priority: .userInitiated) {
                loadFromDisk(for: key, maxPixelSize: maxPixelSize)
            }.value
            guard !Task.isCancelled else { return nil }
            if let diskImage {
                store(diskImage, for: key, maxPixelSize: maxPixelSize)
                return diskImage
            }
        }

        let imageData: Data?
        if remoteURL.hasPrefix("data:image/"),
           let comma = remoteURL.firstIndex(of: ",") {
            let encoded = String(remoteURL[remoteURL.index(after: comma)...])
            imageData = await Task.detached(priority: .userInitiated) {
                Data(base64Encoded: encoded)
            }.value
        } else if let source, source.coverDecodeJs?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
            imageData = try? await ChapterImageLoader().loadCover(remoteURL, source: source)
        } else if let url = URL(string: remoteURL) {
            imageData = try? await URLSession.shared.data(from: url).0
        } else {
            imageData = nil
        }

        guard !Task.isCancelled, let imageData else { return nil }
        let decoded = await Task.detached(priority: .userInitiated) {
            downsample(from: imageData, maxPixelSize: maxPixelSize)
        }.value
        guard !Task.isCancelled, let decoded else { return nil }
        let shouldWriteDisk = !remoteURL.hasPrefix("data:image/")
        store(decoded, rawData: shouldWriteDisk ? imageData : nil, for: key, maxPixelSize: maxPixelSize)
        return decoded
    }

    nonisolated private static func loadFromDisk(for key: String, maxPixelSize: Int) -> UIImage? {
        let fileURL = diskURL(for: key)
        guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else { return nil }
        return downsample(from: data, maxPixelSize: maxPixelSize)
    }

    nonisolated private static func downsample(from data: Data, maxPixelSize: Int) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            return UIImage(data: data)
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
            return UIImage(cgImage: cgImage)
        }
        return UIImage(data: data)
    }
}

struct BookCoverArtwork: View {
    let title: String
    var author: String = ""
    var remoteURL: String?
    var width: CGFloat = 68
    var height: CGFloat = 102
    var source: BookSource? = nil
    var cornerRadius: CGFloat? = nil
    @State private var loadedImage: UIImage?

    private var maxPixelSize: Int {
        max(160, Int((max(width, height) * 2.5).rounded()))
    }

    private var cacheKey: String {
        BookCoverImageCache.cacheKey(coverURL: remoteURL, source: source)
    }

    init(
        title: String,
        author: String = "",
        remoteURL: String? = nil,
        width: CGFloat = 68,
        height: CGFloat = 102,
        source: BookSource? = nil,
        cornerRadius: CGFloat? = nil
    ) {
        self.title = title
        self.author = author
        self.remoteURL = remoteURL
        self.width = width
        self.height = height
        self.source = source
        self.cornerRadius = cornerRadius
        let key = BookCoverImageCache.cacheKey(coverURL: remoteURL, source: source)
        let pixels = max(160, Int((max(width, height) * 2.5).rounded()))
        _loadedImage = State(initialValue: BookCoverImageCache.memoryImage(for: key, maxPixelSize: pixels))
    }

    private var coverStyle: Int {
        switch title {
        case "长夜里的灯": 0
        case "群星沉默时": 1
        case "山海入梦来": 2
        default: title.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 4 }
        }
    }

    private var placeholderFill: Color {
        switch coverStyle {
        case 1: Color(red: 0.20, green: 0.31, blue: 0.41)
        case 2: Color(red: 0.65, green: 0.41, blue: 0.37)
        case 3: Color(red: 0.31, green: 0.27, blue: 0.41)
        default: Color(red: 0.16, green: 0.16, blue: 0.20)
        }
    }

    var body: some View {
        let radius: CGFloat = cornerRadius ?? (width >= 96 ? 8 : 6)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if let loadedImage {
                Image(uiImage: loadedImage)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(ReadingTheme.separator.opacity(0.55), lineWidth: 0.5)
        }
        .task(id: cacheKey) {
            guard !cacheKey.isEmpty else {
                loadedImage = nil
                return
            }
            if let cached = BookCoverImageCache.memoryImage(for: cacheKey, maxPixelSize: maxPixelSize) {
                loadedImage = cached
                return
            }
            loadedImage = await BookCoverImageCache.loadImage(
                coverURL: remoteURL,
                source: source,
                maxPixelSize: maxPixelSize
            )
        }
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack(alignment: .topLeading) {
            placeholderFill
            VStack(alignment: .leading, spacing: width * 0.08) {
                Text(title)
                    .font(.system(size: max(9, width * 0.17), weight: .medium, design: .serif))
                    .lineLimit(3)
                    .minimumScaleFactor(0.65)
                if !author.isEmpty, width >= 50 {
                    Text(author)
                        .font(.system(size: max(7, width * 0.095)))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white.opacity(0.95))
            .padding(width * 0.13)
        }
    }
}

struct ReadingCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(18)
            .readingFrostedGlass(cornerRadius: 16)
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
        .background(ReadingTheme.accentSoft, in: Capsule())
    }
}

/// A persistent search field for management pages, including their empty states.
struct ReadingPillSearchField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .regular))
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
        .padding(.horizontal, 16)
        .frame(minHeight: 42)
        .background(ReadingTheme.surface, in: Capsule())
        .overlay {
            Capsule().strokeBorder(ReadingTheme.separator.opacity(0.85), lineWidth: 0.5)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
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
                    Image(artwork)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 176, height: 134)
                        .opacity(colorScheme == .dark ? 0.88 : 1)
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
    @ViewBuilder var content: Content

    var body: some View {
        content
            .readingFrostedGlass(cornerRadius: 16)
    }
}

/// Lightweight book cover card for the bookshelf grid:
/// - Hardware-downsampled cached cover image (zero CoreImage blur or live Material)
/// - Crisp dark readability gradient scrim for title & reading progress
/// - Zero per-card drop shadow, diagonal sheen, or multi-stop gradient bevels
struct LiquidGlassBookCard: View {
    let book: Book
    var source: BookSource? = nil
    var columnCount: Int = 3
    @State private var loadedImage: UIImage?

    private static let coverMaxPixels = 420

    init(book: Book, source: BookSource? = nil, columnCount: Int = 3) {
        self.book = book
        self.source = source
        self.columnCount = columnCount
        let key = BookCoverImageCache.cacheKey(coverURL: book.coverUrl, source: source)
        _loadedImage = State(initialValue: BookCoverImageCache.memoryImage(for: key, maxPixelSize: Self.coverMaxPixels))
    }

    private let cornerRadius: CGFloat = 12
    private var isSpacious: Bool { columnCount <= 2 }
    private var progressValue: Double { BookReadingPresentation.progress(book) }
    private var progressShortLabel: String {
        guard BookReadingPresentation.hasStarted(book) else { return "未读" }
        guard book.totalChapterNum > 0 else { return "阅读中" }
        return "\(Int((progressValue * 100).rounded()))%"
    }

    private var cacheKey: String {
        BookCoverImageCache.cacheKey(coverURL: book.coverUrl, source: source)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        Color.clear
            .aspectRatio(0.68, contentMode: .fit)
            .background {
                if let loadedImage {
                    Image(uiImage: loadedImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    placeholderFill
                }
            }
            .overlay(alignment: .bottom) {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.45),
                        .init(color: Color.black.opacity(0.76), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .overlay(alignment: .bottom) {
                footerContent
            }
            .overlay(alignment: .topTrailing) {
                updateBadgeOverlay
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(ReadingTheme.separator.opacity(0.55), lineWidth: 0.5)
            }
            .frame(maxWidth: 210)
            .frame(maxWidth: .infinity)
            .task(id: cacheKey) {
                guard !cacheKey.isEmpty else {
                    loadedImage = nil
                    return
                }
                if let cached = BookCoverImageCache.memoryImage(for: cacheKey, maxPixelSize: Self.coverMaxPixels) {
                    loadedImage = cached
                    return
                }
                loadedImage = await BookCoverImageCache.loadImage(
                    coverURL: book.coverUrl,
                    source: source,
                    maxPixelSize: Self.coverMaxPixels
                )
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(book.name)
            .accessibilityValue(BookReadingPresentation.progressLabel(book))
    }

    private var footerContent: some View {
        let clamped = min(1, max(0, progressValue))
        return VStack(alignment: .leading, spacing: isSpacious ? 6 : 4) {
            Text(book.name)
                .font(.system(size: isSpacious ? 14.5 : 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            HStack(spacing: 6) {
                Capsule()
                    .fill(Color.white.opacity(0.28))
                    .overlay(alignment: .leading) {
                        if clamped > 0 {
                            Capsule()
                                .fill(Color.white.opacity(0.95))
                                .scaleEffect(x: max(0.06, clamped), y: 1, anchor: .leading)
                        }
                    }
                    .frame(height: isSpacious ? 3 : 2.5)

                Text(progressShortLabel)
                    .font(.system(size: isSpacious ? 10.5 : 9.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.92))
                    .fixedSize()
            }
        }
        .padding(.horizontal, isSpacious ? 11 : 9)
        .padding(.bottom, isSpacious ? 10 : 8)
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
                .background(ReadingTheme.coral, in: Capsule())
                .padding(isSpacious ? 8 : 6)
                .accessibilityLabel("更新 \(book.lastCheckCount) 章")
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

    private var placeholderFill: Color {
        switch coverStyle {
        case 1: Color(red: 0.19, green: 0.32, blue: 0.45)
        case 2: Color(red: 0.64, green: 0.38, blue: 0.35)
        case 3: Color(red: 0.32, green: 0.27, blue: 0.46)
        default: Color(red: 0.18, green: 0.18, blue: 0.25)
        }
    }
}
