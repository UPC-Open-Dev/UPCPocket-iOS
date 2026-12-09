import XCTest
@testable import UPCPocket

@MainActor
final class ImportedTimetableTests: XCTestCase {
    func testV3FileAndPasteUseTheSameParserAndPersistAnAtomicReplacement() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storage = dir.appendingPathComponent("imports")
        let url = dir.appendingPathComponent("sample.json")
        let raw = fixture("信号与系统")
        try Data(raw.utf8).write(to: url)
        let file = try V3TimetableFile.preview(file: url)
        let pasted = try V3TimetableFile.preview(text: raw)
        XCTAssertEqual(file.label, pasted.label)
        XCTAssertEqual(file.courseCount, 1)

        let first = ImportedTimetableStore(directory: storage)
        try first.save(file, day: "2026-08-31")
        XCTAssertEqual(first.week?.courses.first?.name, "信号与系统")
        XCTAssertThrowsError(try V3TimetableFile.preview(text: "{"))

        let restored = ImportedTimetableStore(directory: storage)
        restored.restore(day: "2026-08-31")
        let course = try XCTUnwrap(restored.week(on: "2026-08-31")?.courses.first)
        XCTAssertEqual(course.name, "信号与系统")
        XCTAssertEqual(course.importedTime?.startsAt, "08:00")
        XCTAssertEqual(restored.week?.isImported, true)
        try restored.save(V3TimetableFile.preview(text: fixture("自动控制原理")), day: "2026-08-31")
        XCTAssertEqual(restored.week?.courses.first?.name, "自动控制原理")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: storage.path).count, 1)
    }

    func testImportedSourceRemainsAvailableOutsideTermAndUnsupportedPeriodsAreNotDisplayed() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ImportedTimetableStore(directory: directory)
        XCTAssertFalse(store.hasImportedTimetable)
        let preview = try V3TimetableFile.preview(text: fixture("晚间课程", periods: "13,14"))
        try store.save(preview, day: "2026-08-31")
        XCTAssertTrue(store.hasImportedTimetable)
        XCTAssertNil(store.week(on: "2026-09-07"))
        XCTAssertEqual(preview.courseCount, 1)
        let week = try XCTUnwrap(store.week(on: "2026-08-31"))
        XCTAssertFalse(week.hasCourses)
        XCTAssertTrue(week.courses(on: "2026-08-31").isEmpty)
        XCTAssertTrue(TimetableGridBlock.make(for: week.courses, isImported: true).isEmpty)
    }

    func testImportedCoursesCrossingVisiblePeriodsKeepOriginalDetails() throws {
        for (periods, first, last) in [("11,12,13", 11, 13), ("12,13,14", 12, 14)] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = ImportedTimetableStore(directory: directory)
            try store.save(V3TimetableFile.preview(text: fixture("跨界课程", periods: periods)), day: "2026-08-31")
            let week = try XCTUnwrap(store.week(on: "2026-08-31"))
            XCTAssertTrue(week.hasCourses)
            let course = try XCTUnwrap(week.courses(on: "2026-08-31").first)
            XCTAssertEqual(course.firstPeriod, first)
            XCTAssertEqual(course.lastPeriod, last)
            XCTAssertEqual(course.importedTime?.startsAt, "08:00")
            XCTAssertEqual(course.importedTime?.endsAt, "08:45")
            let block = try XCTUnwrap(TimetableGridBlock.make(for: [course], isImported: true).first)
            XCTAssertEqual(block.firstPeriod, first)
            XCTAssertEqual(block.lastPeriod, 12)
            XCTAssertEqual(block.courses.first, course)
        }
    }

    func testSavingAnotherTermKeepsCorruptFileWarningUntilReplaced() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let firstRaw = fixture("第一学期")
        let secondRaw = fixture("第二学期").replacingOccurrences(of: "2026-2027", with: "2027-2028")
        let initial = ImportedTimetableStore(directory: directory)
        try initial.save(V3TimetableFile.preview(text: firstRaw), day: "2026-08-31")
        let firstPath = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        try initial.save(V3TimetableFile.preview(text: secondRaw), day: "2026-08-31")
        try Data("{broken".utf8).write(to: firstPath)

        let restored = ImportedTimetableStore(directory: directory)
        restored.restore(day: "2026-08-31")
        XCTAssertNotNil(restored.loadIssue)
        XCTAssertEqual(restored.index?.terms.count, 1)
        XCTAssertEqual(restored.week?.courses.first?.name, "第二学期")
        try restored.save(V3TimetableFile.preview(text: secondRaw), day: "2026-08-31")
        XCTAssertNotNil(restored.loadIssue, "Saving a different term must preserve the error")
        XCTAssertEqual(restored.index?.terms.count, 1)
        XCTAssertEqual(restored.week?.courses.first?.name, "第二学期")
        try restored.save(V3TimetableFile.preview(text: firstRaw), day: "2026-08-31")
        XCTAssertNil(restored.loadIssue)
        XCTAssertEqual(restored.index?.terms.count, 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 2)
    }

    func testRescanDropsPreviouslyLoadedCorruptTermAndKeepsHealthyTerm() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = fixture("学期 A")
        var second = fixture("学期 B").replacingOccurrences(of: "2026-2027", with: "2027-2028")
        for (old, new) in zip(["2026-08-31", "2026-09-01", "2026-09-02", "2026-09-03", "2026-09-04", "2026-09-05", "2026-09-06"],
                              ["2027-08-30", "2027-08-31", "2027-09-01", "2027-09-02", "2027-09-03", "2027-09-04", "2027-09-05"]) {
            second = second.replacingOccurrences(of: old, with: new)
        }
        let store = ImportedTimetableStore(directory: directory)
        try store.save(V3TimetableFile.preview(text: first), day: "2026-08-31")
        let firstPath = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        try store.save(V3TimetableFile.preview(text: second), day: "2027-08-30")
        XCTAssertEqual(store.week(on: "2026-08-31")?.courses.first?.name, "学期 A")
        store.select(WeekSelection(term: TermID(year: "2026-2027", term: "1"), number: 1))
        try Data("{broken".utf8).write(to: firstPath)
        store.restore(day: "2027-08-30")
        XCTAssertEqual(store.selection?.term.year, "2027-2028")
        XCTAssertNil(store.week(on: "2026-08-31"))
        try store.save(V3TimetableFile.preview(text: second), day: "2027-08-30")
        XCTAssertNotNil(store.loadIssue)
        XCTAssertNil(store.week(on: "2026-08-31"))
        XCTAssertEqual(store.week(on: "2027-08-30")?.courses.first?.name, "学期 B")
        XCTAssertEqual(store.selection?.term.year, "2027-2028")
    }

    func testSavedAndRestoredTimetableDirectoryAndFilesAreExcludedFromBackup() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("imported-backup-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ImportedTimetableStore(directory: directory)
        try store.save(V3TimetableFile.preview(text: fixture("数字信号处理")), day: "2026-08-31")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var savedFile = try XCTUnwrap(files.first)

        XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(try savedFile.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)

        var cleared = URLResourceValues()
        cleared.isExcludedFromBackup = false
        try savedFile.setResourceValues(cleared)

        let reopened = ImportedTimetableStore(directory: directory)
        reopened.restore(day: "2026-08-31")
        XCTAssertEqual(reopened.week?.courses.first?.name, "数字信号处理")
        XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(try savedFile.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    private func fixture(_ name: String, periods: String = "1") -> String {
        """
        {
          "version":3,"encoding":"UTF-8","errors":[],
          "term":{"year":"2026-2027","term":"1","startDay":"2026-08-31","totalWeeks":1},
          "weeks":[{"week":1,"dates":["2026-08-31","2026-09-01","2026-09-02","2026-09-03","2026-09-04","2026-09-05","2026-09-06"],
          "classes":[{"c_1":[{"course_name":"\(name)","lessArr":[\(periods)],"course_time":"8:00~8:45","week":"1"}]},{},{},{},{},{},{}]}]
        }
        """
    }
}
