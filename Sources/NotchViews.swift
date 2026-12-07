import AppKit
import SwiftUI

/// 控制面板展开/收起的共享状态。
@MainActor
final class NotchState: ObservableObject {
    @Published var expanded = false
    /// 当前功能页：0 = 任务，1 = 音乐，2 = 剪贴板。开屏默认落在音乐页
    @Published var page = 1

    static let pageCount = 3

    var pageTitle: String {
        switch page {
        case 1: return "音乐"
        case 2: return "剪贴板"
        default: return "任务"
        }
    }

    func goTo(_ target: Int) {
        let count = Self.pageCount
        page = ((target % count) + count) % count
    }

    func next() { goTo(page + 1) }
    func previous() { goTo(page - 1) }
}

// MARK: - 形状：按自身尺寸插值，收起小条 ⇄ 展开卡片

struct NotchShape: Shape {
    var hasNotch: Bool
    var tabWidth: CGFloat
    var expandedWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let raw = expandedWidth > tabWidth ? (w - tabWidth) / (expandedWidth - tabWidth) : 1
        let p = min(max(raw, 0), 1)
        // 外扩圆角始终保持，动画过程中和展开后都不会变成方角
        let flare: CGFloat = hasNotch ? NotchGeometry.tabFlare : 0
        let bottomRadius: CGFloat = hasNotch ? (10 + 12 * p) : min(h / 2, 14)

        if !hasNotch {
            return Path(roundedRect: rect, cornerRadius: bottomRadius, style: .continuous)
        }

        var path = Path()
        // 左上：向屏幕边缘外扩的圆角
        path.move(to: CGPoint(x: -flare, y: 0))
        path.addQuadCurve(to: CGPoint(x: 0, y: flare), control: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: 0, y: h - bottomRadius))
        path.addQuadCurve(to: CGPoint(x: bottomRadius, y: h), control: CGPoint(x: 0, y: h))
        path.addLine(to: CGPoint(x: w - bottomRadius, y: h))
        path.addQuadCurve(to: CGPoint(x: w, y: h - bottomRadius), control: CGPoint(x: w, y: h))
        path.addLine(to: CGPoint(x: w, y: flare))
        path.addQuadCurve(to: CGPoint(x: w + flare, y: 0), control: CGPoint(x: w, y: 0))
        path.closeSubpath()
        return path
    }
}

// MARK: - 面板内容

struct NotchPanelView: View {
    @ObservedObject var state: NotchState
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var music: MusicSession
    @EnvironmentObject private var clipboard: ClipboardStore

    var hasNotch: Bool
    var tabSize: CGSize
    /// 有音乐播放时收起态的宽胶囊尺寸
    var pillSize: CGSize
    /// 物理刘海宽度，中间这块要留纯黑
    var notchWidth: CGFloat
    /// 展开后形状自身的尺寸（比窗口窄 2×外扩量，外扩部分用来和屏幕边缘衔接）
    var expandedShapeSize: CGSize
    var contentTopInset: CGFloat
    var onCollapse: () -> Void

    @State private var draft = ""
    @FocusState private var inputFocused: Bool
    @StateObject private var animator = Animator()

    /// 收起态宽度：没有音乐时是贴刘海的小条，有音乐时变成放得下封面的胶囊。
    /// 「有播放器但读不到信息」也算有音乐，否则那个状态在收起态完全看不见。
    private var collapsedWidth: CGFloat {
        guard music.track != nil || music.playerUnknown else { return tabSize.width }
        return min(max(tabSize.width, pillSize.width), expandedShapeSize.width)
    }

    var body: some View {
        let p = animator.value
        let width = collapsedWidth + (expandedShapeSize.width - collapsedWidth) * p
        let height = tabSize.height + (expandedShapeSize.height - tabSize.height) * p
        let contentOpacity = min(max((p - 0.45) / 0.35, 0), 1)
        let pillOpacity = 1 - min(max(p / 0.28, 0), 1)

        ZStack(alignment: .top) {
            Color.clear

            NotchShape(hasNotch: hasNotch,
                       tabWidth: collapsedWidth,
                       expandedWidth: expandedShapeSize.width)
                .fill(Color.black)
                .frame(width: width, height: height)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            if hasNotch {
                if let track = music.track {
                    MusicPillView(track: track,
                                  artwork: music.artwork,
                                  spectrum: music.spectrum,
                                  notchWidth: notchWidth,
                                  totalWidth: collapsedWidth,
                                  height: tabSize.height)
                        .frame(maxWidth: .infinity, alignment: .top)
                        .opacity(pillOpacity)
                        .allowsHitTesting(false)
                } else if music.playerUnknown {
                    UnknownPlayerPill(notchWidth: notchWidth,
                                      totalWidth: collapsedWidth,
                                      height: tabSize.height,
                                      title: "信息不可用")
                        .frame(maxWidth: .infinity, alignment: .top)
                        .opacity(pillOpacity)
                        .allowsHitTesting(false)
                }
            }

            content
                .opacity(contentOpacity)
                .scaleEffect(0.985 + 0.015 * p, anchor: .top)
                .frame(width: expandedShapeSize.width,
                       height: expandedShapeSize.height,
                       alignment: .top)
                .clipped()
        }
        .preferredColorScheme(.dark)
        .onChange(of: state.expanded) { _, expanded in
            animator.animate(to: expanded ? 1 : 0)
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            header
            HStack(spacing: 0) {
                taskPage
                    .frame(width: expandedShapeSize.width, alignment: .top)
                MusicPageView()
                    .frame(width: expandedShapeSize.width, alignment: .top)
                ClipboardPageView()
                    .frame(width: expandedShapeSize.width, alignment: .top)
            }
            .frame(width: expandedShapeSize.width, alignment: .leading)
            .offset(x: -CGFloat(state.page) * expandedShapeSize.width)
            .animation(.easeInOut(duration: 0.26), value: state.page)
            .frame(maxHeight: .infinity)
            footer
        }
        .padding(.top, contentTopInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(state.expanded)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(state.pageTitle)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))

            pageDots

            Spacer()
            if state.page == 0 {
                Text("\(store.active.count) 项待办")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.32))
            }
            if state.page == 2 {
                Text("\(clipboard.entries.count) 条")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.32))

                if !clipboard.entries.isEmpty {
                    Button(action: { clipboard.clear() }) {
                        Text("清空")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.6))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Color.white.opacity(0.1))
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("清空全部剪贴板历史")
                }
            }
            Button(action: onCollapse) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.35))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("收起")
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var taskPage: some View {
        VStack(spacing: 0) {
            inputRow
            taskList
        }
    }

    private var inputRow: some View {
        HStack(spacing: 9) {
            Circle()
                .strokeBorder(Color.white.opacity(0.3), lineWidth: 1.4)
                .frame(width: 14, height: 14)

            ZStack(alignment: .leading) {
                if draft.isEmpty {
                    Text("添加任务…")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.45))
                        .allowsHitTesting(false)
                }
                TextField("", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .focused($inputFocused)
                    .onSubmit(commit)
            }

            if !draft.isEmpty {
                Button(action: commit) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.08))
        )
        .padding(.horizontal, 16)
    }

    private var taskList: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                if store.tasks.isEmpty {
                    VStack(spacing: 5) {
                        Image(systemName: "checklist")
                            .font(.system(size: 20, weight: .light))
                        Text("还没有任务")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.3))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 36)
                } else {
                    // id 带上分组：任务勾选后会从 active 移到 completed，两个 ForEach 里
                    // 若沿用同一个 id，SwiftUI 会复用旧行、沿用旧绘制内容（表现为刚移到底部
                    // 却还是没勾、没中划线、颜色没变淡），直到下一次重绘才纠正。
                    ForEach(store.active) { task in
                        NotchTaskRow(task: task)
                            .id("active-\(task.id)")
                    }
                    if !store.completed.isEmpty {
                        HStack(spacing: 5) {
                            Text("已完成")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("\(store.completed.count)")
                                .font(.system(size: 10))
                        }
                        .foregroundStyle(.white.opacity(0.28))
                        .padding(.horizontal, 26)
                        .padding(.top, 12)
                        .padding(.bottom, 3)

                        ForEach(store.completed) { task in
                            NotchTaskRow(task: task)
                                .id("done-\(task.id)")
                        }
                    }
                }
            }
            .padding(.vertical, 6)
        }
        .frame(maxHeight: .infinity)
    }

    private var pageDots: some View {
        HStack(spacing: 4) {
            ForEach(0..<NotchState.pageCount, id: \.self) { index in
                Circle()
                    .fill(Color.white.opacity(index == state.page ? 0.55 : 0.18))
                    .frame(width: 4, height: 4)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            switch state.page {
            case 0: Text("回车添加")
            case 2: Text("点击复制")
            default: Text("双指左右滑动切页")
            }
            Text("⎋ 收起")
            Spacer()
        }
        .font(.system(size: 10))
        .foregroundStyle(.white.opacity(0.22))
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
        .padding(.top, 4)
    }

    private func commit() {
        let text = draft
        draft = ""
        withAnimation(.snappy(duration: 0.22)) {
            store.add(text)
        }
        inputFocused = true
    }
}

// MARK: - 深色任务行

private struct NotchTaskRow: View {
    let task: TaskItem
    @EnvironmentObject private var store: TaskStore
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 9) {
            Button {
                // 不给整行移动做动画：跨分组移动的过渡会让新旧两行同时在场，
                // 旧行的样式（无勾/无中划线）会盖住新行，表现为"勾了没反应"
                store.toggle(task.id)
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(task.isCompleted
                                      ? Color.accentColor
                                      : Color.white.opacity(0.32),
                                      lineWidth: 1.4)
                    if task.isCompleted {
                        Circle().fill(Color.accentColor)
                        Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                    } else if hovered {
                        Circle().fill(Color.accentColor.opacity(0.2))
                    }
                }
                .frame(width: 14, height: 14)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(task.isCompleted ? "标记为未完成" : "标记为完成")

            Text(task.title)
                .font(.system(size: 13))
                .foregroundStyle(task.isCompleted
                                 ? Color.white.opacity(0.38)
                                 : Color.white.opacity(0.94))
                .strikethrough(task.isCompleted, pattern: .solid, color: Color.white.opacity(0.55))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            Spacer(minLength: 4)

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    store.delete(task.id)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("删除")
            .opacity(hovered ? 1 : 0)
            .animation(.easeOut(duration: 0.1), value: hovered)
        }
        .padding(.leading, 26)
        .padding(.trailing, 16)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(hovered ? Color.white.opacity(0.07) : Color.clear)
                .padding(.leading, 16)
                .padding(.trailing, 8)
        )
        .contentShape(Rectangle())
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.1)) { hovered = inside }
        }
        .contextMenu {
            Button(task.isCompleted ? "标记为未完成" : "标记为完成") {
                store.toggle(task.id)
            }
            Divider()
            Button("删除", role: .destructive) {
                withAnimation(.snappy(duration: 0.2)) { store.delete(task.id) }
            }
        }
    }
}
