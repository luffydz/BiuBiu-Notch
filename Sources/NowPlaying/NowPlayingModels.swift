import Foundation

/// 一次「正在播放」快照。位置不直接存最终值，而是存锚点，
/// 由使用方按当前时间推算 —— 因为轮询间隔内播放位置仍在推进。
struct Track: Equatable {
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var duration: TimeInterval = 0
    var artworkData: Data?
    /// 来源 App 的 bundle id，例如 com.apple.Music / com.netease.163music
    var sourceBundleID: String?

    var isPlaying: Bool = false
    /// 播放器上报的已播秒数
    var elapsed: TimeInterval = 0
    /// 上报时刻
    var timestamp: Date = .distantPast
    /// 播放速率（1 = 正常播放，0 = 暂停）
    var rate: Double = 0

    var isEmpty: Bool { title.isEmpty }

    /// 用于判断「是不是同一首歌」，避免每秒刷新 UI
    var identity: String {
        "\(title)|\(artist)|\(duration.rounded())"
    }

    /// 按当前时刻推算播放位置
    func position(at now: Date = Date()) -> TimeInterval {
        guard !isEmpty else { return 0 }
        let advance = max(0, now.timeIntervalSince(timestamp)) * rate
        let raw = elapsed + advance
        guard duration > 0 else { return max(0, raw) }
        return min(max(0, raw), duration)
    }

    /// 除位置锚点外是否等同（用于决定要不要发布更新）
    func sameContent(as other: Track?) -> Bool {
        guard let other else { return false }
        return identity == other.identity
            && isPlaying == other.isPlaying
            && sourceBundleID == other.sourceBundleID
            && (artworkData?.count ?? 0) == (other.artworkData?.count ?? 0)
    }
}

// MARK: - 歌词

struct LyricLine: Identifiable, Equatable {
    var time: TimeInterval
    var text: String
    var id: TimeInterval { time }
}

struct ParsedLyrics: Equatable {
    var lines: [LyricLine] = []
    /// 是否带时间轴（LRC）。纯文本歌词为 false，只能整段浏览。
    var hasTimestamps: Bool = false
    var source: String = ""
    /// 源明确标记为纯音乐（占位歌词「纯音乐，请欣赏」之类）。
    /// 此时 lines 为空，但状态是确定的，界面显示「纯音乐」而不是「无匹配歌词」。
    var isInstrumental: Bool = false

    var isEmpty: Bool { lines.isEmpty }
}

// MARK: - LRC 解析

enum LRCParser {
    /// 解析 `[mm:ss.xx]` / `[mm:ss:xx]` 行时间轴；同一行可带多个时间标签。
    /// 没有时间标签的行按纯文本处理（逐行，时间全为 0）。
    static func parse(_ raw: String) -> ParsedLyrics {
        var timed: [(TimeInterval, String)] = []
        var plain: [String] = []
        var sawTimestamp = false

        for rawLine in raw.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            var rest = line[...]
            var tags: [TimeInterval] = []

            // 逐段剥掉行首的 [..] 标签，只认时间标签，其余（如 [ar:]）丢弃
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let inner = rest[rest.index(after: rest.startIndex)..<close]
                if let t = parseTimeTag(String(inner)) { tags.append(t) }
                rest = rest[rest.index(after: close)...]
            }

            let text = rest.trimmingCharacters(in: .whitespaces)
            if tags.isEmpty {
                // 元信息行（[ar:xxx] 之类）已经在上面的循环里被吃掉，这里只剩正文
                if !line.hasPrefix("[") { plain.append(text) }
                continue
            }

            sawTimestamp = true
            for t in tags { timed.append((t, text)) }
        }

        if sawTimestamp {
            let lines = timed
                .sorted { $0.0 < $1.0 }
                .map { LyricLine(time: $0.0, text: $0.1) }
            return ParsedLyrics(lines: lines, hasTimestamps: true, source: "")
        }

        let lines = plain.map { LyricLine(time: 0, text: $0) }
        return ParsedLyrics(lines: lines, hasTimestamps: false, source: "")
    }

    private static func parseTimeTag(_ inner: String) -> TimeInterval? {
        // mm:ss.xx 或 mm:ss:xx 或 mm:ss
        let parts = inner.split(whereSeparator: { $0 == ":" || $0 == "." })
        guard parts.count >= 2 else { return nil }
        guard let m = Double(parts[0]), let s = Double(parts[1]) else { return nil }
        var frac: Double = 0
        if parts.count >= 3, let f = Double(parts[2]) {
            // 两位小数按百分秒，三位按毫秒
            frac = parts[2].count >= 3 ? f / 1000 : f / 100
        }
        return m * 60 + s + frac
    }
}
