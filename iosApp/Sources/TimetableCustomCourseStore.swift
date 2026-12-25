import Foundation
import Observation

@MainActor
@Observable
final class CustomTimetableCourseStore {
    static let formatName = "upcpocket-custom-courses"
    static let currentVersion = 1
    static let maxCourses = 200
    static let maxBytes = 512 * 1024

    struct Envelope: Codable, Sendable {
        var format: String = CustomTimetableCourseStore.formatName
        var version: Int = CustomTimetableCourseStore.currentVersion
        var courses: [CustomTimetableCourse] = []
    }

    private(set) var courses: [CustomTimetableCourse] = []
    private(set) var revision = 0
    private(set) var hasRestored = false
    private(set) var storageIssue: String?

    @ObservationIgnored private let fileURL: URL?

    var hasCourses: Bool { !courses.isEmpty }

    init(fileURL: URL? = CustomTimetableCourseStore.defaultURL()) {
        self.fileURL = fileURL
    }

    static func inMemory(_ initial: [CustomTimetableCourse] = []) -> CustomTimetableCourseStore {
        let store = CustomTimetableCourseStore(fileURL: nil)
        store.courses = initial
        store.hasRestored = true
        return store
    }

    nonisolated static func defaultURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("UPCPocketTimetable", isDirectory: true)
            .appendingPathComponent("custom-courses-v1.json", isDirectory: false)
    }

    func restore() {
        let loaded = Self.readFromDisk(fileURL: fileURL)
        courses = loaded.courses
        storageIssue = loaded.issue
        hasRestored = true
        revision &+= 1
    }

    func restoreAsync() async {
        let url = fileURL
        let loaded = await Task.detached(priority: .userInitiated) {
            Self.readFromDisk(fileURL: url)
        }.value
        guard !Task.isCancelled else { return }
        courses = loaded.courses
        storageIssue = loaded.issue
        hasRestored = true
        revision &+= 1
    }

    func course(id: String) -> CustomTimetableCourse? {
        courses.first { $0.id == id }
    }

    @discardableResult
    func save(draft: CustomTimetableCourseDraft, editingID: String? = nil, now: Date = .now) -> CustomTimetableCourse? {
        guard let normalized = draft.normalized() else { return nil }
        let timestamp = Int64(now.timeIntervalSince1970 * 1000)

        var next = courses
        let result: CustomTimetableCourse
        if let editingID, let index = next.firstIndex(where: { $0.id == editingID }) {
            let existing = next[index]
            let unchangedSlot = existing.termYear == normalized.termYear &&
                existing.term == normalized.term &&
                existing.courseName == normalized.courseName &&
                existing.weekday == normalized.weekday &&
                existing.startPeriod == normalized.startPeriod &&
                existing.endPeriod == normalized.endPeriod
            result = CustomTimetableCourse(
                id: existing.id,
                termYear: normalized.termYear,
                term: normalized.term,
                courseName: normalized.courseName,
                weekday: normalized.weekday,
                startPeriod: normalized.startPeriod,
                endPeriod: normalized.endPeriod,
                weeks: normalized.weeks,
                teacher: normalized.teacher,
                location: normalized.location,
                note: normalized.note,
                ignoredConflictSignatures: unchangedSlot ? existing.ignoredConflictSignatures : [],
                createdAtEpochMillis: existing.createdAtEpochMillis,
                updatedAtEpochMillis: timestamp
            )
            next[index] = result
        } else {
            guard next.count < Self.maxCourses else {
                storageIssue = "本机自建课程数量已达上限（\(Self.maxCourses) 门）。"
                return nil
            }
            result = CustomTimetableCourse(
                id: UUID().uuidString.lowercased(),
                termYear: normalized.termYear,
                term: normalized.term,
                courseName: normalized.courseName,
                weekday: normalized.weekday,
                startPeriod: normalized.startPeriod,
                endPeriod: normalized.endPeriod,
                weeks: normalized.weeks,
                teacher: normalized.teacher,
                location: normalized.location,
                note: normalized.note,
                ignoredConflictSignatures: [],
                createdAtEpochMillis: timestamp,
                updatedAtEpochMillis: timestamp
            )
            next.append(result)
        }

        return applyAndPersist(next) ? result : nil
    }

    @discardableResult
    func delete(id: String) -> Bool {
        let next = courses.filter { $0.id != id }
        guard next.count != courses.count else { return false }
        return applyAndPersist(next)
    }

    @discardableResult
    func removeWeek(id: String, week: Int, now: Date = .now) -> Bool {
        guard let index = courses.firstIndex(where: { $0.id == id }) else { return false }
        let existing = courses[index]
        let remaining = existing.weeks.filter { $0 != week }
        guard remaining.count != existing.weeks.count else { return false }
        var next = courses
        if remaining.isEmpty {
            next.remove(at: index)
        } else {
            next[index] = CustomTimetableCourse(
                id: existing.id,
                termYear: existing.termYear,
                term: existing.term,
                courseName: existing.courseName,
                weekday: existing.weekday,
                startPeriod: existing.startPeriod,
                endPeriod: existing.endPeriod,
                weeks: remaining,
                teacher: existing.teacher,
                location: existing.location,
                note: existing.note,
                ignoredConflictSignatures: existing.ignoredConflictSignatures,
                createdAtEpochMillis: existing.createdAtEpochMillis,
                updatedAtEpochMillis: Int64(now.timeIntervalSince1970 * 1000)
            )
        }
        return applyAndPersist(next)
    }

    @discardableResult
    func ignoreConflict(id: String, signature: String, now: Date = .now) -> Bool {
        guard let index = courses.firstIndex(where: { $0.id == id }),
              !signature.isEmpty else { return false }
        let existing = courses[index]
        guard !existing.ignoredConflictSignatures.contains(signature) else { return true }
        var updatedSignatures = existing.ignoredConflictSignatures
        updatedSignatures.insert(signature)
        var next = courses
        next[index] = CustomTimetableCourse(
            id: existing.id,
            termYear: existing.termYear,
            term: existing.term,
            courseName: existing.courseName,
            weekday: existing.weekday,
            startPeriod: existing.startPeriod,
            endPeriod: existing.endPeriod,
            weeks: existing.weeks,
            teacher: existing.teacher,
            location: existing.location,
            note: existing.note,
            ignoredConflictSignatures: updatedSignatures,
            createdAtEpochMillis: existing.createdAtEpochMillis,
            updatedAtEpochMillis: Int64(now.timeIntervalSince1970 * 1000)
        )
        return applyAndPersist(next)
    }

    private func applyAndPersist(_ next: [CustomTimetableCourse]) -> Bool {
        if let fileURL {
            do {
                try Self.writeToDisk(next, fileURL: fileURL)
            } catch {
                storageIssue = "无法保存本机自建课程，请检查可用空间后重试。"
                return false
            }
        }
        courses = next
        hasRestored = true
        storageIssue = nil
        revision &+= 1
        return true
    }

    private nonisolated static func readFromDisk(fileURL: URL?) -> (courses: [CustomTimetableCourse], issue: String?) {
        guard let fileURL else { return ([], nil) }
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return ([], nil)
        }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            if let size = attributes[.size] as? NSNumber, size.intValue > maxBytes {
                return ([], "本机自建课程文件超出大小限制。")
            }
            let data = try Data(contentsOf: fileURL)
            guard data.count <= maxBytes else {
                return ([], "本机自建课程文件超出大小限制。")
            }
            let envelope = try JSONDecoder().decode(Envelope.self, from: data)
            guard envelope.format == formatName, envelope.version == currentVersion else {
                return ([], "本机自建课程文件格式不受支持。")
            }
            var seen = Set<String>()
            let sanitized = envelope.courses
                .filter { $0.isValid && seen.insert($0.id).inserted }
                .prefix(maxCourses)
            return (Array(sanitized), nil)
        } catch {
            return ([], "无法读取本机自建课程文件。")
        }
    }

    private nonisolated static func writeToDisk(_ courses: [CustomTimetableCourse], fileURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(Envelope(courses: courses))
        guard data.count <= maxBytes else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var dirValues = URLResourceValues()
        dirValues.isExcludedFromBackup = true
        var mutableDir = dir
        try? mutableDir.setResourceValues(dirValues)

        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var fileValues = URLResourceValues()
        fileValues.isExcludedFromBackup = true
        var mutableFile = fileURL
        try? mutableFile.setResourceValues(fileValues)
    }
}
