import CryptoKit
import Dispatch
import Foundation
import Observation
import UPCPocketKit

struct V3TimetablePreview: Sendable {
    fileprivate let raw: String
    fileprivate let term: SchoolTerm
    fileprivate let weeks: [SchoolWeek]
    let courseCount: Int

    var label: String { term.label }
    var weekCount: Int { weeks.count }
}

enum V3TimetableFile: Sendable {
    case file(URL)
    case text(String)

    enum Issue: LocalizedError {
        case invalid, tooLarge, unavailable, storage, busy

        var errorDescription: String? {
            switch self {
            case .invalid: "请选择完整、有效的 UPC Pocket V3 UTF-8 课表。"
            case .tooLarge: "课表不能超过 16 MiB 或 10,000 条课程时段。"
            case .unavailable: "无法读取课表文件，请确认文件已下载后重试。"
            case .storage: "无法保存课表，原有课表未被替换。"
            case .busy: "正在保存课表，请完成后重试。"
            }
        }
    }
}

@MainActor @Observable final class ImportedTimetableStore {
    private let files: ImportedTimetableFiles
    private var weeks: [TermID: [SchoolWeek]] = [:]
    private(set) var index: SchoolIndex?
    private(set) var selection: WeekSelection?
    private(set) var loadIssue: String?
    private(set) var revision = 0
    private(set) var hasRestored = false
    @ObservationIgnored private var appliedGeneration = 0
    @ObservationIgnored private var saving = false

    init(directory: URL? = nil) {
        files = ImportedTimetableFiles(directory: directory)
    }

    var hasImportedTimetable: Bool { index != nil }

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

    func preview(_ source: V3TimetableFile) async throws -> V3TimetablePreview {
        try await files.preview(source)
    }

    func restoreAsync(day: String = CampusClock.day(.now)) async {
        guard !Task.isCancelled else { return }
        let loaded = await files.load()
        guard !Task.isCancelled else { return }
        applyLoaded(loaded, day: day)
    }

    func save(_ preview: V3TimetablePreview, day: String = CampusClock.day(.now)) async throws {
        guard !saving else { throw V3TimetableFile.Issue.busy }
        saving = true
        defer { saving = false }

        let loaded = try await files.save(preview)
        applyLoaded(loaded, day: day)
        if let term = index?.term(preview.term.id) {
            selection = WeekSelection(term: term.id, number: term.week(on: day) ?? 1)
        }
    }

    private func applyLoaded(_ loaded: ImportedTimetableSnapshot, day: String) {
        // An older scan can resume on the main actor after a newer scan has already applied.
        guard loaded.generation > appliedGeneration else { return }
        appliedGeneration = loaded.generation
        index = loaded.index
        weeks = loaded.weeks
        loadIssue = loaded.issue
        if selection.map({ index?.contains($0) == true }) != true {
            selection = week(on: day)?.selection ?? index?.suggestedWeek(on: day)
        }
        hasRestored = true
        revision += 1
    }
}

private struct ImportedTimetableSnapshot: Sendable {
    let generation: Int
    let index: SchoolIndex?
    let weeks: [TermID: [SchoolWeek]]
    let issue: String?
}

private actor ImportedTimetableFiles {
    // File I/O blocks this queue without occupying a cooperative executor thread.
    private let queue = DispatchSerialQueue(label: "com.upcpocket.ios.imported-timetable", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let customDirectory: URL?
    private lazy var directory = customDirectory
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ImportedTimetableV3", isDirectory: true)
    private var generation = 0

    init(directory: URL?) {
        customDirectory = directory
    }

    func preview(_ source: V3TimetableFile) throws -> V3TimetablePreview {
        try Task.checkCancellation()
        let raw: String
        switch source {
        case .text(let text):
            raw = text
        case .file(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            raw = try read(url)
        }
        return try parse(raw, date: .now)
    }

    func save(_ preview: V3TimetablePreview) throws -> ImportedTimetableSnapshot {
        try Task.checkCancellation()
        guard let directory else { throw V3TimetableFile.Issue.storage }
        let id = preview.term.id
        // Hash identifiers so values from a document cannot become path components.
        let key = SHA256.hash(data: Data("\(id.year.count):\(id.year)\(id.term)".utf8))
            .map { String(format: "%02x", $0) }.joined()
        let destination = directory.appendingPathComponent(key).appendingPathExtension("json")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            protectAndExcludeFromBackup(directory, isDirectory: true)
            try Data(preview.raw.utf8).write(
                to: destination,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            protectAndExcludeFromBackup(destination, isDirectory: false)
        } catch { throw V3TimetableFile.Issue.storage }

        return load(reusing: (destination.lastPathComponent, preview))
    }

    func load(reusing saved: (name: String, preview: V3TimetablePreview)? = nil) -> ImportedTimetableSnapshot {
        var terms: [TermID: SchoolTerm] = [:]
        var weeks: [TermID: [SchoolWeek]] = [:]
        var issue: String?
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            protectAndExcludeFromBackup(directory, isDirectory: true)
            do {
                let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
                for file in files where file.pathExtension == "json" {
                    protectAndExcludeFromBackup(file, isDirectory: false)
                    do {
                        let date = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast
                        if let saved, saved.name == file.lastPathComponent {
                            let term = saved.preview.term
                            let timestamp = Int64(date.timeIntervalSince1970 * 1000)
                            let fetchedAt = Date(timeIntervalSince1970: Double(timestamp) / 1000)
                            terms[term.id] = term
                            weeks[term.id] = saved.preview.weeks.map {
                                SchoolWeek(selection: $0.selection, days: $0.days, courses: $0.courses,
                                           fetchedAt: fetchedAt, isImported: true)
                            }
                        } else {
                            // Saving one term can leave other files damaged. Revalidate every other file.
                            let parsed = try parse(read(file), date: date)
                            terms[parsed.term.id] = parsed.term
                            weeks[parsed.term.id] = parsed.weeks
                        }
                    } catch { issue = "有一份本机课表无法读取，可用原文件重新导入。" }
                }
            } catch { issue = "无法读取本机导入课表。" }
        } else if directory == nil {
            issue = "无法读取本机导入课表。"
        }
        let sorted = terms.values.sorted { ($0.startDate, $0.id.year, $0.id.term) > ($1.startDate, $1.id.year, $1.id.term) }
        let index = sorted.first.map { SchoolIndex(terms: sorted, currentTerm: $0.id, reportedWeek: nil) }
        generation += 1
        return ImportedTimetableSnapshot(generation: generation, index: index, weeks: weeks, issue: issue)
    }

    private func read(_ url: URL) throws -> String {
        let maximumBytes = 16 * 1024 * 1024
        var bytes = Data()
        do {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            while bytes.count <= maximumBytes {
                let count = min(64 * 1024, maximumBytes + 1 - bytes.count)
                guard let chunk = try file.read(upToCount: count), !chunk.isEmpty else { break }
                bytes.append(chunk)
            }
        } catch { throw V3TimetableFile.Issue.unavailable }
        guard bytes.count <= maximumBytes else { throw V3TimetableFile.Issue.tooLarge }
        guard let raw = String(data: bytes, encoding: .utf8) else { throw V3TimetableFile.Issue.invalid }
        return raw
    }

    private func parse(_ raw: String, date: Date) throws -> V3TimetablePreview {
        let result = TimetableV3Importer.shared.parse(
            raw: raw, importedAtEpochMillis: Int64(date.timeIntervalSince1970 * 1000)
        )
        guard let parsed = result.value else {
            throw result.error?.name == "RESPONSE_TOO_LARGE"
                ? V3TimetableFile.Issue.tooLarge : V3TimetableFile.Issue.invalid
        }
        let term = parsed.term
        return V3TimetablePreview(
            raw: raw,
            term: SchoolTerm(id: TermID(year: term.year, term: term.term), label: term.label,
                             startDate: term.startDate, totalWeeks: Int(term.totalWeeks)),
            weeks: parsed.weeks.map { SchoolWeek($0, isImported: true) },
            courseCount: Int(parsed.courseCount)
        )
    }

    private func protectAndExcludeFromBackup(_ url: URL, isDirectory: Bool) {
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
}
