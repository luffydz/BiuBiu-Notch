import AppKit
import SwiftUI

/// 展开态「剪贴板」页：点条目把文字写回系统剪贴板，右侧 × 单独删除。
struct ClipboardPageView: View {
    @EnvironmentObject private var clipboard: ClipboardStore

    /// 刚点过的条目，用来闪一下「已复制」
    @State private var copiedID: UUID?
    @State private var flashWork: DispatchWorkItem?

    var body: some View {
        Group {
            if clipboard.entries.isEmpty {
                empty
            } else {
                list
            }
        }
    }

    private var list: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 2) {
                ForEach(clipboard.entries) { entry in
                    ClipboardRow(entry: entry,
                                 isCopied: copiedID == entry.id,
                                 onCopy: { copy(entry) },
                                 onDelete: { clipboard.remove(entry.id) })
                }
            }
            .padding(.vertical, 6)
        }
        .frame(maxHeight: .infinity)
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 20, weight: .light))
            Text("复制过的文字会出现在这里")
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(.white.opacity(0.3))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func copy(_ entry: ClipboardStore.Entry) {
        clipboard.copy(entry)

        flashWork?.cancel()
        copiedID = entry.id
        let work = DispatchWorkItem { copiedID = nil }
        flashWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }
}

// MARK: - 行

private struct ClipboardRow: View {
    let entry: ClipboardStore.Entry
    var isCopied: Bool
    var onCopy: () -> Void
    var onDelete: () -> Void

    @State private var hovered = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onCopy) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.singleLine(entry.text))
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(isCopied ? "已复制" : Self.relative(entry.copiedAt))
                        .font(.system(size: 9.5))
                        .foregroundStyle(isCopied ? Color.accentColor.opacity(0.95)
                                                  : Color.white.opacity(0.32))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 单独的删除键，常驻显示（hover 时更亮）
            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(hovered ? 0.6 : 0.24))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("删除这条")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(hovered ? 0.07 : 0))
        )
        .padding(.horizontal, 8)
        .onHover { hovered = $0 }
    }

    /// 多行内容压成一行：换行、制表、连续空格都收成一个空格
    static func singleLine(_ text: String) -> String {
        let collapsed = text.replacingOccurrences(of: "\\s+",
                                                  with: " ",
                                                  options: .regularExpression)
        return collapsed.trimmingCharacters(in: .whitespaces)
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M月d日"
        return f
    }()

    static func relative(_ date: Date) -> String {
        let delta = max(0, Date().timeIntervalSince(date))
        if delta < 60 { return "刚刚" }
        if delta < 3600 { return "\(Int(delta / 60)) 分钟前" }
        if delta < 86_400 { return "\(Int(delta / 3600)) 小时前" }
        return dayFormatter.string(from: date)
    }
}
