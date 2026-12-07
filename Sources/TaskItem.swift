import Foundation

/// 一条任务。完成后不会删除，只记录完成时间。
struct TaskItem: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    let createdAt: Date
    var completedAt: Date?

    init(id: UUID = UUID(), title: String, createdAt: Date = .now, completedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.completedAt = completedAt
    }

    var isCompleted: Bool { completedAt != nil }
}
