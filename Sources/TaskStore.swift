import Foundation
import SwiftUI

/// 任务存储：内存数组 + 本地 JSON 文件持久化。
@MainActor
final class TaskStore: ObservableObject {
    @Published private(set) var tasks: [TaskItem] = []

    private let fileURL: URL

    init(snapshot: Bool = false) {
        if snapshot {
            fileURL = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("quicktasks-snapshot.json")
            tasks = [
                TaskItem(title: "回复产品评审邮件"),
                TaskItem(title: "整理本周会议纪要"),
                TaskItem(title: "确认周五发布计划"),
                TaskItem(title: "预约牙医", completedAt: .now.addingTimeInterval(-3600)),
                TaskItem(title: "更新设计稿 v2", completedAt: .now.addingTimeInterval(-600))
            ]
            return
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("QuickTasks", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("tasks.json")
        load()
    }

    /// 未完成：按创建顺序
    var active: [TaskItem] {
        tasks.filter { !$0.isCompleted }.sorted { $0.createdAt < $1.createdAt }
    }

    /// 已完成：按完成时间升序 —— 最新勾选的永远排在最底部
    var completed: [TaskItem] {
        tasks.filter(\.isCompleted).sorted {
            ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast)
        }
    }

    func add(_ raw: String) {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        tasks.append(TaskItem(title: title))
        save()
    }

    func toggle(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].completedAt = tasks[index].isCompleted ? nil : .now
        save()
        // 勾选与实际渲染对不上时，用它区分"状态没进去"和"视图没刷新"
        NSLog("[task] 勾选切换：\(tasks[index].title) → \(tasks[index].isCompleted ? "完成" : "未完成")")
    }

    func delete(_ id: UUID) {
        tasks.removeAll { $0.id == id }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([TaskItem].self, from: data) {
            tasks = decoded
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(tasks) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
