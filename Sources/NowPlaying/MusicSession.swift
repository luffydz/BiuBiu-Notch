import SwiftUI
import AppKit
import Combine

/// 音乐功能的单一数据源：曲目、封面、歌词、频谱。
/// UI 只订阅这里，不直接碰轮询与网络。
@MainActor
final class MusicSession: ObservableObject {
    @Published private(set) var track: Track?
    /// 系统里有播放器，但读不到曲目信息——不是「没在播放」，界面要区分
    @Published private(set) var playerUnknown = false
    @Published private(set) var artwork: NSImage?
    @Published private(set) var lyrics: ParsedLyrics?
    /// 歌词是否已完成一次抓取（用来区分「搜索中」和「未找到」）
    @Published private(set) var lyricsSettled = false
    /// 频谱（独立对象，避免高频更新拖累整棵视图树）
    let spectrum = SpectrumModel()
    /// 当前应高亮的歌词行；由本类定时计算，视图只读
    @Published private(set) var currentLineIndex: Int?

    private let monitor: NowPlayingMonitor
    private let provider: LyricsProvider
    private var subscription: AnyCancellable?
    private var stalledSubscription: AnyCancellable?
    private var lineTimer: Timer?
    private var loadedIdentity: String?
    private var lyricsLoading = false
    private var phase: CGFloat = 0

    init(monitor: NowPlayingMonitor? = nil, provider: LyricsProvider? = nil) {
        self.monitor = monitor ?? NowPlayingMonitor()
        self.provider = provider ?? LyricsProvider()
    }

    var isPlaying: Bool { track?.isPlaying ?? false }

    private func debugLog(_ text: String) {
        guard ProcessInfo.processInfo.environment["QT_LYRICS_DEBUG"] != nil else { return }
        let url = URL(fileURLWithPath: "/tmp/lyrics_ui.log")
        let line = text + "\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile(); handle.write(line.data(using: .utf8)!); try? handle.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    func start() {
        debugLog("[session] start available=\(monitor.isAvailable)")
        guard subscription == nil else { return }
        subscription = monitor.$track.sink { [weak self] track in
            MainActor.assumeIsolated { self?.handle(track) }
        }
        stalledSubscription = monitor.$stalledBundle.sink { [weak self] bundle in
            MainActor.assumeIsolated { self?.playerUnknown = (bundle != nil) }
        }
        monitor.start()
        spectrum.start()
        startLineTimer()
    }

    func stop() {
        subscription?.cancel()
        subscription = nil
        stalledSubscription?.cancel()
        stalledSubscription = nil
        monitor.stop()
        spectrum.stop()
        lineTimer?.invalidate()
        lineTimer = nil
    }

    // MARK: 播放控制

    /// 三个按钮都交给系统当前播放器执行（网易云、QQ 音乐、Apple Music 都通吃）。
    /// 命令是异步生效的，稍等一下再回读状态，界面上的播放/暂停图标才跟得上。
    func togglePlayPause() {
        MediaRemoteControl.send(.togglePlayPause)
        refreshAfterCommand()
    }

    func playNext() {
        MediaRemoteControl.send(.nextTrack)
        refreshAfterCommand()
    }

    func playPrevious() {
        MediaRemoteControl.send(.previousTrack)
        refreshAfterCommand()
    }

    private func refreshAfterCommand() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            self?.monitor.refreshNow()
        }
    }

    /// 当前歌词行下标（无时间轴歌词返回 nil）
    func lineIndex(at date: Date = Date()) -> Int? {
        guard let lyrics, lyrics.hasTimestamps, let track else { return nil }
        let pos = track.position(at: date)
        return lyrics.lines.lastIndex { $0.time <= pos }
    }

    // MARK: 曲目变化

    private func handle(_ newTrack: Track?) {
        debugLog("[session] handle track=\(newTrack?.title ?? "nil") identity=\(newTrack?.identity ?? "-")")
        track = newTrack
        guard let newTrack, !newTrack.isEmpty else {
            artwork = nil
            lyrics = nil
            lyricsSettled = false
            loadedIdentity = nil
            return
        }
        guard newTrack.identity != loadedIdentity else { return }

        loadedIdentity = newTrack.identity
        artwork = nil
        lyrics = nil
        lyricsSettled = false
        lyricsLoading = true

        // 封面与歌词各自独立：歌词先到就先上屏，不被封面下载拖住
        Task { [weak self] in
            guard let self else { return }
            let parsed = await self.provider.lyrics(for: newTrack)
            guard self.loadedIdentity == newTrack.identity else { return }
            self.lyricsLoading = false
            self.lyricsSettled = true
            self.lyrics = parsed
            self.refreshLineIndex()
        }
        Task { [weak self] in
            guard let self else { return }
            let coverData = await self.provider.cover(for: newTrack)
            guard self.loadedIdentity == newTrack.identity,
                  let coverData, let image = NSImage(data: coverData) else { return }
            self.artwork = image
        }
    }

    // MARK: 当前歌词行

    private func startLineTimer() {
        guard lineTimer == nil else { return }
        let t = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshLineIndex() }
        }
        RunLoop.main.add(t, forMode: .common)
        lineTimer = t
    }

    private func refreshLineIndex() {
        spectrum.isPlaying = isPlaying
        let index = lineIndex(at: Date())
        if ProcessInfo.processInfo.environment["QT_LYRICS_DEBUG"] != nil {
            debugLog("[session] 高亮行=\(index.map(String.init) ?? "nil") pos=\(Int(track?.position() ?? -1))s 总行数=\(lyrics?.lines.count ?? 0)")
        }
        if index != currentLineIndex { currentLineIndex = index }
    }

    // MARK: 开发用

    /// 快照模式下伪造一条曲目，便于离屏验证布局
    func loadSnapshotTrack() {
        var t = Track()
        t.title = "这是一首名字特别特别长的歌用来验证跑马灯效果"
        t.artist = "海尾巴"
        t.album = "海的尾巴"
        t.duration = 218
        t.elapsed = 42
        t.rate = 1
        t.isPlaying = true
        t.timestamp = Date()
        track = t
        loadedIdentity = t.identity
        artwork = MusicSession.placeholderArtwork()
        let texts = ["可知每当枝叶飘落风吹草动",
                     "我都会想起你走的那天",
                     "天很蓝 云很轻",
                     "你说别送了 就到这里",
                     "后来的日子过得很快",
                     "只是偶尔在夜里醒来",
                     "听见窗外的风",
                     "像你还在身边说话",
                     "我把这些话写成歌",
                     "唱给没有你的春天"]
        lyrics = ParsedLyrics(lines: texts.enumerated().map { LyricLine(time: Double($0.offset) * 12, text: $0.element) },
                              hasTimestamps: true,
                              source: "快照")
        spectrum.setLevels((0..<SpectrumModel.bandCount).map { i in
            CGFloat(0.25 + 0.6 * abs(sin(Double(i) * 0.6)))
        })
        spectrum.isPlaying = true
        refreshLineIndex()
    }

    private static func placeholderArtwork() -> NSImage {
        let size = NSSize(width: 128, height: 128)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor(calibratedRed: 0.24, green: 0.34, blue: 0.55, alpha: 1).setFill()
        NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()
        NSColor(calibratedWhite: 1, alpha: 0.75).setFill()
        NSBezierPath(ovalIn: NSRect(x: 34, y: 34, width: 60, height: 60)).fill()
        image.unlockFocus()
        return image
    }
}
