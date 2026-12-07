import Foundation

/// 开发调试：`QT_MUSIC_PROBE=1` 启动时把曲目与歌词状态打到 stderr。
/// 只用于验证数据层，正式使用不会触发。
@MainActor
enum MusicDebugProbe {
    private static var runner: Runner?

    /// 直接写 stderr：重定向到文件时不会被缓冲吃掉
    static func emit(_ line: String) {
        FileHandle.standardError.write((line + "\n").data(using: .utf8)!)
    }

    static func startIfRequested() {
        guard ProcessInfo.processInfo.environment["QT_MUSIC_PROBE"] != nil else { return }
        let monitor = NowPlayingMonitor()
        guard monitor.isAvailable else {
            emit("[probe] MediaRemote 不可用")
            return
        }
        let runner = Runner(monitor: monitor)
        self.runner = runner
        monitor.start()
        runner.start()
    }

    @MainActor
    final class Runner {
        private let monitor: NowPlayingMonitor
        private let provider = LyricsProvider()
        private var timer: Timer?
        private var lyricsFor: String?
        private var lyricsPending = false

        init(monitor: NowPlayingMonitor) {
            self.monitor = monitor
        }

        func start() {
            tick()
            let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }

        private func tick() {
            guard let track = monitor.track, !track.isEmpty else {
                emit("[probe] 当前没有播放")
                return
            }
            let pos = track.position()
            let src = track.sourceBundleID ?? "?"
            let playing = track.isPlaying ? "播放中" : "已暂停"
            let art = track.artworkData?.count ?? 0
            emit(String(format: "[probe] %@ / %@ / %@ | %@ | %@ | %.1f/%.1fs | 封面 %d B",
                        track.title, track.artist, track.album, src, playing,
                        pos, track.duration, art))

            guard lyricsFor != track.identity, !lyricsPending else { return }
            lyricsPending = true
            lyricsFor = track.identity

            Task { [weak self] in
                guard let self else { return }
                async let lyricsTask = self.provider.lyrics(for: track)
                async let coverTask = self.provider.cover(for: track)
                let result = await lyricsTask
                let cover = await coverTask
                self.lyricsPending = false
                emit("[probe] 封面：\(cover?.count ?? 0) 字节")
                guard let result else {
                    emit("[probe] 歌词未命中")
                    return
                }
                let kind = result.hasTimestamps ? "带时间轴" : "纯文本"
                emit("[probe] 歌词命中：\(result.source) · \(result.lines.count) 行 · \(kind)")
                let now = self.monitor.track?.position() ?? 0
                if let current = result.lines.last(where: { $0.time <= now }), !current.text.isEmpty {
                    emit("[probe] 当前行：\(current.text)")
                }
            }
        }
    }
}
