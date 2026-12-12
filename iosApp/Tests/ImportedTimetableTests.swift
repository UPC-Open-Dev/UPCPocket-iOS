import XCTest
@testable import UPCPocket

@MainActor
final class ImportedTimetableTests: XCTestCase {
    func testV3FileAndPasteUseTheSameParserAndPersistAnAtomicReplacement() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storage = dir.appendingPathComponent("imports")
        let url = dir.appendingPathComponent("sample.json")
        let raw = fixture("信号与系统")
        try Data(raw.utf8).write(to: url)
        let first = ImportedTimetableStore(directory: storage)
        let file = try await first.preview(.file(url))
        let pasted = try await first.preview(.text(raw))
        XCTAssertEqual(file.label, pasted.label)
        XCTAssertEqual(file.courseCount, 1)

        try await first.save(file, day: "2026-08-31")
        XCTAssertEqual(first.week?.courses.first?.name, "信号与系统")
        do {
            _ = try await first.preview(.text("{"))
            XCTFail("The preview must reject malformed JSON")
        } catch V3TimetableFile.Issue.invalid {
            XCTAssertEqual(first.week?.courses.first?.name, "信号与系统")
        }

        let restored = ImportedTimetableStore(directory: storage)
        await restored.restoreAsync(day: "2026-08-31")
        let course = try XCTUnwrap(restored.week(on: "2026-08-31")?.courses.first)
        XCTAssertEqual(course.name, "信号与系统")
        XCTAssertEqual(course.importedTime?.startsAt, "08:00")
        XCTAssertEqual(restored.week?.isImported, true)
        XCTAssertEqual(restored.week?.fetchedAt, first.week?.fetchedAt)
        try await save(fixture("自动控制原理"), to: restored, day: "2026-08-31")
        XCTAssertEqual(restored.week?.courses.first?.name, "自动控制原理")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: storage.path).count, 1)
    }

    func testImportedSourceRemainsAvailableOutsideTermAndUnsupportedPeriodsAreNotDisplayed() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ImportedTimetableStore(directory: directory)
        XCTAssertFalse(store.hasImportedTimetable)
        let preview = try await store.preview(.text(fixture("晚间课程", periods: "13,14")))
        try await store.save(preview, day: "2026-08-31")
        XCTAssertTrue(store.hasImportedTimetable)
        XCTAssertNil(store.week(on: "2026-09-07"))
        XCTAssertEqual(preview.courseCount, 1)
        let week = try XCTUnwrap(store.week(on: "2026-08-31"))
        XCTAssertFalse(week.hasCourses)
        XCTAssertTrue(week.courses(on: "2026-08-31").isEmpty)
        XCTAssertTrue(TimetableGridBlock.make(for: week.courses, isImported: true).isEmpty)
    }

    func testImportedCoursesCrossingVisiblePeriodsKeepOriginalDetails() async throws {
        for (periods, first, last) in [("11,12,13", 11, 13), ("12,13,14", 12, 14)] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = ImportedTimetableStore(directory: directory)
            try await save(fixture("跨界课程", periods: periods), to: store, day: "2026-08-31")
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

    func testSavingAnotherTermKeepsCorruptFileWarningUntilReplaced() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let firstRaw = fixture("第一学期")
        let secondRaw = fixture("第二学期").replacingOccurrences(of: "2026-2027", with: "2027-2028")
        let initial = ImportedTimetableStore(directory: directory)
        try await save(firstRaw, to: initial, day: "2026-08-31")
        let firstPath = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        try await save(secondRaw, to: initial, day: "2026-08-31")
        let modifiedAt = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: firstPath.path)[.modificationDate] as? Date)
        var damagedBytes = Data(firstRaw.utf8)
        damagedBytes[0] = 0xFF
        try damagedBytes.write(to: firstPath)
        try FileManager.default.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: firstPath.path)
        try await save(secondRaw, to: initial, day: "2026-08-31")
        XCTAssertNotNil(initial.loadIssue, "The previously loaded term must be checked even when its size and date match")
        XCTAssertEqual(initial.index?.terms.count, 1)
        XCTAssertEqual(initial.week?.courses.first?.name, "第二学期")

        let restored = ImportedTimetableStore(directory: directory)
        await restored.restoreAsync(day: "2026-08-31")
        XCTAssertNotNil(restored.loadIssue)
        XCTAssertEqual(restored.index?.terms.count, 1)
        XCTAssertEqual(restored.week?.courses.first?.name, "第二学期")
        try await save(secondRaw, to: restored, day: "2026-08-31")
        XCTAssertNotNil(restored.loadIssue, "Saving a different term must preserve the error")
        XCTAssertEqual(restored.index?.terms.count, 1)
        XCTAssertEqual(restored.week?.courses.first?.name, "第二学期")
        try await save(firstRaw, to: restored, day: "2026-08-31")
        XCTAssertNil(restored.loadIssue)
        XCTAssertEqual(restored.index?.terms.count, 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 2)
    }

    func testRescanDropsPreviouslyLoadedCorruptTermAndKeepsHealthyTerm() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = fixture("学期 A")
        var second = fixture("学期 B").replacingOccurrences(of: "2026-2027", with: "2027-2028")
        for (old, new) in zip(["2026-08-31", "2026-09-01", "2026-09-02", "2026-09-03", "2026-09-04", "2026-09-05", "2026-09-06"],
                              ["2027-08-30", "2027-08-31", "2027-09-01", "2027-09-02", "2027-09-03", "2027-09-04", "2027-09-05"]) {
            second = second.replacingOccurrences(of: old, with: new)
        }
        let store = ImportedTimetableStore(directory: directory)
        try await save(first, to: store, day: "2026-08-31")
        let firstPath = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        try await save(second, to: store, day: "2027-08-30")
        XCTAssertEqual(store.week(on: "2026-08-31")?.courses.first?.name, "学期 A")
        store.select(WeekSelection(term: TermID(year: "2026-2027", term: "1"), number: 1))
        try Data("{broken".utf8).write(to: firstPath)
        await store.restoreAsync(day: "2027-08-30")
        XCTAssertEqual(store.selection?.term.year, "2027-2028")
        XCTAssertNil(store.week(on: "2026-08-31"))
        try await save(second, to: store, day: "2027-08-30")
        XCTAssertNotNil(store.loadIssue)
        XCTAssertNil(store.week(on: "2026-08-31"))
        XCTAssertEqual(store.week(on: "2027-08-30")?.courses.first?.name, "学期 B")
        XCTAssertEqual(store.selection?.term.year, "2027-2028")
    }

    func testSavedAndRestoredTimetableDirectoryAndFilesAreExcludedFromBackup() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("imported-backup-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ImportedTimetableStore(directory: directory)
        try await save(fixture("数字信号处理"), to: store, day: "2026-08-31")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var savedFile = try XCTUnwrap(files.first)

        XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(try savedFile.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)

        var cleared = URLResourceValues()
        cleared.isExcludedFromBackup = false
        try savedFile.setResourceValues(cleared)

        let reopened = ImportedTimetableStore(directory: directory)
        await reopened.restoreAsync(day: "2026-08-31")
        XCTAssertEqual(reopened.week?.courses.first?.name, "数字信号处理")
        XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(try savedFile.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    func testRestoreOverlappingReplacementKeepsNewDataAndImportedSelection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ImportedTimetableStore(directory: directory)
        let day = "2026-08-31"
        let term = TermID(year: "2026-2027", term: "1")
        try await save(fixture("旧版本"), to: store, day: day)
        try await save(fixture("其他学期").replacingOccurrences(of: "2026-2027", with: "2027-2028"),
                       to: store, day: day)
        XCTAssertNotEqual(store.selection?.term, term)
        let replacement = try await store.preview(.text(fixture("替换版本")))

        async let reload: Void = store.restoreAsync(day: day)
        try await store.save(replacement, day: day)
        await reload

        XCTAssertEqual(store.selection, WeekSelection(term: term, number: 1))
        XCTAssertEqual(store.week?.courses.first?.name, "替换版本")
        XCTAssertEqual(store.index?.terms.count, 2)
        XCTAssertNil(store.loadIssue)

        let reopened = ImportedTimetableStore(directory: directory)
        await reopened.restoreAsync(day: day)
        XCTAssertTrue(reopened.hasRestored)
        let firstWeek = WeekSelection(term: term, number: 1)
        reopened.select(firstWeek)
        XCTAssertEqual(reopened.week?.courses.first?.name, "替换版本")
    }

    func testInitialRestoreSelectsWidgetWeekBeforePublishingAndReloadKeepsManualWeek() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let today = "2026-08-31"
        let target = "2026-09-08"
        try await save(twoWeekFixture, to: ImportedTimetableStore(directory: directory), day: today)
        let store = ImportedTimetableStore(directory: directory)
        await store.restoreAsync(day: today) { index in
            XCTAssertFalse(store.hasRestored)
            XCTAssertNil(store.selection)
            return CampusRootView.restoredImportedWeek(
                pendingDay: target, focusedDay: target, isViewingImportedTimetable: true,
                index: index, current: store.selection
            )
        }
        XCTAssertTrue(store.hasRestored)
        XCTAssertEqual(store.selection?.number, 2)
        XCTAssertEqual(store.week?.courses.first?.name, "第二周")
        store.select(try XCTUnwrap(store.index?.activeWeek(on: today)))
        await store.restoreAsync(day: target) { _ in
            XCTFail("A reload must not replay the launch request")
            return nil
        }
        XCTAssertEqual(store.selection?.number, 1)
        XCTAssertEqual(store.week?.courses.first?.name, "第一周")
    }

    func testInitialRestoreFallsBackToTodayForCancelledOrInvalidTarget() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let today = "2026-08-31"
        try await save(twoWeekFixture, to: ImportedTimetableStore(directory: directory), day: today)
        for cancelled in [true, false] {
            let store = ImportedTimetableStore(directory: directory)
            await store.restoreAsync(day: today) { index in
                guard !cancelled, let term = index.terms.first else { return nil }
                return WeekSelection(term: term.id, number: term.totalWeeks + 1)
            }
            XCTAssertEqual(store.selection?.number, 1)
            XCTAssertEqual(store.week?.courses.first?.name, "第一周")
        }
    }

    private var twoWeekFixture: String {
        """
        {
          "version":3,"encoding":"UTF-8","errors":[],
          "term":{"year":"2026-2027","term":"1","startDay":"2026-08-31","totalWeeks":2},
          "weeks":[
            {"week":1,"dates":["2026-08-31","2026-09-01","2026-09-02","2026-09-03","2026-09-04","2026-09-05","2026-09-06"],
             "classes":[{"c_1":[{"course_name":"第一周","lessArr":[1],"week":"1"}]},{},{},{},{},{},{}]},
            {"week":2,"dates":["2026-09-07","2026-09-08","2026-09-09","2026-09-10","2026-09-11","2026-09-12","2026-09-13"],
             "classes":[{"c_1":[{"course_name":"第二周","lessArr":[1],"week":"2"}]},{},{},{},{},{},{}]}
          ]
        }
        """
    }

    private func save(_ raw: String, to store: ImportedTimetableStore, day: String) async throws {
        let preview = try await store.preview(.text(raw))
        try await store.save(preview, day: day)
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
