import Foundation
import AppKit

/// Apple 签名宿主进程（自带 MediaRemote 所需的 entitlement）
private let OSA_SCRIPT_PATH = "/usr/bin/osascript"

/// 读取系统「正在播放」信息（Apple Music、网易云音乐等）。
///
/// 为什么这么绕：macOS 15.4 起私有框架 MediaRemote 只对带 Apple entitlement 的
/// 系统进程开放，自签 App 直接调用会被 mediaremoted 拒绝
/// （`kMRMediaRemoteFrameworkErrorDomain / 3 / Operation not permitted`）。
/// 唯一可用办法是借 Apple 签名的宿主进程 `/usr/bin/osascript` 去读
/// `MRNowPlayingRequest`，再把结果以 JSON 交回来。全程不需要任何 TCC 授权。
@MainActor
final class NowPlayingMonitor: ObservableObject {
    /// 对外快照：换歌 / 播放状态变化 / 来源变化时才更新；
    /// 播放位置由 Track.position(at:) 按时钟推算，不依赖每秒推送。
    @Published private(set) var track: Track?

    /// 系统里有播放器（拿到了 playerPath），但这一拍读不到曲目元数据。
    /// 常见于网易云用「播放全部」起播的瞬间，或客户端把 Now Playing 会话丢了。
    /// 它不是「没在播放」，界面要说清楚，否则用户以为音乐停了。
    @Published private(set) var stalledBundle: String?

    private var timer: Timer?
    private let interval: TimeInterval
    private var polling = false
    private var latest: Track?

    private let scriptURL: URL
    private let workQueue = DispatchQueue(label: "quicktasks.nowplaying", qos: .utility)
    private var consecutiveFailures = 0

    init(interval: TimeInterval = 1.0) {
        self.interval = interval

        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                              in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("QuickTasks", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        scriptURL = dir.appendingPathComponent("nowplaying.js")
        writeScriptIfNeeded()
    }

    var isAvailable: Bool { FileManager.default.isExecutableFile(atPath: OSA_SCRIPT_PATH) }

    func start() {
        guard isAvailable, timer == nil else { return }
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        poll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// 播放控制按钮用：命令发出后立刻回读一次，不等下一个轮询周期
    func refreshNow() {
        poll()
    }

    // MARK: 轮询

    private func poll() {
        guard !polling else { return }
        polling = true
        let script = scriptURL
        workQueue.async { [weak self] in
            let payload = Self.runOsaScript(script)
            Task { @MainActor in
                self?.apply(payload)
                self?.polling = false
            }
        }
    }

    /// 在后台线程执行 osascript，禁止在主线程阻塞
    nonisolated private static func runOsaScript(_ script: URL) -> RawPayload? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: OSA_SCRIPT_PATH)
        process.arguments = ["-l", "JavaScript", script.path]

        // JXA 的 console.log 写的是 stderr，所以两个管道合并后再按行解析
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            NSLog("[nowplaying] 启动 osascript 失败: \(error.localizedDescription)")
            return nil
        }

        // 看门狗：osascript 卡死时强制结束，避免轮询被永久占用
        let watchdog = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 4, execute: watchdog)

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()

        // 取最后一行能解析的 JSON（前面可能有框架警告等噪声）
        let decoder = JSONDecoder()
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() where !line.isEmpty {
            if let payload = try? decoder.decode(RawPayload.self, from: Data(line)) {
                return payload
            }
        }
        return nil
    }

    private func apply(_ payload: RawPayload?) {
        guard let payload, payload.ok else {
            consecutiveFailures += 1
            // 偶发失败（脚本被系统限流等）不急着清空界面
            if consecutiveFailures >= 3 {
                latest = nil
                if track != nil { track = nil }
                // 连脚本都读不回来时状态未知，别继续声称"有播放器"
                stalledBundle = nil
            }
            return
        }
        consecutiveFailures = 0

        guard payload.empty != true, let title = payload.title, !title.isEmpty else {
            latest = nil
            if track != nil { track = nil }
            // 有播放器路径但没元数据：状态未知，不是"没在播放"
            stalledBundle = payload.bundle
            return
        }
        stalledBundle = nil

        var t = Track()
        t.title = title
        t.artist = payload.artist ?? ""
        t.album = payload.album ?? ""
        t.duration = payload.duration ?? 0
        t.elapsed = payload.elapsed ?? 0
        t.rate = payload.rate ?? 0
        t.isPlaying = t.rate > 0
        t.timestamp = payload.tsMs.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
        t.sourceBundleID = payload.bundle
        // 封面不由 MediaRemote 提供，由封面/歌词抓取层填充
        if let keep = latest, keep.identity == t.identity { t.artworkData = keep.artworkData }

        // 换歌/播放状态变化属于内容变化；拖动进度、暂停恢复只会改锚点（elapsed+timestamp），
        // 这类变化同样必须发布，否则界面会用旧锚点自己往前跑。
        let contentChanged = !t.sameContent(as: latest)
        let anchorChanged: Bool = {
            guard let old = latest else { return true }
            if abs(old.elapsed - t.elapsed) > 0.5 { return true }
            if abs(old.rate - t.rate) > 0.001 { return true }
            if abs(old.timestamp.timeIntervalSince(t.timestamp)) > 0.5 { return true }
            return false
        }()
        latest = t
        if contentChanged || anchorChanged { track = t }
    }

    // MARK: JXA 脚本

    private func writeScriptIfNeeded() {
        let script = Self.scriptSource
        if let current = try? String(contentsOf: scriptURL, encoding: .utf8), current == script {
            return
        }
        try? script.write(to: scriptURL, atomically: true, encoding: .utf8)
    }

    private static let scriptSource = #"""
    ObjC.import('Foundation');
    function emit(o) { console.log(JSON.stringify(o)); }
    try {
      $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework').load;
      var R = $.NSClassFromString('MRNowPlayingRequest');
      if (!R) {
        emit({ ok: false, error: 'no-class' });
      } else {
        var item = R.localNowPlayingItem;
        var path = R.localNowPlayingPlayerPath;
        var info = item && item.nowPlayingInfo ? ObjC.deepUnwrap(item.nowPlayingInfo) : null;
        if (!info || !info['kMRMediaRemoteNowPlayingInfoTitle']) {
          // 没元数据也要把播放器路径带回去：有路径 = 有播放器，只是信息没上报
          emit({
            ok: true,
            empty: true,
            bundle: path && path.client ? ObjC.unwrap(path.client.bundleIdentifier) : null
          });
        } else {
          var ts = info['kMRMediaRemoteNowPlayingInfoTimestamp'];
          emit({
            ok: true,
            bundle: path && path.client ? ObjC.unwrap(path.client.bundleIdentifier) : null,
            title: info['kMRMediaRemoteNowPlayingInfoTitle'],
            artist: info['kMRMediaRemoteNowPlayingInfoArtist'],
            album: info['kMRMediaRemoteNowPlayingInfoAlbum'],
            duration: info['kMRMediaRemoteNowPlayingInfoDuration'],
            elapsed: info['kMRMediaRemoteNowPlayingInfoElapsedTime'],
            rate: info['kMRMediaRemoteNowPlayingInfoPlaybackRate'],
            tsMs: ts instanceof Date ? ts.getTime() : null
          });
        }
      }
    } catch (e) { emit({ ok: false, error: String(e) }); }
    """#
}

/// osascript 返回的单行 JSON
private struct RawPayload: Decodable {
    var ok: Bool
    var empty: Bool?
    var bundle: String?
    var title: String?
    var artist: String?
    var album: String?
    var duration: Double?
    var elapsed: Double?
    var rate: Double?
    var tsMs: Double?
    var error: String?
}
