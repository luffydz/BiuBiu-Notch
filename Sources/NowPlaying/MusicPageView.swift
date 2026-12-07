import SwiftUI
import AppKit
import Combine

/// 展开态「音乐」页：封面 + 歌名 + 进度 + 歌词。
struct MusicPageView: View {
    @EnvironmentObject private var music: MusicSession

    var body: some View {
        Group {
            if let track = music.track, !track.isEmpty {
                VStack(spacing: 9) {
                    info(track)
                    transport
                    LyricsView()
                        .frame(maxHeight: .infinity)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 2)
            } else if music.playerUnknown {
                // 有播放器但读不到曲目：不是"没在播放"，控制按钮照样能用
                VStack(spacing: 10) {
                    empty
                    transport
                        .padding(.bottom, 2)
                }
                .padding(.horizontal, 18)
            } else {
                empty
            }
        }
    }

    private func info(_ track: Track) -> some View {
        HStack(alignment: .top, spacing: 11) {
            cover
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1)
                Text(track.artist + (track.album.isEmpty ? "" : " · \(track.album)"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                ProgressLine(track: track)
                    .padding(.top, 3)
            }
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private var cover: some View {
        if let artwork = music.artwork {
            Image(nsImage: artwork)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.12))
                .frame(width: 54, height: 54)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: 16, weight: .light))
                        .foregroundStyle(.white.opacity(0.4))
                )
        }
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: music.playerUnknown ? "music.note" : "music.note.list")
                .font(.system(size: 20, weight: .light))
            Text(music.playerUnknown ? "播放器信息不可用" : "当前没有播放")
                .font(.system(size: 12, weight: .medium))
            if music.playerUnknown {
                Text("播放控制仍可用")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.22))
            }
        }
        .foregroundStyle(.white.opacity(0.3))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 播放控制

    /// 上一首 / 播放暂停 / 下一首，命令发给系统当前播放器
    private var transport: some View {
        HStack(spacing: 22) {
            TransportButton(symbol: "backward.fill", size: 12) { music.playPrevious() }
            TransportButton(symbol: music.isPlaying ? "pause.fill" : "play.fill", size: 15) {
                music.togglePlayPause()
            }
            TransportButton(symbol: "forward.fill", size: 12) { music.playNext() }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct TransportButton: View {
    let symbol: String
    var size: CGFloat = 13
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(.white.opacity(hovered ? 1 : 0.78))
                .frame(width: 34, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(hovered ? 0.1 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

// MARK: - 进度

private struct ProgressLine: View {
    let track: Track

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let position = track.position(at: context.date)
            let fraction = track.duration > 0
                ? min(max(CGFloat(position / track.duration), 0), 1)
                : 0

            VStack(spacing: 3) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.13))
                        Capsule()
                            .fill(Color.white.opacity(0.72))
                            .frame(width: geo.size.width * fraction)
                    }
                }
                .frame(height: 3)

                HStack(spacing: 0) {
                    Text(Self.timeText(position))
                    Spacer(minLength: 0)
                    Text(Self.timeText(track.duration))
                }
                .font(.system(size: 9))
                .foregroundStyle(.white.opacity(0.3))
            }
        }
    }

    static func timeText(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - 歌词

struct LyricsView: View {
    @EnvironmentObject private var music: MusicSession

    var body: some View {
        Group {
            if music.lyrics?.isInstrumental == true {
                // 源明确标记为纯音乐，不显示占位歌词文本
                message("纯音乐")
            } else if let lyrics = music.lyrics, !lyrics.isEmpty {
                if lyrics.hasTimestamps {
                    timedLyrics(lyrics)
                } else {
                    plainLyrics(lyrics)
                }
            } else {
                placeholder
            }
        }
    }

    private func timedLyrics(_ lyrics: ParsedLyrics) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
                        let active = index == music.currentLineIndex
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? Color.white : Color.white.opacity(0.38))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(index)
                    }
                }
                .padding(.vertical, 4)
            }
            .onAppear {
                guard let index = music.currentLineIndex else { return }
                proxy.scrollTo(index, anchor: .center)
            }
            // 高亮行由 MusicSession 定时算好，这里只负责滚动
            .onChange(of: music.currentLineIndex) { _, newValue in
                guard let newValue else { return }
                withAnimation(.easeInOut(duration: 0.28)) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
        }
    }

    private func plainLyrics(_ lyrics: ParsedLyrics) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { _, line in
                    Text(line.text.isEmpty ? " " : line.text)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var placeholder: some View {
        message(music.track == nil ? "未在播放" : (music.lyricsSettled ? "无匹配歌词" : "歌词获取中…"))
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.28))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
