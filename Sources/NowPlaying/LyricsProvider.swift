import Foundation
import CryptoKit

/// 歌词与封面抓取：
/// - 歌词：网易云（cloudsearch 优先，回落老接口）+ QQ 音乐 + LRCLIB 三源并行请求，
///   按「网易云 > QQ音乐 > LRCLIB」优先级命中即用（并行只为压缩等待，不改变优先级）；
///   单个源内部在同版本候选间回退，避免某个版本没录歌词导致整源失败
/// - 版本纪律：搜索词只剥「非版本」括号（(Official Video) 剥掉，(Live) 保留），
///   版本签名不一致的候选直接排除——宁可无歌词，也不拿录音室版歌词配 Live 版
/// - 纯音乐：优先读接口字段（网易云 pureMusic / LRCLIB instrumental），
///   文本占位（「纯音乐，请欣赏」）只作兜底；空字符串一律只当「这个源没给歌词」
/// - 封面：按匹配到的网易云歌曲 id 取专辑图
/// - 结果按「歌名|歌手|时长」缓存到本地，同一首歌不重复请求
@MainActor
final class LyricsProvider {
    private let session: URLSession
    private let cacheDir: URL
    private var tasks: [String: Task<ParsedLyrics?, Never>] = [:]
    /// 网易云匹配到的歌曲 id：歌词与封面共用同一次匹配结果
    private var matchedSongID: [String: Int] = [:]

    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36"

    init() {
        let config = URLSessionConfiguration.default
        // 单个请求超时压短：两个源并行，最坏情况也不至于让界面长时间停在「搜索中」
        config.timeoutIntervalForRequest = 8
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)

        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                              in: .userDomainMask)[0]
        let dir = support
            .appendingPathComponent("QuickTasks", isDirectory: true)
            .appendingPathComponent("lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        cacheDir = dir
    }

    func lyrics(for track: Track) async -> ParsedLyrics? {
        guard !track.isEmpty else { return nil }
        let key = track.identity

        if let cached = loadCache(key) { return cached }
        if let running = tasks[key] { return await running.value }

        let task = Task<ParsedLyrics?, Never> { [weak self] in
            await self?.fetch(track, key: key)
        }
        tasks[key] = task
        let result = await task.value
        tasks[key] = nil
        return result
    }

    // MARK: 抓取

    /// 单个源的回答：歌词文本 + 「这首是纯音乐」的明确结论。
    /// 空字符串只是「这个源没给歌词」，不能当成纯音乐，所以两者分开表达。
    private struct LyricReply {
        var lrc: String?
        var instrumental = false
    }

    private func fetch(_ track: Track, key: String) async -> ParsedLyrics? {
        // 三个源并行，避免串行超时叠加；命中优先级 网易云 > QQ音乐 > LRCLIB
        async let neteaseLRC = neteaseLyric(for: track)
        async let qqLRC = qqLyric(for: track)
        async let lrclibLRC = lrclibLyric(for: track)
        let (neteaseReply, qqReply, lrclibReply) = await (neteaseLRC, qqLRC, lrclibLRC)

        var instrumentalSource: String?
        for (reply, source) in [(neteaseReply, "网易云"), (qqReply, "QQ音乐"), (lrclibReply, "LRCLIB")] {
            // 纯音乐只作为兜底结论：别的源可能有真歌词，先让真歌词胜出
            if reply.instrumental {
                NSLog("[lyrics] \(source)判定为纯音乐，继续尝试其它源")
                if instrumentalSource == nil { instrumentalSource = source }
                continue
            }
            guard let lrc = reply.lrc else { continue }
            // 占位歌词（「纯音乐，请欣赏」之类）同样只是纯音乐线索，不是歌词
            if Self.isInstrumentalPlaceholder(lrc) {
                NSLog("[lyrics] \(source)返回占位歌词，继续尝试其它源")
                if instrumentalSource == nil { instrumentalSource = source }
                continue
            }
            let parsed = parse(lrc, source: source)
            if !parsed.isEmpty {
                saveCache(key, lrc, source: source)
                return parsed
            }
        }

        // 三个源都没有真歌词，但某个源明确说了是纯音乐 → 状态确定，缓存下来
        if let instrumentalSource {
            NSLog("[lyrics] 判定纯音乐：\(track.title) - \(track.artist)")
            saveInstrumentalCache(key, source: instrumentalSource)
            var result = ParsedLyrics()
            result.isInstrumental = true
            result.source = instrumentalSource
            return result
        }

        NSLog("[lyrics] 全部源未命中：\(track.title) - \(track.artist)")
        return nil
    }

    /// 占位歌词判定：整份内容里除了含「纯音乐」的占位行和署名行（作词/作曲…）之外，
    /// 不允许出现任何真正的歌词正文。宁可漏判成「无匹配歌词」，也不能把正常歌词误判成纯音乐。
    private static func isInstrumentalPlaceholder(_ lrc: String) -> Bool {
        let creditMarkers = ["作词", "作曲", "编曲", "制作人", "原唱", "演唱", "出品", "监制",
                             "混音", "母带", "录音", "吉他", "贝斯", "和声", "词：", "曲："]
        var sawPlaceholder = false
        for rawLine in lrc.split(separator: "\n") {
            var text = String(rawLine)
            // 去掉行首所有时间标签 [mm:ss.xx]（可能一行带多个）
            while text.hasPrefix("["), let close = text.firstIndex(of: "]") {
                text = String(text[text.index(after: close)...])
            }
            let body = text.trimmingCharacters(in: .whitespaces)
            if body.isEmpty { continue }
            if body.contains("纯音乐") {
                sawPlaceholder = true
                continue
            }
            if creditMarkers.contains(where: { body.contains($0) }) { continue }
            return false // 有真正的歌词内容，不是占位
        }
        return sawPlaceholder
    }

    private func parse(_ lrc: String, source: String) -> ParsedLyrics {
        var parsed = LRCParser.parse(lrc)
        parsed.source = source
        return parsed
    }

    // MARK: 网易云

    private struct NeteaseSong {
        var id: Int
        var title: String
        var artist: String
        var album: String
        var duration: TimeInterval
    }

    /// 网易云里不少「-版」「Live」「合唱版」本身没有歌词录入（返回 0 字节），
    /// 所以按分数依次试前几个候选，用同版本的其它候选歌词兜底。
    private func neteaseLyric(for track: Track) async -> LyricReply {
        let matches = await neteaseMatches(track)
        guard !matches.isEmpty else { return LyricReply() }
        if matchedSongID[track.identity] == nil {
            matchedSongID[track.identity] = matches[0].id
        }

        for song in matches.prefix(3) {
            var comps = URLComponents(string: "https://music.163.com/api/song/lyric")!
            comps.queryItems = [
                URLQueryItem(name: "id", value: String(song.id)),
                URLQueryItem(name: "lv", value: "1"),
                URLQueryItem(name: "kv", value: "1"),
                URLQueryItem(name: "tv", value: "-1")
            ]
            guard let json = await requestJSON(comps.url, referer: "https://music.163.com") else { continue }

            // pureMusic 是网易云自己标的「这首是纯音乐」，比猜歌词文本可靠：
            // 有它时 lrc 往往是空串，而空串本身不能说明任何事。
            if (json["pureMusic"] as? Bool) == true {
                NSLog("[lyrics] 网易云《\(song.title)》标记 pureMusic")
                return LyricReply(lrc: nil, instrumental: true)
            }

            guard let lrc = (json["lrc"] as? [String: Any])?["lyric"] as? String,
                  !lrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                NSLog("[lyrics] 网易云《\(song.title)》无歌词，试下一个候选")
                continue
            }
            return LyricReply(lrc: lrc)
        }
        return LyricReply()
    }

    private func neteaseBestMatch(_ track: Track) async -> NeteaseSong? {
        await neteaseMatches(track).first
    }

    /// cloudsearch 的相关性比老接口好得多，先用它，失败再回落
    private func neteaseMatches(_ track: Track) async -> [NeteaseSong] {
        let keyword = "\(searchTitle(track.title)) \(track.artist)"
        var candidates = await neteaseQuery(url: "https://music.163.com/api/cloudsearch/pc",
                                            keyword: keyword)
        if candidates.isEmpty {
            candidates = await neteaseQuery(url: "https://music.163.com/api/search/get/",
                                            keyword: keyword)
        }
        guard !candidates.isEmpty else {
            NSLog("[lyrics] 网易云无候选：\(keyword)")
            return []
        }

        // 版本对不上的候选直接排除：拿录音室版歌词配 Live 版，时间轴和正文都对不上
        let sameVersion = candidates.filter {
            !isVersionMismatch(title: $0.title, album: $0.album, for: track)
        }
        if sameVersion.count != candidates.count {
            NSLog("[lyrics] 网易云剔除 \(candidates.count - sameVersion.count) 个版本不符的候选")
        }

        let scored = sameVersion
            .map { ($0, score(title: $0.title, artist: $0.artist, album: $0.album,
                              duration: $0.duration, for: track)) }
            .filter { $0.1 >= 55 }
            .sorted { $0.1 > $1.1 }

        NSLog("[lyrics] 网易云 \(sameVersion.count) 个候选，通过 \(scored.count) 个，最佳：\(scored.first.map { "\($0.0.title)/\($0.0.artist)/\(Int($0.0.duration))s(\(Int($0.1))分)" } ?? "无")")
        return scored.map { $0.0 }
    }

    private func neteaseQuery(url: String, keyword: String) async -> [NeteaseSong] {
        var comps = URLComponents(string: url)!
        comps.queryItems = [
            URLQueryItem(name: "s", value: keyword),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: "20")
        ]
        guard let json = await requestJSON(comps.url, referer: "https://music.163.com"),
              let result = json["result"] as? [String: Any],
              let rawSongs = result["songs"] as? [[String: Any]] else { return [] }

        return rawSongs.compactMap { raw in
            guard let id = raw["id"] as? Int, let name = raw["name"] as? String else { return nil }
            // cloudsearch 用 ar/dt/al，老接口用 artists/duration/album
            let artistList = (raw["ar"] as? [[String: Any]]) ?? (raw["artists"] as? [[String: Any]]) ?? []
            let artists = artistList.compactMap { $0["name"] as? String }
            let albumDict = (raw["al"] as? [String: Any]) ?? (raw["album"] as? [String: Any]) ?? [:]
            let album = (albumDict["name"] as? String) ?? ""
            let ms = ((raw["dt"] ?? raw["duration"]) as? NSNumber)?.doubleValue ?? 0
            return NeteaseSong(id: id,
                               title: name,
                               artist: artists.joined(separator: "/"),
                               album: album,
                               duration: ms / 1000)
        }
    }

    // MARK: QQ 音乐

    private struct QQSong {
        var mid: String
        var title: String
        var artist: String
        var album: String
        var duration: TimeInterval
    }

    /// QQ 音乐同样存在「Live/翻唱」无歌词的情况，按分数依次试前几个候选。
    private func qqLyric(for track: Track) async -> LyricReply {
        let matches = await qqMatches(track)
        guard !matches.isEmpty else { return LyricReply() }

        for song in matches.prefix(3) {
            var comps = URLComponents(string: "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg")!
            comps.queryItems = [
                URLQueryItem(name: "songmid", value: song.mid),
                URLQueryItem(name: "format", value: "json"),
                // 不让服务端 base64 一层，直接拿 \n 分行的 LRC
                URLQueryItem(name: "nobase64", value: "1"),
                URLQueryItem(name: "g_tk", value: "5381")
            ]
            guard let json = await requestJSON(comps.url,
                                              referer: "https://y.qq.com/portal/player.html") else { continue }
            guard let lrc = json["lyric"] as? String,
                  !lrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                NSLog("[lyrics] QQ音乐《\(song.title)》无歌词，试下一个候选")
                continue
            }
            // QQ 没有「纯音乐」字段，靠占位文本（「此歌曲为没有填词的纯音乐，请您欣赏」）
            return LyricReply(lrc: lrc)
        }
        return LyricReply()
    }

    private func qqMatches(_ track: Track) async -> [QQSong] {
        let keyword = "\(searchTitle(track.title)) \(track.artist)"
        let candidates = await qqSearch(keyword: keyword)
        guard !candidates.isEmpty else {
            NSLog("[lyrics] QQ音乐无候选：\(keyword)")
            return []
        }

        let sameVersion = candidates.filter {
            !isVersionMismatch(title: $0.title, album: $0.album, for: track)
        }
        if sameVersion.count != candidates.count {
            NSLog("[lyrics] QQ音乐剔除 \(candidates.count - sameVersion.count) 个版本不符的候选")
        }

        let scored = sameVersion
            .map { ($0, score(title: $0.title, artist: $0.artist, album: $0.album,
                              duration: $0.duration, for: track)) }
            .filter { $0.1 >= 55 }
            .sorted { $0.1 > $1.1 }

        NSLog("[lyrics] QQ音乐 \(sameVersion.count) 个候选，通过 \(scored.count) 个，最佳：\(scored.first.map { "\($0.0.title)/\($0.0.artist)/\(Int($0.0.duration))s(\(Int($0.1))分)" } ?? "无")")
        return scored.map { $0.0 }
    }

    private func qqSearch(keyword: String) async -> [QQSong] {
        var comps = URLComponents(string: "https://c.y.qq.com/soso/fcgi-bin/client_search_cp")!
        comps.queryItems = [
            URLQueryItem(name: "w", value: keyword),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "n", value: "20"),
            URLQueryItem(name: "p", value: "1"),
            URLQueryItem(name: "new_json", value: "1")
        ]
        guard let json = await requestJSON(comps.url, referer: "https://y.qq.com"),
              let data = json["data"] as? [String: Any],
              let songBlock = data["song"] as? [String: Any],
              let list = songBlock["list"] as? [[String: Any]] else { return [] }

        return list.compactMap { raw in
            // new_json=1 用 mid/title/album.name，老格式用 songmid/songname/albumname
            let mid = (raw["mid"] as? String) ?? (raw["songmid"] as? String) ?? ""
            let title = (raw["title"] as? String) ?? (raw["songname"] as? String) ?? ""
            guard !mid.isEmpty, !title.isEmpty else { return nil }
            let artists = (raw["singer"] as? [[String: Any]] ?? [])
                .compactMap { $0["name"] as? String }
            let album = ((raw["album"] as? [String: Any])?["name"] as? String)
                ?? (raw["albumname"] as? String) ?? ""
            // new_json 的 interval 是秒
            let seconds = (raw["interval"] as? NSNumber)?.doubleValue ?? 0
            return QQSong(mid: mid,
                          title: title,
                          artist: artists.joined(separator: "/"),
                          album: album,
                          duration: seconds)
        }
    }

    // MARK: LRCLIB

    private func lrclibLyric(for track: Track) async -> LyricReply {
        var comps = URLComponents(string: "https://lrclib.net/api/get")!
        comps.queryItems = [
            URLQueryItem(name: "artist_name", value: track.artist),
            URLQueryItem(name: "track_name", value: searchTitle(track.title)),
            URLQueryItem(name: "album_name", value: track.album),
            URLQueryItem(name: "duration", value: String(Int(track.duration.rounded())))
        ]
        guard let json = await requestJSON(comps.url, referer: nil) else { return LyricReply() }
        // LRCLIB 对纯音乐返回 instrumental=true 且两道歌词字段皆空
        if (json["instrumental"] as? Bool) == true {
            return LyricReply(lrc: nil, instrumental: true)
        }
        if let synced = json["syncedLyrics"] as? String, !synced.isEmpty { return LyricReply(lrc: synced) }
        if let plain = json["plainLyrics"] as? String, !plain.isEmpty { return LyricReply(lrc: plain) }
        return LyricReply()
    }

    // MARK: 封面

    /// macOS 15.4+ 起 MediaRemote 不再提供 ArtworkData，封面改为按匹配到的
    /// 网易云歌曲 id 取专辑图，缓存到本地（同一首歌只下一次）。
    func cover(for track: Track) async -> Data? {
        guard !track.isEmpty else { return nil }
        let key = track.identity
        if let cached = try? Data(contentsOf: coverCacheURL(key)), !cached.isEmpty { return cached }

        var songID = matchedSongID[key]
        if songID == nil {
            songID = await neteaseBestMatch(track)?.id
            if let found = songID { matchedSongID[key] = found }
        }
        guard let songID else { return nil }
        guard let urlString = await neteaseCoverURL(songID: songID),
              let url = URL(string: urlString) else { return nil }
        guard let data = await download(url) else { return nil }
        try? data.write(to: coverCacheURL(key), options: .atomic)
        return data
    }

    private func neteaseCoverURL(songID: Int) async -> String? {
        var comps = URLComponents(string: "https://music.163.com/api/song/detail")!
        comps.queryItems = [URLQueryItem(name: "ids", value: "[\(songID)]")]
        guard let json = await requestJSON(comps.url, referer: "https://music.163.com"),
              let songs = json["songs"] as? [[String: Any]],
              let album = songs.first?["album"] as? [String: Any],
              let pic = album["picUrl"] as? String, !pic.isEmpty else { return nil }
        // 网易云返回的封面地址是 http，App Transport Security 会拦，统一升级为 https
        return pic.replacingOccurrences(of: "http://", with: "https://")
    }

    private func download(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              !data.isEmpty else { return nil }
        return data
    }

    // MARK: 版本处理

    /// 版本标记 → 归一后的类别。括号里出现这些词，代表「另一个版本」：
    /// 既不能从搜索词里剥掉，也不能拿这个版本的歌词去配另一个版本
    /// （Live 版的正文、时间轴和录音室版完全对不上）。
    private static let versionMarkers: [(String, String)] = [
        // 拉丁词按词边界匹配，避免「Come Alive」撞上 live、「Demons」撞上 demo
        ("live", "live"), ("acoustic", "acoustic"), ("unplugged", "acoustic"),
        ("instrumental", "instrumental"), ("inst", "instrumental"),
        ("karaoke", "karaoke"), ("cover", "cover"),
        ("remix", "remix"), ("demo", "demo"),
        ("ver", "version"), ("version", "version"),
        ("现场", "live"), ("演唱会", "live"),
        ("纯音乐", "instrumental"), ("伴奏", "instrumental"),
        ("不插电", "acoustic"), ("翻唱", "cover"), ("混音", "remix")
    ]

    /// 版本签名：标题和专辑一起看——有些播放器标题是干净的，但专辑名是「某某演唱会」。
    private func versionSignature(title: String, album: String) -> Set<String> {
        var signature: Set<String> = []
        for text in [title, album] {
            let lower = text.lowercased()
            for (marker, category) in Self.versionMarkers {
                if marker.unicodeScalars.allSatisfy({ $0.isASCII }) {
                    if lower.range(of: "\\b\(marker)\\b", options: .regularExpression) != nil {
                        signature.insert(category)
                    }
                } else if lower.contains(marker) {
                    signature.insert(category)
                }
            }
        }
        return signature
    }

    private func isVersionMismatch(title: String, album: String, for track: Track) -> Bool {
        versionSignature(title: title, album: album)
            != versionSignature(title: track.title, album: track.album)
    }

    /// 交给各源搜索的歌名：从结尾一层层剥括号，碰到版本标记／编号就停。
    /// 「晴天 (Official Video)」→「晴天」；「晴天 (Live)」原样保留。
    private func searchTitle(_ title: String) -> String {
        let pairs: [(Character, Character)] = [("(", ")"), ("（", "）"), ("[", "]"), ("【", "】")]
        var result = title.trimmingCharacters(in: .whitespaces)
        while let last = result.last, let pair = pairs.first(where: { $0.1 == last }),
              let open = result.lastIndex(of: pair.0), open > result.startIndex {
            let inner = String(result[result.index(after: open)..<result.index(before: result.endIndex)])
            if !versionSignature(title: inner, album: "").isEmpty || isNumbering(inner) {
                break
            }
            let stripped = String(result[result.startIndex..<open]).trimmingCharacters(in: .whitespaces)
            guard !stripped.isEmpty else { break }
            result = stripped
        }
        return result
    }

    /// 「(1)」「(2)」这种明说第几个的编号要保留，否则会串到别的曲目
    private func isNumbering(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && trimmed.allSatisfy { $0.isNumber }
    }

    // MARK: 匹配打分

    /// 播放器给到的 title/artist 是准确的，所以这里只要求：
    /// 标题能对上（精确最高），歌手对上是强信号，时长只做加减分不做硬门槛
    /// —— 否则翻唱/现场版会全部被时长过滤掉，正版反而排不进来。
    private func score(title: String, artist: String, album: String,
                       duration: TimeInterval, for track: Track) -> Double {
        let songTitle = normalize(title)
        let wantTitle = normalize(track.title)
        guard !songTitle.isEmpty, !wantTitle.isEmpty else { return 0 }

        var total: Double = 0
        if songTitle == wantTitle {
            total += 60
        } else if songTitle.contains(wantTitle) || wantTitle.contains(songTitle) {
            total += 30
        } else {
            return 0
        }

        let songArtist = normalize(artist)
        let wantArtist = normalize(track.artist)
        if !songArtist.isEmpty, !wantArtist.isEmpty {
            if songArtist.contains(wantArtist) || wantArtist.contains(songArtist) {
                total += 30
            } else {
                total -= 20
            }
        }

        if track.duration > 0, duration > 0 {
            let diff = abs(duration - track.duration)
            if diff < 2 { total += 20 }
            else if diff < 6 { total += 10 }
            else if diff > 25 { total -= 10 }
        }

        // 专辑名一致是额外的确认信号
        if !album.isEmpty, !track.album.isEmpty,
           normalize(album) == normalize(track.album) {
            total += 5
        }
        return total
    }

    /// 去掉空格、标点、大小写差异，只留文字用于比对
    private func normalize(_ s: String) -> String {
        let dropped = CharacterSet.whitespacesAndNewlines
            .union(.punctuationCharacters)
            .union(.symbols)
        return String(s.lowercased().unicodeScalars.filter { !dropped.contains($0) })
    }

    // MARK: 网络

    private func requestJSON(_ url: URL?, referer: String?) async -> [String: Any]? {
        guard let url else { return nil }
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if let referer { request.setValue(referer, forHTTPHeaderField: "Referer") }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            guard (200..<300).contains(http.statusCode) else {
                NSLog("[lyrics] HTTP \(http.statusCode) \(url.host ?? "")")
                return nil
            }
            return try JSONSerialization.jsonObject(with: data) as? [String: Any]
        } catch {
            NSLog("[lyrics] 请求失败 \(url.host ?? "?"): \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: 缓存

    private func cacheURL(_ key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return cacheDir.appendingPathComponent("\(name).lrc")
    }

    private func coverCacheURL(_ key: String) -> URL {
        cacheURL(key).deletingPathExtension().appendingPathExtension("jpg")
    }

    private func loadCache(_ key: String) -> ParsedLyrics? {
        let url = cacheURL(key)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var body = text
        var source = "缓存"
        if body.hasPrefix("#src:") {
            if let newline = body.firstIndex(of: "\n") {
                source = String(body[body.index(body.startIndex, offsetBy: 5)..<newline])
                body = String(body[body.index(after: newline)...])
            }
        }
        // 纯音乐缓存：没有歌词正文，只有状态标记，避免每次播放都重新搜一轮
        if body.hasPrefix("#kind:instrumental") {
            var result = ParsedLyrics()
            result.isInstrumental = true
            result.source = source
            return result
        }

        let parsed = LRCParser.parse(body)
        guard !parsed.isEmpty else { return nil }
        var result = parsed
        result.source = source
        return result
    }

    private func saveCache(_ key: String, _ text: String, source: String) {
        let body = "#src:\(source)\n" + text
        try? body.write(to: cacheURL(key), atomically: true, encoding: .utf8)
    }

    private func saveInstrumentalCache(_ key: String, source: String) {
        let body = "#src:\(source)\n#kind:instrumental\n"
        try? body.write(to: cacheURL(key), atomically: true, encoding: .utf8)
    }
}
