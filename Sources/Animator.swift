import Foundation
import QuartzCore

/// 简单的逐帧动画器：用 60Hz 定时器把 value 从当前值过渡到目标值。
/// 不依赖 SwiftUI 隐式动画，行为可预测，也方便截图验证。
@MainActor
final class Animator: ObservableObject {
    @Published private(set) var value: CGFloat = 0

    private var timer: Timer?
    private var from: CGFloat = 0
    private var to: CGFloat = 0
    private var startTime: CFTimeInterval = 0
    private var duration: Double = 0.36

    func animate(to target: CGFloat, duration: Double? = nil) {
        timer?.invalidate()
        from = value
        to = target
        self.duration = duration ?? (target > value ? 0.5 : 0.34)
        startTime = CACurrentMediaTime()

        if abs(to - from) < 0.001 {
            value = to
            return
        }

        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func step() {
        let elapsed = CACurrentMediaTime() - startTime
        var progress = duration > 0 ? elapsed / duration : 1
        if progress >= 1 { progress = 1 }

        // easeOutCubic：单调收敛，不回弹，避免中途超出窗口被裁切
        let x = 1 - Double(progress)
        let eased = 1 - x * x * x

        value = from + (to - from) * CGFloat(eased)

        if progress >= 1 {
            value = to
            timer?.invalidate()
            timer = nil
        }
    }
}
