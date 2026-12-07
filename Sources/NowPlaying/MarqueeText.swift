import SwiftUI
import AppKit

/// 单行文字：放得下静态显示；放不下就左移滚动，两端各停一下（跑马灯）。
struct MarqueeText: View {
    let text: String
    var nsFont: NSFont = .systemFont(ofSize: 12, weight: .medium)
    var color: Color = .white
    /// 滚动速度 pt/秒
    var speed: CGFloat = 26
    /// 两端停留时间
    var hold: TimeInterval = 1.3

    var body: some View {
        let textWidth = measuredWidth
        GeometryReader { geo in
            let available = geo.size.width
            if textWidth <= available || textWidth <= 0 {
                label
                    .frame(width: available, alignment: .leading)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    let distance = textWidth - available
                    let scrollTime = max(0.1, Double(distance / speed))
                    let cycle = scrollTime + hold * 2
                    let t = context.date.timeIntervalSinceReferenceDate
                    let phase = t.truncatingRemainder(dividingBy: cycle)
                    label
                        .fixedSize()
                        .offset(x: offset(phase: phase, distance: distance, scrollTime: scrollTime))
                        .frame(width: available, alignment: .leading)
                        .clipped()
                }
            }
        }
        .frame(height: nsFont.pointSize + 3)
    }

    private var label: some View {
        Text(text)
            .font(Font(nsFont))
            .foregroundStyle(color)
            .lineLimit(1)
    }

    private func offset(phase: TimeInterval, distance: CGFloat, scrollTime: TimeInterval) -> CGFloat {
        if phase < hold { return 0 }
        if phase < hold + scrollTime {
            let progress = (phase - hold) / scrollTime
            return -distance * CGFloat(progress)
        }
        return -distance
    }

    private var measuredWidth: CGFloat {
        (text as NSString).size(withAttributes: [.font: nsFont]).width
    }
}
