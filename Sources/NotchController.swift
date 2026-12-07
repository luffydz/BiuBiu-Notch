import AppKit
import SwiftUI

/// 管理刘海面板：收起态小条、展开动画、悬停检测。
///
/// 窗口尺寸固定为展开后的大小，收起时形状只是一小块，
/// 同时打开 `ignoresMouseEvents` 让点击穿透，避免透明区域挡住菜单栏和桌面。
@MainActor
final class NotchController: ObservableObject {
    private let store: TaskStore
    private let snapshotMode = ProcessInfo.processInfo.environment["QT_SNAPSHOT"] != nil
        || ProcessInfo.processInfo.environment["QT_FRAMES"] != nil

    let state = NotchState()
    /// 音乐功能的数据源（曲目/封面/歌词/频谱）
    let music = MusicSession()
    /// 剪贴板历史（只记纯文字）
    let clipboard: ClipboardStore
    /// 用户偏好
    let settings: AppSettings
    private var panelWindow: NotchPanel?
    private var placement: NotchGeometry.Placement?
    private var timer: Timer?
    private var scrollMonitor: Any?
    private var swipeAccum: CGFloat = 0
    private var swipeFlush: DispatchWorkItem?
    /// 一次手势只翻一页，抬手停顿后才解锁
    private var swipeLocked = false
    private var lastScrollTime = Date.distantPast
    private var collapseWork: DispatchWorkItem?

    private(set) var isExpanded = false
    private var lastInside = Date.distantPast

    var panelForSnapshot: NSWindow? { panelWindow }

    /// 开发调试：把状态变化写到文件，方便自动化验证
    private func logState(_ value: String) {
        guard let path = ProcessInfo.processInfo.environment["QT_STATE_LOG"] else { return }
        let line = "\(Date().timeIntervalSince1970) \(value)\n"
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(line.data(using: .utf8)!)
            handle.closeFile()
        } else {
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    init(store: TaskStore, settings: AppSettings, clipboard: ClipboardStore) {
        self.store = store
        self.settings = settings
        self.clipboard = clipboard
    }

    func setup() {
        // 启动默认页由设置决定（0 任务 / 1 音乐 / 2 剪贴板）
        state.page = settings.defaultPage.rawValue
        rebuild()
        if snapshotMode {
            // 快照模式：默认用假曲目验证布局；QT_MUSIC_LIVE=1 时接真实播放
            if ProcessInfo.processInfo.environment["QT_MUSIC_LIVE"] != nil {
                music.start()
            } else {
                music.loadSnapshotTrack()
            }
        } else {
            music.start()
            // 快照模式不监听剪贴板，避免截图时列表内容随系统剪贴板变化
            clipboard.start()
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.rebuild() }
        }
        startTimer()
        setupSwipe()
    }

    // MARK: 双指左右滑动切页

    private func setupSwipe() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            let consumed = MainActor.assumeIsolated { self.handleScroll(event) }
            // 横向事件必须吃掉：否则会漏给内部 ScrollView，把内容横向滚出面板
            return consumed ? nil : event
        }
    }

    /// 返回 true 表示已消费该事件
    private func handleScroll(_ event: NSEvent) -> Bool {
        guard isExpanded else {
            resetSwipe()
            return false
        }

        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        let horizontal = abs(dx) > 0.01 && abs(dx) >= abs(dy)

        // 惯性阶段（手指已离开）不参与判定，也绝不能延长解锁定时器，
        // 否则抬手后的惯性会持续把锁定时间往后推，表现为「滑一次就不响应了」。
        if event.momentumPhase != [] {
            return horizontal
        }

        let now = Date()
        // 新手势开始：手指刚按下，或距上次事件已停顿 —— 立即解锁
        if event.phase == .began || event.phase == .mayBegin
            || now.timeIntervalSince(lastScrollTime) > 0.35 {
            swipeLocked = false
            swipeAccum = 0
            swipeFlush?.cancel()
        }
        lastScrollTime = now

        guard horizontal else { return false }

        swipeAccum += dx

        // 达到阈值立刻翻页，不等手势结束，避免手感发滞
        if !swipeLocked, abs(swipeAccum) >= 30 {
            let goNext = swipeAccum < 0
            swipeAccum = 0
            swipeLocked = true
            withAnimation(.easeInOut(duration: 0.26)) {
                if goNext { state.next() } else { state.previous() }
            }
        }

        scheduleSwipeFlush()
        return true
    }

    /// 手势没有可靠的结束回调（不同设备 phase 表现不一致），用静默判定：
    /// 停手 0.22s 后结算累计位移
    private func scheduleSwipeFlush() {
        swipeFlush?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.swipeAccum = 0
            self.swipeLocked = false
        }
        swipeFlush = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
    }

    private func resetSwipe() {
        swipeAccum = 0
        swipeLocked = false
        lastScrollTime = .distantPast
        swipeFlush?.cancel()
        swipeFlush = nil
    }

    private func startTimer() {
        guard !snapshotMode, timer == nil else { return }
        let t = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: 窗口

    private func rebuild() {
        panelWindow?.orderOut(nil)
        panelWindow = nil

        let placement = NotchGeometry.placement()
        self.placement = placement

        // 窗口始终是展开后的尺寸：动画全部在 SwiftUI 内部完成，窗口不参与缩放
        // 不要开窗口阴影：窗口内容大部分是透明的，系统按 alpha 生成的阴影会在
        // 深色菜单栏上表现为贴着面板外缘的一圈浅色描边。
        let panel = NotchPanel(frame: placement.expandedRect)
        panel.ignoresMouseEvents = true

        let root = NotchPanelView(state: state,
                                  hasNotch: placement.hasNotch,
                                  tabSize: placement.tabSize,
                                  pillSize: placement.pillSize,
                                  notchWidth: placement.notchWidth,
                                  expandedShapeSize: placement.expandedShapeSize,
                                  contentTopInset: (placement.hasNotch ? placement.tabSize.height : 0) + 6,
                                  onCollapse: { [weak self] in
                                      Task { @MainActor in self?.collapse() }
                                  })
            .environmentObject(store)
            .environmentObject(music)
            .environmentObject(clipboard)
        let host = NSHostingView(rootView: root)
        host.autoresizingMask = [.width, .height]
        host.frame = NSRect(origin: .zero, size: placement.expandedRect.size)

        // 用一个普通容器包住 host：否则 NSHostingView 会按内容固有尺寸反过来撑大窗口
        let container = NSView(frame: NSRect(origin: .zero, size: placement.expandedRect.size))
        container.autoresizesSubviews = true
        container.addSubview(host)
        panel.contentView = container
        panel.setFrame(placement.expandedRect, display: true)
        panel.orderFrontRegardless()
        panelWindow = panel

        state.expanded = false
        isExpanded = false
        if snapshotMode,
           let raw = ProcessInfo.processInfo.environment["QT_PAGE"],
           let page = Int(raw) {
            state.goTo(page)
        }
        startTimer()
    }

    // MARK: 展开 / 收起

    func toggle() {
        if isExpanded { collapse() } else { expand() }
    }

    func expand() {
        guard let panel = panelWindow else { return }
        guard !isExpanded else { return }
        isExpanded = true
        lastInside = Date()
        collapseWork?.cancel()

        panel.ignoresMouseEvents = false
        logState("expanded")
        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
            state.expanded = true
        }
    }

    func collapse() {
        guard isExpanded else { return }
        isExpanded = false
        logState("collapsed")

        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
            state.expanded = false
        }

        // 等收缩动画结束再让点击穿透，期间保持可交互
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isExpanded else { return }
            self.panelWindow?.ignoresMouseEvents = true
        }
        collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    // MARK: 鼠标轮询

    private func tick() {
        guard let placement else { return }
        let mouse = NSEvent.mouseLocation

        if !isExpanded {
            if placement.hotZone.contains(mouse) { expand() }
            return
        }

        // 展开后：整个面板区域（含刘海两侧的菜单栏区域）都保持展开
        let keepOpen = placement.expandedRect.insetBy(dx: -8, dy: -8)
        if keepOpen.contains(mouse) {
            lastInside = Date()
            return
        }

        // 正在输入时不收起
        if let panel = panelWindow, panel.isKeyWindow, panel.firstResponder is NSText {
            lastInside = Date()
            return
        }

        // 收起延迟来自设置；设成「不自动收起」(0) 时保持展开，同时刷新锚点，
        // 免得用户改回带延迟后立刻被收掉
        let delay = settings.collapseDelay.rawValue
        guard delay > 0 else {
            lastInside = Date()
            return
        }
        if Date().timeIntervalSince(lastInside) > delay {
            collapse()
        }
    }
}
