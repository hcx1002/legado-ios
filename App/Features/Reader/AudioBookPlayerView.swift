@preconcurrency import AVFoundation
import MediaPlayer
import SwiftUI

@MainActor
final class AudioBookPlayerController: ObservableObject {
    enum PlayMode: Int, CaseIterable {
        case sequential = 0
        case singleLoop = 1
        case listLoop = 2

        var title: String {
            switch self {
            case .sequential: "顺序播放"
            case .singleLoop: "单章循环"
            case .listLoop: "列表循环"
            }
        }

        var systemImage: String {
            switch self {
            case .sequential: "arrow.right"
            case .singleLoop: "repeat.1"
            case .listLoop: "repeat"
            }
        }

        func next() -> PlayMode {
            switch self {
            case .sequential: .singleLoop
            case .singleLoop: .listLoop
            case .listLoop: .sequential
            }
        }
    }

    @Published var currentIndex: Int
    @Published private(set) var isLoading = false
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var errorMessage: String?
    @Published var playbackRate: Float = 1.0 {
        didSet {
            if isPlaying { player?.rate = playbackRate }
            updateNowPlaying()
        }
    }
    @Published var playMode: PlayMode = .sequential
    @Published private(set) var sleepTimerRemainingSeconds: Int = 0

    let book: Book
    let chapters: [BookChapter]
    let source: BookSource?

    private let service: AudioBookService
    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var loadTask: Task<Void, Never>?
    private var sleepTask: Task<Void, Never>?
    private var pendingSeekSeconds: Double?
    private var remoteCommandsConfigured = false
    var onProgressPersist: ((BookChapter, Int) -> Void)?

    var currentChapter: BookChapter? {
        chapters.indices.contains(currentIndex) ? chapters[currentIndex] : nil
    }

    var canGoPrevious: Bool { currentIndex > 0 }
    var canGoNext: Bool { currentIndex + 1 < chapters.count }

    init(
        book: Book,
        chapters: [BookChapter],
        initialIndex: Int,
        source: BookSource?,
        service: AudioBookService = .init()
    ) {
        self.book = book
        self.chapters = chapters
        self.currentIndex = chapters.isEmpty ? 0 : min(max(initialIndex, 0), chapters.count - 1)
        self.source = source
        self.service = service
        if initialIndex == book.durChapterIndex, book.durChapterPos > 0 {
            // Audio progress is stored in milliseconds (matching Android AudioPlay)
            self.pendingSeekSeconds = Double(book.durChapterPos) / 1000.0
        }
    }

    deinit {
        loadTask?.cancel()
        sleepTask?.cancel()
    }

    func start() {
        configureAudioSession()
        configureRemoteCommands()
        loadChapter(at: currentIndex, autoPlay: true)
    }

    func stopAndCleanup() {
        persistCurrentProgress()
        loadTask?.cancel()
        sleepTask?.cancel()
        tearDownPlayer()
        clearRemoteCommands()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func loadChapter(at index: Int, autoPlay: Bool = true) {
        guard chapters.indices.contains(index) else { return }
        if index != currentIndex {
            persistCurrentProgress()
            pendingSeekSeconds = nil
        }
        currentIndex = index
        let chapter = chapters[index]
        guard let source else {
            errorMessage = AudioBookError.missingSource.localizedDescription
            return
        }

        loadTask?.cancel()
        tearDownPlayer()
        isLoading = true
        isPlaying = false
        errorMessage = nil
        currentTime = 0
        duration = 0

        let bookSnapshot = book
        let serviceSnapshot = service
        loadTask = Task { [weak self] in
            do {
                let stream = try await serviceSnapshot.resolveStream(book: bookSnapshot, chapter: chapter, source: source)
                guard !Task.isCancelled, let self else { return }
                self.preparePlayer(stream: stream, autoPlay: autoPlay)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.isLoading = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func togglePlayPause() {
        guard let player else {
            loadChapter(at: currentIndex, autoPlay: true)
            return
        }
        if isPlaying {
            player.pause()
            isPlaying = false
            persistCurrentProgress()
        } else {
            player.playImmediately(atRate: playbackRate)
            isPlaying = true
        }
        updateNowPlaying()
    }

    func seek(to seconds: Double) {
        let clamped = min(max(seconds, 0), max(duration, seconds))
        currentTime = clamped
        let cmTime = CMTime(seconds: clamped, preferredTimescale: 600)
        player?.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
        updateNowPlaying()
    }

    func skip(by delta: Double) {
        seek(to: currentTime + delta)
    }

    func nextChapter() {
        guard canGoNext else { return }
        loadChapter(at: currentIndex + 1, autoPlay: true)
    }

    func previousChapter() {
        guard canGoPrevious else { return }
        loadChapter(at: currentIndex - 1, autoPlay: true)
    }

    func setSleepTimer(minutes: Int) {
        sleepTask?.cancel()
        guard minutes > 0 else {
            sleepTimerRemainingSeconds = 0
            return
        }
        sleepTimerRemainingSeconds = minutes * 60
        sleepTask = Task { [weak self] in
            while let self, self.sleepTimerRemainingSeconds > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                self.sleepTimerRemainingSeconds -= 1
                if self.sleepTimerRemainingSeconds == 0 {
                    if self.isPlaying {
                        self.togglePlayPause()
                    }
                    break
                }
            }
        }
    }

    func persistCurrentProgress() {
        guard let chapter = currentChapter else { return }
        let millis = max(0, Int((currentTime * 1000).rounded()))
        onProgressPersist?(chapter, millis)
    }

    private func preparePlayer(stream: ResolvedAudioStream, autoPlay: Bool) {
        let options: [String: Any] = stream.headers.isEmpty
            ? [:]
            : ["AVURLAssetHTTPHeaderFieldsKey": stream.headers]
        let asset = AVURLAsset(url: stream.url, options: options)
        let item = AVPlayerItem(asset: asset)
        let avPlayer = AVPlayer(playerItem: item)
        self.player = avPlayer

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.isLoading = false
                    let dur = observedItem.duration.seconds
                    if dur.isFinite, dur > 0 {
                        self.duration = dur
                    }
                    if let resume = self.pendingSeekSeconds, resume > 0, (self.duration <= 0 || resume < self.duration - 2) {
                        self.pendingSeekSeconds = nil
                        self.seek(to: resume)
                    }
                    if autoPlay {
                        avPlayer.playImmediately(atRate: self.playbackRate)
                        self.isPlaying = true
                    }
                    self.updateNowPlaying()
                case .failed:
                    self.isLoading = false
                    self.isPlaying = false
                    self.errorMessage = observedItem.error?.localizedDescription ?? "音频加载失败"
                default:
                    break
                }
            }
        }

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let sec = time.seconds
                if sec.isFinite, sec >= 0 {
                    self.currentTime = sec
                }
                if let itemDuration = avPlayer.currentItem?.duration.seconds, itemDuration.isFinite, itemDuration > 0 {
                    self.duration = itemDuration
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleTrackFinished()
            }
        }
    }

    private func handleTrackFinished() {
        switch playMode {
        case .singleLoop:
            seek(to: 0)
            player?.playImmediately(atRate: playbackRate)
            isPlaying = true
        case .sequential:
            if canGoNext {
                loadChapter(at: currentIndex + 1, autoPlay: true)
            } else {
                isPlaying = false
                persistCurrentProgress()
            }
        case .listLoop:
            if canGoNext {
                loadChapter(at: currentIndex + 1, autoPlay: true)
            } else if !chapters.isEmpty {
                loadChapter(at: 0, autoPlay: true)
            }
        }
    }

    private func tearDownPlayer() {
        statusObservation?.invalidate()
        statusObservation = nil
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player?.pause()
        player = nil
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.allowAirPlay, .allowBluetoothA2DP])
        try? session.setActive(true)
    }

    private func configureRemoteCommands() {
        guard !remoteCommandsConfigured else { return }
        remoteCommandsConfigured = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                if let self, !self.isPlaying { self.togglePlayPause() }
            }
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                if let self, self.isPlaying { self.togglePlayPause() }
            }
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.nextChapter() }
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previousChapter() }
            return .success
        }
    }

    private func clearRemoteCommands() {
        guard remoteCommandsConfigured else { return }
        remoteCommandsConfigured = false
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.nextTrackCommand.removeTarget(nil)
        center.previousTrackCommand.removeTarget(nil)
    }

    private func updateNowPlaying() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentChapter?.title ?? book.name,
            MPMediaItemPropertyAlbumTitle: book.name,
            MPMediaItemPropertyArtist: book.author.isEmpty ? book.originName : book.author,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackRate) : 0.0
        ]
        if duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

struct AudioBookPlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: BookLibraryModel
    @EnvironmentObject private var activity: ReadingActivityModel

    @StateObject private var controller: AudioBookPlayerController
    @State private var showsTOC = false
    @State private var showsSpeedSheet = false
    @State private var showsTimerSheet = false
    @State private var isScrubbing = false
    @State private var scrubTime: Double = 0
    let onSwitchToText: (() -> Void)?

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5]

    init(
        book: Book,
        chapters: [BookChapter],
        initialIndex: Int,
        source: BookSource?,
        onSwitchToText: (() -> Void)? = nil
    ) {
        _controller = StateObject(wrappedValue: AudioBookPlayerController(
            book: book,
            chapters: chapters,
            initialIndex: initialIndex,
            source: source
        ))
        self.onSwitchToText = onSwitchToText
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(spacing: 24) {
                    coverSection
                    titleSection
                    if let err = controller.errorMessage {
                        VStack(spacing: 10) {
                            Text(err)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                            Button("重试加载音频") {
                                controller.loadChapter(at: controller.currentIndex, autoPlay: true)
                            }
                            .readingSecondaryButtonStyle()
                        }
                        .padding(.horizontal)
                    }
                    progressSection
                    transportSection
                    utilityRow
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
        }
        .background(ReadingTheme.canvas.ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .navigationBarHidden(true)
        .readingTabBarHidden()
        .onAppear {
            controller.onProgressPersist = { chapter, millis in
                Task {
                    await library.updateProgress(for: controller.book, chapter: chapter, position: millis)
                }
            }
            controller.start()
            activity.beginReading(controller.book)
        }
        .onDisappear {
            controller.stopAndCleanup()
            activity.cancelReading(controller.book)
        }
        .sheet(isPresented: $showsTOC) { tocSheet }
        .confirmationDialog("播放倍速", isPresented: $showsSpeedSheet) {
            ForEach(rates, id: \.self) { rate in
                Button(String(format: "%.2gx", rate)) {
                    controller.playbackRate = rate
                }
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("定时停止", isPresented: $showsTimerSheet) {
            Button("关闭定时") { controller.setSleepTimer(minutes: 0) }
            Button("15 分钟后停止") { controller.setSleepTimer(minutes: 15) }
            Button("30 分钟后停止") { controller.setSleepTimer(minutes: 30) }
            Button("60 分钟后停止") { controller.setSleepTimer(minutes: 60) }
            Button("取消", role: .cancel) {}
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                controller.persistCurrentProgress()
                dismiss()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 40, height: 40)
            }
            Spacer()
            VStack(spacing: 2) {
                Text(controller.book.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(controller.book.originName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Menu {
                Button("重新加载本章", systemImage: "arrow.clockwise") {
                    controller.loadChapter(at: controller.currentIndex, autoPlay: true)
                }
                if let onSwitchToText {
                    Button("切换文本阅读器", systemImage: "doc.text") {
                        controller.stopAndCleanup()
                        onSwitchToText()
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 19))
                    .frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var coverSection: some View {
        BookCoverArtwork(
            title: controller.book.name,
            author: controller.book.author,
            remoteURL: controller.book.customCoverUrl ?? controller.book.coverUrl,
            width: 176,
            height: 244
        )
        .shadow(color: .black.opacity(0.18), radius: 18, x: 0, y: 10)
        .padding(.top, 10)
    }

    private var titleSection: some View {
        VStack(spacing: 6) {
            Text(controller.currentChapter?.title ?? controller.book.name)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
            Text(controller.book.author.isEmpty ? "第 \(controller.currentIndex + 1) / \(max(controller.chapters.count, 1)) 章" : "\(controller.book.author) · 第 \(controller.currentIndex + 1)/\(max(controller.chapters.count, 1)) 章")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var progressSection: some View {
        VStack(spacing: 6) {
            let maxDur = max(controller.duration, 1)
            Slider(
                value: Binding(
                    get: { isScrubbing ? scrubTime : controller.currentTime },
                    set: { scrubTime = $0 }
                ),
                in: 0...maxDur,
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing {
                        controller.seek(to: scrubTime)
                    }
                }
            )
            .tint(ReadingTheme.accent)
            .disabled(controller.duration <= 0)

            HStack {
                Text(Self.formatTime(isScrubbing ? scrubTime : controller.currentTime))
                Spacer()
                Text(Self.formatTime(controller.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var transportSection: some View {
        HStack(spacing: 22) {
            Button { controller.previousChapter() } label: {
                Image(systemName: "backward.end.fill")
                    .font(.title2)
            }
            .disabled(!controller.canGoPrevious)

            Button { controller.skip(by: -15) } label: {
                Image(systemName: "gobackward.15")
                    .font(.title2)
            }

            Button { controller.togglePlayPause() } label: {
                ZStack {
                    Circle()
                        .fill(ReadingTheme.accent)
                        .frame(width: 68, height: 68)
                    if controller.isLoading {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title)
                            .foregroundStyle(.white)
                            .offset(x: controller.isPlaying ? 0 : 2)
                    }
                }
            }
            .buttonStyle(.plain)

            Button { controller.skip(by: 15) } label: {
                Image(systemName: "goforward.15")
                    .font(.title2)
            }

            Button { controller.nextChapter() } label: {
                Image(systemName: "forward.end.fill")
                    .font(.title2)
            }
            .disabled(!controller.canGoNext)
        }
        .foregroundStyle(.primary)
    }

    private var utilityRow: some View {
        HStack {
            utilityButton(icon: "list.bullet", title: "目录") {
                showsTOC = true
            }
            Spacer()
            utilityButton(icon: controller.playMode.systemImage, title: controller.playMode.title) {
                controller.playMode = controller.playMode.next()
            }
            Spacer()
            utilityButton(icon: "gauge.with.dots.needle.67percent", title: String(format: "%.2gx", controller.playbackRate)) {
                showsSpeedSheet = true
            }
            Spacer()
            utilityButton(
                icon: "timer",
                title: controller.sleepTimerRemainingSeconds > 0
                    ? Self.formatTime(Double(controller.sleepTimerRemainingSeconds))
                    : "定时"
            ) {
                showsTimerSheet = true
            }
        }
        .padding(.top, 8)
    }

    private func utilityButton(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                Text(title)
                    .font(.caption2)
            }
            .frame(minWidth: 64)
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
    }

    private var tocSheet: some View {
        ReadingNavigationStack {
            List(controller.chapters) { chapter in
                Button {
                    controller.loadChapter(at: chapter.index, autoPlay: true)
                    showsTOC = false
                } label: {
                    HStack {
                        Text(chapter.title)
                            .font(.body.weight(chapter.index == controller.currentIndex ? .semibold : .regular))
                            .foregroundStyle(chapter.index == controller.currentIndex ? ReadingTheme.accent : .primary)
                            .lineLimit(2)
                        Spacer()
                        if chapter.index == controller.currentIndex {
                            Image(systemName: "waveform")
                                .foregroundStyle(ReadingTheme.accent)
                        }
                    }
                }
            }
            .navigationTitle("听书目录（\(controller.chapters.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showsTOC = false }
                }
            }
        }
    }

    private static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
