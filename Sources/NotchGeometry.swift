import AppKit

/// 计算刘海小条与展开面板的位置。
enum NotchGeometry {
    struct Placement {
        let hasNotch: Bool
        /// 物理刘海宽度（无刘海屏为 0）
        let notchWidth: CGFloat
        /// 收起态窗口（比刘海略宽，顶部带外扩圆角）
        let collapsedRect: NSRect
        /// 展开态窗口
        let expandedRect: NSRect
        /// 展开态形状尺寸（窗口宽度减去两侧外扩量）
        let expandedShapeSize: CGSize
        /// 收起态形状尺寸（不含外扩的部分）
        let tabSize: CGSize
        /// 有音乐播放时的收起态宽胶囊尺寸
        let pillSize: CGSize
        let expandedSize: CGSize
        let centerX: CGFloat
        let screen: NSScreen
        /// 触发展开的热区
        let hotZone: NSRect
    }

    /// 收起时比刘海每侧宽多少
    static let tabSideExtra: CGFloat = 8
    /// 收起时顶部向内/向外扩张的圆角半径
    static let tabFlare: CGFloat = 10
    static let cardWidth: CGFloat = 480
    /// 音乐胶囊宽度：物理刘海 220 + 每侧 60pt 可见区
    static let pillWidth: CGFloat = 340
    static let cardBodyHeight: CGFloat = 350

    static func placement() -> Placement {
        let screens = NSScreen.screens
        let notched = screens.first {
            $0.auxiliaryTopLeftArea != nil && $0.auxiliaryTopRightArea != nil
        }
        let screen = notched ?? NSScreen.main ?? screens[0]

        let top = screen.frame.maxY
        let menuBottom = screen.visibleFrame.maxY
        let menuHeight = max(top - menuBottom, 24)
        // 菜单栏高度比刘海本身高（本机 39 vs 38），用菜单栏高度会让收起态下沿
        // 探出物理刘海一点。auxiliary 区域的高度就等于刘海高度，优先用它。
        let notchHeight = screen.auxiliaryTopLeftArea?.height ?? menuHeight

        var notchWidth: CGFloat = 0
        var centerX = screen.frame.midX
        if let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea,
           right.minX > left.maxX {
            notchWidth = right.minX - left.maxX
            centerX = (left.maxX + right.minX) / 2
        }

        let hasNotch = notchWidth > 0
        let tabWidth = hasNotch ? notchWidth + tabSideExtra * 2 : 132
        let tabHeight = hasNotch ? notchHeight : 28

        // 收起态窗口要多留出顶部外扩圆角的空间
        let collapsedWidth = tabWidth + (hasNotch ? tabFlare * 2 : 0)
        let collapsedRect = NSRect(x: centerX - collapsedWidth / 2,
                                   y: top - tabHeight,
                                   width: collapsedWidth,
                                   height: tabHeight)

        // 窗口宽度要同时容纳「展开卡片」和「音乐胶囊」，两者取大
        let expandedWidth = min(max(cardWidth, hasNotch ? pillWidth : 0),
                                screen.frame.width - 60)
        let expandedHeight = (hasNotch ? notchHeight : 0) + cardBodyHeight
        let expandedTop = hasNotch ? top : menuBottom
        let expandedRect = NSRect(x: centerX - expandedWidth / 2,
                                  y: expandedTop - expandedHeight,
                                  width: expandedWidth,
                                  height: expandedHeight)

        let hotZone = NSRect(x: centerX - tabWidth / 2 - 18,
                             y: top - menuHeight - 8,
                             width: tabWidth + 36,
                             height: menuHeight + 12)

        let expandedShapeSize = CGSize(width: expandedRect.width - (hasNotch ? tabFlare * 2 : 0),
                                       height: expandedRect.height)

        let pillSize = CGSize(width: min(pillWidth, expandedWidth - (hasNotch ? tabFlare * 2 : 0)),
                              height: tabHeight)

        return Placement(hasNotch: hasNotch,
                         notchWidth: notchWidth,
                         collapsedRect: collapsedRect,
                         expandedRect: expandedRect,
                         expandedShapeSize: expandedShapeSize,
                         tabSize: CGSize(width: tabWidth, height: tabHeight),
                         pillSize: pillSize,
                         expandedSize: expandedRect.size,
                         centerX: centerX,
                         screen: screen,
                         hotZone: hotZone)
    }
}
