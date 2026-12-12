import Dispatch
import Foundation

struct PlannerSnapshot: Codable, Sendable {
    var items: [PlannerItem] = []
    var records: [FocusRecord] = []
    var timer: FocusTimer?
    var tags: [FocusTag]? = nil
    var selectedTagID: UUID? = nil
    var todoSortMode: PlannerTodoSortMode? = nil
    var manualOrder: [UUID]? = nil
}

enum PlannerStorage {
    enum Issue: String, Sendable {
        case read = "本机数据无法读取，暂时不能修改。"
        case write = "本机更改尚未保存，请重试保存。"
    }

    struct Restoration: Sendable {
        var snapshot = PlannerSnapshot()
        var removeLegacy = false
        var issue: Issue?
    }

    static let queue = DispatchSerialQueue(label: "com.upcpocket.ios.planner-files", qos: .utility)

    static func restore(from url: URL?, legacyData: Data?) -> Restoration {
        if let url, FileManager.default.fileExists(atPath: url.path) {
            excludeFromBackup(url.deletingLastPathComponent())
            protectFile(url)
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode(PlannerSnapshot.self, from: data) else {
                return Restoration(issue: .read)
            }
            return Restoration(snapshot: decoded, removeLegacy: true)
        }
        guard let legacyData else { return Restoration() }
        guard let decoded = try? JSONDecoder().decode(PlannerSnapshot.self, from: legacyData) else {
            return Restoration(issue: .read)
        }
        guard let url else { return Restoration(snapshot: decoded) }
        do {
            try write(legacyData, to: url)
            return Restoration(snapshot: decoded, removeLegacy: true)
        } catch {
            return Restoration(snapshot: decoded, issue: .write)
        }
    }

    static func write(_ data: Data, to fileURL: URL) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        excludeFromBackup(directory)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        excludeFromBackup(fileURL)
    }

    private static func protectFile(_ fileURL: URL) {
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: fileURL.path
        )
        excludeFromBackup(fileURL)
    }

    private static func excludeFromBackup(_ url: URL) {
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }
}
