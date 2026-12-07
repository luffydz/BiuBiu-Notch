import SwiftUI
import AppKit

/// 收起态音乐胶囊内容。
///
/// 关键约束：物理刘海中间那块屏幕**没有可见像素**，所以内容只能放在刘海左右两侧，
/// 中间必须留纯黑。左侧放封面 + 跑马灯歌名，右侧放频谱柱。
struct MusicPillView: View {
    var track: Track
    var artwork: NSImage?
    @ObservedObject var spectrum: SpectrumModel
    /// 中间被物理刘海遮挡的宽度
    var notchWidth: CGFloat
    var totalWidth: CGFloat
    var height: CGFloat

    private var sideWidth: CGFloat { max(0, (totalWidth - notchWidth) / 2) }

    var body: some View {
        HStack(spacing: 0) {
            leading
                .frame(width: sideWidth, height: height, alignment: .leading)
            Color.black
                .frame(width: notchWidth, height: height)
            trailing
                .frame(width: sideWidth, height: height, alignment: .trailing)
        }
        .frame(width: totalWidth, height: height)
    }

    private var leading: some View {
        HStack(spacing: 6) {
            cover
            // 空间太窄时歌名只会露出两三个字，反而不如不显示
            if sideWidth >= 84 {
                MarqueeText(text: track.title,
                            nsFont: .systemFont(ofSize: 11, weight: .semibold),
                            color: .white.opacity(0.92))
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 2)
    }

    private var trailing: some View {
        SpectrumBars(levels: Array(spectrum.levels.prefix(8)), barWidth: 2, spacing: 1.5)
            .padding(.trailing, 12)
            .padding(.leading, 2)
    }

    @ViewBuilder
    private var cover: some View {
        if let artwork {
            Image(nsImage: artwork)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.white.opacity(0.16))
                .frame(width: 20, height: 20)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                )
        }
    }
}

/// 收起态：有播放器但读不到曲目信息时的胶囊。
/// 约束跟 MusicPillView 一样——左边放图标和提示，中间必须留纯黑，右边留空。
struct UnknownPlayerPill: View {
    var notchWidth: CGFloat
    var totalWidth: CGFloat
    var height: CGFloat
    var title: String

    private var sideWidth: CGFloat { max(0, (totalWidth - notchWidth) / 2) }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(0.16))
                    .frame(width: 20, height: 20)
                    .overlay(
                        Image(systemName: "music.note")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                    )

                // 空间太窄时字只会露出两三个，不如不显示
                if sideWidth >= 84 {
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 2)
            .frame(width: sideWidth, height: height, alignment: .leading)

            Color.black
                .frame(width: notchWidth, height: height)

            Color.clear
                .frame(width: sideWidth, height: height)
        }
        .frame(width: totalWidth, height: height)
    }
}
