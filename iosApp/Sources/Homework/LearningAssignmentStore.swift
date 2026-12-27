import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class LearningAssignmentStore {
    nonisolated static let maxAssignments = 300

    struct DeletedAssignment: Equatable, Sendable {
        let item: LearningAssignment
    }

    private struct Envelope: Codable, Sendable {
        var version: Int = 1
        var items: [LearningAssignment] = []
    }

    private(set) var assignments: [LearningAssignment] = []
    private(set) var hasRestored = false
    private(set) var storageIssue: String?
    private(set) var revision = 0

    @ObservationIgnored private let fileURL: URL?

    static func inMemory() -> LearningAssignmentStore {
        let store = LearningAssignmentStore(fileURL: nil)
        store.hasRestored = true
        return store
    }

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            self.fileURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appendingPathComponent("UPCPocketHomework", isDirectory: true)
                .appendingPathComponent("learning-assignments-v1.json", isDirectory: false)
        }
    }

    static func defaultStorageURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("UPCPocketHomework", isDirectory: true)
            .appendingPathComponent("learning-assignments-v1.json", isDirectory: false)
    }

    func restore() {
        guard let fileURL else {
            hasRestored = true
            return
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            assignments = []
            storageIssue = nil
            hasRestored = true
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoded = try JSONDecoder().decode(Envelope.self, from: data)
            assignments = decoded.items
            storageIssue = nil
        } catch {
            storageIssue = "作业记录读取失败，已阻止覆盖原文件。"
        }
        hasRestored = true
        revision &+= 1
    }

    func assignment(id: String) -> LearningAssignment? {
        assignments.first { $0.id == id }
    }

    var pendingItems: [LearningAssignment] {
        assignments
            .filter { !$0.completed }
            .sorted(by: Self.pendingSort)
    }

    var completedItems: [LearningAssignment] {
        assignments
            .filter(\.completed)
            .sorted { ($0.title, $0.id) < ($1.title, $1.id) }
    }

    func itemsDue(on day: String) -> [LearningAssignment] {
        assignments
            .filter { item in
                guard let dueAt = item.dueAt else { return false }
                return CampusClock.day(dueAt) == day
            }
            .sorted { lhs, rhs in
                let lm = lhs.dueAt.map(CampusClock.minuteOfDay) ?? Int.max
                let rm = rhs.dueAt.map(CampusClock.minuteOfDay) ?? Int.max
                return (lm, lhs.completed ? 1 : 0, lhs.title, lhs.id) <
                    (rm, rhs.completed ? 1 : 0, rhs.title, rhs.id)
            }
    }

    func overdueItems(before day: String) -> [LearningAssignment] {
        assignments
            .filter { item in
                guard !item.completed, let dueAt = item.dueAt else { return false }
                return CampusClock.day(dueAt) < day
            }
            .sorted(by: Self.pendingSort)
    }

    @discardableResult
    func save(
        editingID: String? = nil,
        platform: LearningAssignmentPlatform,
        title: String,
        course: String,
        dueAt: Date?,
        sourceUrlRaw: String,
        now: Date = .now
    ) -> Result<LearningAssignment, AssignmentValidationError> {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCourse = course.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanURLRaw = sourceUrlRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, cleanTitle.count <= 80 else {
            return .failure(.invalidTitle)
        }
        guard !cleanCourse.isEmpty, cleanCourse.count <= 60 else {
            return .failure(.invalidCourse)
        }
        var validatedURL: String?
        if !cleanURLRaw.isEmpty {
            guard let parsed = validatedAssignmentURL(platform: platform, raw: cleanURLRaw) else {
                return .failure(.invalidURL(platform.label))
            }
            validatedURL = parsed.absoluteString
        }
        if editingID == nil && assignments.count >= Self.maxAssignments {
            return .failure(.limitReached)
        }
        guard storageIssue == nil || fileURL == nil else {
            return .failure(.storageLocked)
        }

        let item: LearningAssignment
        if let editingID, let idx = assignments.firstIndex(where: { $0.id == editingID }) {
            var updated = assignments[idx]
            updated.platform = platform
            updated.title = cleanTitle
            updated.course = cleanCourse
            updated.dueAt = dueAt
            updated.sourceUrl = validatedURL
            assignments[idx] = updated
            item = updated
        } else {
            item = LearningAssignment(
                platform: platform,
                title: cleanTitle,
                course: cleanCourse,
                dueAt: dueAt,
                completed: false,
                sourceUrl: validatedURL,
                createdAt: now
            )
            assignments.append(item)
        }
        guard persist() else {
            return .failure(.writeFailed)
        }
        return .success(item)
    }

    @discardableResult
    func toggleCompleted(id: String) -> LearningAssignment? {
        guard storageIssue == nil || fileURL == nil,
              let idx = assignments.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        assignments[idx].completed.toggle()
        _ = persist()
        return assignments[idx]
    }

    @discardableResult
    func deleteWithUndo(id: String) -> DeletedAssignment? {
        guard storageIssue == nil || fileURL == nil,
              let idx = assignments.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let removed = assignments.remove(at: idx)
        _ = persist()
        return DeletedAssignment(item: removed)
    }

    @discardableResult
    func restoreDeleted(_ deleted: DeletedAssignment) -> Bool {
        guard storageIssue == nil || fileURL == nil,
              !assignments.contains(where: { $0.id == deleted.item.id }) else {
            return false
        }
        assignments.append(deleted.item)
        return persist()
    }

    private func persist() -> Bool {
        revision &+= 1
        guard let fileURL else { return true }
        do {
            let fm = FileManager.default
            let dir = fileURL.deletingLastPathComponent()
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [
                    .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
                ])
            }
            let data = try JSONEncoder().encode(Envelope(version: 1, items: assignments))
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutableURL = fileURL
            try? mutableURL.setResourceValues(values)
            storageIssue = nil
            return true
        } catch {
            storageIssue = "作业记录保存失败，请重试。"
            return false
        }
    }

    private static func pendingSort(_ lhs: LearningAssignment, _ rhs: LearningAssignment) -> Bool {
        switch (lhs.dueAt, rhs.dueAt) {
        case let (a?, b?):
            if a != b { return a < b }
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            break
        }
        return (lhs.title, lhs.id) < (rhs.title, rhs.id)
    }
}

enum AssignmentValidationError: Error, Equatable, Sendable {
    case invalidTitle
    case invalidCourse
    case invalidURL(String)
    case limitReached
    case storageLocked
    case writeFailed

    var message: String {
        switch self {
        case .invalidTitle: "请填写作业标题（1–80 字）。"
        case .invalidCourse: "请填写所属课程（1–60 字）。"
        case .invalidURL(let platform): "链接需为 HTTPS 且属于「\(platform)」官方域名。"
        case .limitReached: "最多保留 \(LearningAssignmentStore.maxAssignments) 条作业记录。"
        case .storageLocked: "原文件读取失败，已阻止覆盖。"
        case .writeFailed: "作业保存失败，请重试。"
        }
    }
}

private struct HomeworkStoreKey: EnvironmentKey {
    @MainActor static let defaultValue = LearningAssignmentStore.inMemory()
}

extension EnvironmentValues {
    var homeworkStore: LearningAssignmentStore {
        get { self[HomeworkStoreKey.self] }
        set { self[HomeworkStoreKey.self] = newValue }
    }
}
