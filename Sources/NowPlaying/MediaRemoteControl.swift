import Foundation

/// 系统级播放控制：上一首 / 下一首 / 播放暂停。
///
/// 走 MediaRemote 私有框架的 `MRMediaRemoteSendCommand`——命令发给系统「当前正在播放」
/// 的那个播放器，所以 Apple Music、网易云、QQ 音乐、Spotify 共用同一套按钮，不用逐个适配。
///
/// 为什么这条能用、而读取元数据要绕 osascript：读取走的是新 ObjC 接口
/// `MRNowPlayingRequest`，macOS 15.4 起要求 Apple entitlement；发送是老的 C 接口，
/// 不设这道闸。实测自签进程调用返回 true 且能控制播放。
enum MediaRemoteControl {
    /// 取值即 MediaRemote 框架里的 MRMediaRemoteCommand 枚举
    enum Command: Int32 {
        case play = 0
        case pause = 1
        case togglePlayPause = 2
        case nextTrack = 4
        case previousTrack = 5
    }

    private typealias SendCommand = @convention(c) (Int32, CFDictionary?) -> Bool

    /// 进程内只 dlopen 一次；失败就一直是 nil，按钮点了只打日志不崩
    private static let send: SendCommand? = {
        let path = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"
        guard let handle = dlopen(path, RTLD_NOW),
              let symbol = dlsym(handle, "MRMediaRemoteSendCommand") else {
            NSLog("[media] MediaRemote 加载失败，播放控制不可用")
            return nil
        }
        return unsafeBitCast(symbol, to: SendCommand.self)
    }()

    @discardableResult
    static func send(_ command: Command) -> Bool {
        guard let send else { return false }
        // 参数 2 传 nil 表示不带额外选项，命令会落到系统当前播放器
        let ok = send(command.rawValue, nil)
        NSLog("[media] 发送 \(command) -> \(ok)")
        return ok
    }
}
