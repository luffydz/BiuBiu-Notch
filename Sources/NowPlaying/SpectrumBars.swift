import SwiftUI
import Combine

/// 频谱数据源。单独成对象，避免它 20Hz 的更新把整个面板都带着重绘。
@MainActor
final class SpectrumModel: ObservableObject {
    static let bandCount = 14

    @Published private(set) var levels: [CGFloat] = Array(repeating: 0, count: bandCount)
    /// 由 MusicSession 同步过来：暂停时波形落下
    var isPlaying = false

    private var timer: Timer?
    private var phase: CGFloat = 0

    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func setLevels(_ values: [CGFloat]) {
        levels = values
    }

    /// 说明：当前是跟随播放状态起伏的占位波形；接入真实音频频谱后
    /// 只需替换这里的数据来源，视图侧不动。
    private func step() {
        phase += 0.22
        var next = levels
        for i in next.indices {
            let target: CGFloat
            if isPlaying {
                let a = sin(phase * (0.7 + Double(i) * 0.11))
                let b = sin(phase * (1.9 + Double(i) * 0.07) + Double(i))
                let energy = CGFloat((a + b) * 0.25 + 0.45)
                let tilt = 1.0 - CGFloat(i) / CGFloat(next.count) * 0.55
                target = max(0.08, min(1, energy * tilt))
            } else {
                target = 0
            }
            let k: CGFloat = target > next[i] ? 0.55 : 0.18
            next[i] += (target - next[i]) * k
        }
        levels = next
    }
}

/// 频谱柱：数据来自 SpectrumModel（0…1）
struct SpectrumBars: View {
    var levels: [CGFloat]
    var color: Color = .white
    var barWidth: CGFloat = 2
    var spacing: CGFloat = 2
    var maxHeight: CGFloat = 15

    var body: some View {
        HStack(alignment: .center, spacing: spacing) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule(style: .continuous)
                    .fill(color.opacity(0.9))
                    .frame(width: barWidth, height: height(for: level))
            }
        }
        .frame(height: maxHeight)
    }

    private func height(for level: CGFloat) -> CGFloat {
        let clamped = min(max(level, 0), 1)
        return max(barWidth, clamped * maxHeight)
    }
}
