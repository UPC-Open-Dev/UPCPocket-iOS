import CryptoKit
import Foundation
import Observation
import UPCPocketKit

struct V3TimetablePreview: Sendable {
    let raw: String
    let year: String
    let term: String
    let label: String
    let weekCount: Int
    let courseCount: Int
}

enum V3TimetableFile {
    private static let maximumBytes = 16 * 1024 * 1024

    enum Issue: LocalizedError {
        case invalid, tooLarge, unavailable, storage

        var errorDescription: String? {
            switch self {
            case .invalid: "请选择完整、有效的 UPC Pocket V3 UTF-8 课表。"
            case .tooLarge: "课表不能超过 16 MiB 或 10,000 条课程时段。"
            case .unavailable: "无法读取课表文件，请确认文件已下载后重试。"
            case .storage: "无法保存课表，原有课表未被替换。"
            }
        }
    }

    static func preview(file url: URL) throws -> V3TimetablePreview {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            var bytes = Data()
            while bytes.count <= maximumBytes {
                let count = min(64 * 1024, maximumBytes + 1 - bytes.count)
                guard let chunk = try file.read(upToCount: count), !chunk.isEmpty else { break }
                bytes.append(chunk)
            }
            data = bytes
        } catch { throw Issue.unavailable }
        guard data.count <= maximumBytes else { throw Issue.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw Issue.invalid }
        return try preview(text: text)
    }

    static func preview(text: String) throws -> V3TimetablePreview {
        let parsed = try parse(text, date: .now)
        return V3TimetablePreview(raw: text, year: parsed.term.year, term: parsed.term.term,
                                  label: parsed.term.label, weekCount: parsed.weeks.count,
                                  courseCount: Int(parsed.courseCount))
    }

    static func parse(_ text: String, date: Date) throws -> ImportedTimetable {
        let result = TimetableV3Importer.shared.parse(
            raw: text, importedAtEpochMillis: Int64(date.timeIntervalSince1970 * 1000)
        )
        if let value = result.value { return value }
        throw result.error?.name == "RESPONSE_TOO_LARGE" ? Issue.tooLarge : Issue.invalid
    }
}

@MainActor @Observable final class ImportedTimetableStore {
    private let directory: URL?
    private var terms: [TermID: SchoolTerm] = [:]
    private var weeks: [TermID: [SchoolWeek]] = [:]
    private(set) var selection: WeekSelection?
    private(set) var loadIssue: String?
    private(set) var revision = 0
    private(set) var hasRestored = false
    @ObservationIgnored private var storeGeneration = 0

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ImportedTimetableV3", isDirectory: true)
    }

    var hasImportedTimetable: Bool { !terms.isEmpty }

    var index: SchoolIndex? {
        let sorted = terms.values.sorted { ($0.startDate, $0.id.year, $0.id.term) > ($1.startDate, $1.id.year, $1.id.term) }
        guard !sorted.isEmpty else { return nil }
        return SchoolIndex(terms: sorted, currentTerm: sorted.first?.id, reportedWeek: nil)
    }
    var week: SchoolWeek? {
        guard let selection else { return nil }
        return weeks[selection.term]?.first { $0.selection == selection }
    }

    func week(on day: String) -> SchoolWeek? {
        guard let id = index?.activeWeek(on: day)?.term else { return nil }
        return weeks[id]?.first { $0.days.contains(day) }
    }

    func select(_ selection: WeekSelection) {
        guard index?.contains(selection) == true else { return }
        self.selection = selection
    }

    private struct LoadedImportedFiles: @unchecked Sendable {
        let entries: [(date: Date, parsed: ImportedTimetable)]
        let issue: String?
    }

    nonisolated private static func protectAndExcludeFromBackup(_ url: URL, isDirectory: Bool) {
        if !isDirectory {
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: url.path
            )
        }
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }

    nonisolated private static func readImportedFiles(directory: URL?) -> LoadedImportedFiles {
        var entries: [(date: Date, parsed: ImportedTimetable)] = []
        var issue: String?
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            protectAndExcludeFromBackup(directory, isDirectory: true)
            do {
                let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
                for file in files where file.pathExtension == "json" {
                    protectAndExcludeFromBackup(file, isDirectory: false)
                    do {
                        let date = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast
                        let raw = try String(contentsOf: file, encoding: .utf8)
                        let parsed = try V3TimetableFile.parse(raw, date: date)
                        entries.append((date, parsed))
                    } catch { issue = "有一份本机课表无法读取，可用原文件重新导入。" }
                }
            } catch { issue = "无法读取本机导入课表。" }
        } else if directory == nil {
            issue = "无法读取本机导入课表。"
        }
        return LoadedImportedFiles(entries: entries, issue: issue)
    }

    private func applyLoaded(_ loaded: LoadedImportedFiles, day: String) {
        defer { hasRestored = true; revision += 1 }
        var loadedTerms: [TermID: SchoolTerm] = [:]
        var loadedWeeks: [TermID: [SchoolWeek]] = [:]
        for item in loaded.entries {
            let term = item.parsed.term
            let id = TermID(year: term.year, term: term.term)
            loadedTerms[id] = SchoolTerm(id: id, label: term.label, startDate: term.startDate, totalWeeks: Int(term.totalWeeks))
            loadedWeeks[id] = item.parsed.weeks.map { SchoolKitService.makeWeek($0, isImported: true) }
        }
        terms = loadedTerms
        weeks = loadedWeeks
        loadIssue = loaded.issue
        if let selected = selection, index?.contains(selected) != true { selection = nil }
        if selection == nil { selection = week(on: day)?.selection ?? index?.suggestedWeek(on: day) }
    }

    func restore(day: String = CampusClock.day(.now)) {
        storeGeneration += 1
        applyLoaded(Self.readImportedFiles(directory: directory), day: day)
    }

    func restoreAsync(day: String = CampusClock.day(.now)) async {
        let dir = directory
        let expectedGeneration = storeGeneration
        let loaded = await Task.detached(priority: .userInitiated) {
            Self.readImportedFiles(directory: dir)
        }.value
        guard storeGeneration == expectedGeneration, !Task.isCancelled else { return }
        applyLoaded(loaded, day: day)
    }

    func save(_ preview: V3TimetablePreview, day: String = CampusClock.day(.now)) throws {
        let parsed = try V3TimetableFile.parse(preview.raw, date: .now)
        guard let directory else { throw V3TimetableFile.Issue.storage }
        // Hash identifiers so values from a document cannot become path components.
        let key = SHA256.hash(data: Data("\(preview.year.count):\(preview.year)\(preview.term)".utf8))
            .map { String(format: "%02x", $0) }.joined()
        let destination = directory.appendingPathComponent(key).appendingPathExtension("json")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            Self.protectAndExcludeFromBackup(directory, isDirectory: true)
            try Data(preview.raw.utf8).write(
                to: destination,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            Self.protectAndExcludeFromBackup(destination, isDirectory: false)
        } catch { throw V3TimetableFile.Issue.storage }
        // Recheck every file: saving one term cannot repair another damaged file.
        restore(day: day)
        let id = TermID(year: parsed.term.year, term: parsed.term.term)
        if let term = terms[id] {
            selection = WeekSelection(term: id, number: term.week(on: day) ?? 1)
        }
    }

}
