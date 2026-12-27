import Foundation

struct CourseEvalMetaCacheEntry: Codable, Equatable, Sendable {
    let etag: String
    let meta: CourseEvalMeta
    let cachedAtMs: Int64
    let defaultTeachers: [EvalTeacher]
    let defaultTotalTeachers: Int
}

/// Offline metadata + first-page teacher cache for course evaluations, excluded from backups
/// and completely independent of school CAS AccountCleanupCoordinator.
final class CourseEvalCacheStore: Sendable {
    private let fileURL: URL

    init(fileURL: URL = CourseEvalCacheStore.defaultFileURL()) {
        self.fileURL = fileURL
    }

    static func defaultFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("UPCPocketCourseEval", isDirectory: true)
            .appendingPathComponent("meta-cache-v1.json")
    }

    func load() -> CourseEvalMetaCacheEntry? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(CourseEvalMetaCacheEntry.self, from: data)
    }

    func save(_ entry: CourseEvalMetaCacheEntry) {
        let dir = fileURL.deletingLastPathComponent()
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        var mutableDir = dir
        var dirValues = URLResourceValues()
        dirValues.isExcludedFromBackup = true
        try? mutableDir.setResourceValues(dirValues)

        guard let data = try? JSONEncoder().encode(entry) else { return }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])

        var mutableFile = fileURL
        var fileValues = URLResourceValues()
        fileValues.isExcludedFromBackup = true
        try? mutableFile.setResourceValues(fileValues)
    }
}
