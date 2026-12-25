import Foundation
import XCTest
@testable import UPCPocket

@MainActor
final class TimetableCustomCourseTests: XCTestCase {
    private let term1 = SchoolTerm(
        id: TermID(year: "2026-2027", term: "1"),
        label: "2026-2027 第一学期",
        startDate: "2026-09-06",
        totalWeeks: 19
    )

    private func tempFileURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("custom-courses-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("custom-courses-v1.json")
    }

    private func instant(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    func testDraftNormalizationAndValidation() {
        let valid = CustomTimetableCourseDraft(
            termYear: " 2026-2027 ",
            term: " 1 ",
            courseName: "  " + String(repeating: "数", count: 70) + "  ",
            weekday: 3,
            startPeriod: 1,
            endPeriod: 2,
            weeks: [5, 1, 3, 1, 31, 0],
            teacher: "  " + String(repeating: "王", count: 50),
            location: "  南教 105  ",
            note: "   "
        ).normalized()
        XCTAssertNotNil(valid)
        XCTAssertEqual(valid?.termYear, "2026-2027")
        XCTAssertEqual(valid?.term, "1")
        XCTAssertEqual(valid?.courseName.count, 60)
        XCTAssertEqual(valid?.weeks, [1, 3, 5])
        XCTAssertEqual(valid?.teacher?.count, 40)
        XCTAssertEqual(valid?.location, "南教 105")
        XCTAssertNil(valid?.note)

        // Invalid cases
        XCTAssertNil(CustomTimetableCourseDraft(termYear: "2026-2027", term: "1", courseName: "  ", weekday: 1, startPeriod: 1, endPeriod: 2, weeks: [1]).normalized())
        XCTAssertNil(CustomTimetableCourseDraft(termYear: "2026-2027", term: "1", courseName: "课", weekday: 0, startPeriod: 1, endPeriod: 2, weeks: [1]).normalized())
        XCTAssertNil(CustomTimetableCourseDraft(termYear: "2026-2027", term: "1", courseName: "课", weekday: 8, startPeriod: 1, endPeriod: 2, weeks: [1]).normalized())
        XCTAssertNil(CustomTimetableCourseDraft(termYear: "2026-2027", term: "1", courseName: "课", weekday: 1, startPeriod: 4, endPeriod: 3, weeks: [1]).normalized())
        XCTAssertNil(CustomTimetableCourseDraft(termYear: "2026-2027", term: "1", courseName: "课", weekday: 1, startPeriod: 1, endPeriod: 2, weeks: [0, 31]).normalized())
    }

    func testFormatCustomWeeksLabelAndISOWeekday() {
        XCTAssertEqual(formatCustomWeeksLabel([]), "")
        XCTAssertEqual(formatCustomWeeksLabel([4]), "4")
        XCTAssertEqual(formatCustomWeeksLabel([1, 3, 5, 7, 9, 11, 13, 15]), "1-15(单)")
        XCTAssertEqual(formatCustomWeeksLabel([2, 4, 6, 8, 10, 12, 14, 16]), "2-16(双)")
        XCTAssertEqual(formatCustomWeeksLabel([1, 2, 3, 4, 6, 8, 9, 10]), "1-4, 6, 8-10")
        XCTAssertEqual(formatCustomWeeksLabel([1, 3, 6]), "1, 3, 6")

        // 2026-09-07 is Monday, 2026-09-13 is Sunday.
        XCTAssertEqual(CampusClock.isoWeekday(for: "2026-09-07"), 1)
        XCTAssertEqual(CampusClock.isoWeekday(for: "2026-09-08"), 2)
        XCTAssertEqual(CampusClock.isoWeekday(for: "2026-09-09"), 3)
        XCTAssertEqual(CampusClock.isoWeekday(for: "2026-09-10"), 4)
        XCTAssertEqual(CampusClock.isoWeekday(for: "2026-09-11"), 5)
        XCTAssertEqual(CampusClock.isoWeekday(for: "2026-09-12"), 6)
        XCTAssertEqual(CampusClock.isoWeekday(for: "2026-09-13"), 7)
        XCTAssertNil(CampusClock.isoWeekday(for: "2026-02-30"))
    }

    func testStorePersistenceEditRemoveWeekIgnoreAndMaxLimit() throws {
        let fileURL = tempFileURL()
        defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }

        let store = CustomTimetableCourseStore(fileURL: fileURL)
        store.restore()
        XCTAssertTrue(store.hasRestored)
        XCTAssertTrue(store.courses.isEmpty)

        let draft = CustomTimetableCourseDraft(
            termYear: "2026-2027",
            term: "1",
            courseName: "数据结构实验",
            weekday: 1,
            startPeriod: 1,
            endPeriod: 2,
            weeks: [1, 2, 3],
            teacher: "李老师",
            location: "计科楼 201",
            note: "带笔记本"
        )
        let saved = try XCTUnwrap(store.save(draft: draft, now: instant("2026-09-07T01:00:00Z")))
        XCTAssertTrue(store.ignoreConflict(id: saved.id, signature: "TIME_OVERLAP|1|1|1-2|高等数学"))

        // Reload across instances
        let reloaded = CustomTimetableCourseStore(fileURL: fileURL)
        reloaded.restore()
        XCTAssertEqual(reloaded.courses.count, 1)
        let loadedCourse = try XCTUnwrap(reloaded.course(id: saved.id))
        XCTAssertEqual(loadedCourse.ignoredConflictSignatures, ["TIME_OVERLAP|1|1|1-2|高等数学"])
        XCTAssertEqual(loadedCourse.note, "带笔记本")

        // Editing weeks only preserves ignored signatures
        let weeksOnlyDraft = CustomTimetableCourseDraft(
            termYear: "2026-2027", term: "1", courseName: "数据结构实验",
            weekday: 1, startPeriod: 1, endPeriod: 2, weeks: [1, 2, 3, 4],
            teacher: "王老师", location: "计科楼 202", note: "更新"
        )
        let updatedSameSlot = try XCTUnwrap(reloaded.save(draft: weeksOnlyDraft, editingID: saved.id))
        XCTAssertEqual(updatedSameSlot.ignoredConflictSignatures, ["TIME_OVERLAP|1|1|1-2|高等数学"])

        // Editing slot clears stale ignored signatures
        let changedSlotDraft = CustomTimetableCourseDraft(
            termYear: "2026-2027", term: "1", courseName: "数据结构实验",
            weekday: 2, startPeriod: 3, endPeriod: 4, weeks: [1, 2],
            teacher: "王老师", location: "计科楼 202", note: nil
        )
        let updatedNewSlot = try XCTUnwrap(reloaded.save(draft: changedSlotDraft, editingID: saved.id))
        XCTAssertTrue(updatedNewSlot.ignoredConflictSignatures.isEmpty)

        // Removing one week retains course; removing last week deletes it
        XCTAssertTrue(reloaded.removeWeek(id: saved.id, week: 1))
        XCTAssertEqual(reloaded.course(id: saved.id)?.weeks, [2])
        XCTAssertTrue(reloaded.removeWeek(id: saved.id, week: 2))
        XCTAssertNil(reloaded.course(id: saved.id))
        XCTAssertFalse(reloaded.delete(id: saved.id))

        // Enforce maxCourses limit
        let mem = CustomTimetableCourseStore.inMemory()
        for i in 0..<CustomTimetableCourseStore.maxCourses {
            XCTAssertNotNil(mem.save(draft: CustomTimetableCourseDraft(
                termYear: "2026-2027", term: "1", courseName: "课程\(i)",
                weekday: 1, startPeriod: 1, endPeriod: 2, weeks: [1]
            )))
        }
        XCTAssertNil(mem.save(draft: CustomTimetableCourseDraft(
            termYear: "2026-2027", term: "1", courseName: "溢出课程",
            weekday: 1, startPeriod: 1, endPeriod: 2, weeks: [1]
        )))
        XCTAssertNotNil(mem.storageIssue)
    }

    func testProjectionAndConflictDetectionAndResolution() {
        let days = BuiltInTimetableTerms.weekDates(term: term1, week: 1)
        // 2026-09-06 is Sunday (ISO 7), 2026-09-07 is Monday (ISO 1).
        XCTAssertEqual(days.first, "2026-09-06")
        XCTAssertEqual(days[1], "2026-09-07")
        XCTAssertEqual(days.last, "2026-09-12")

        let official = [
            CourseMeeting(id: "off1", name: "高等数学（A）", day: "2026-09-07", firstPeriod: 1, lastPeriod: 2, location: "南教 101", teacher: "张", weeks: "1-16"),
            CourseMeeting(id: "off2", name: "大学英语", day: "2026-09-07", firstPeriod: 3, lastPeriod: 4, location: "南教 102", teacher: "李", weeks: "1-16"),
            CourseMeeting(id: "off3", name: "物理实验", day: "2026-09-08", firstPeriod: 5, lastPeriod: 6, location: "实验楼", teacher: "赵", weeks: "1-16")
        ]

        let duplicateCustom = CustomTimetableCourse(
            id: "c-dup", termYear: "2026-2027", term: "1", courseName: "高等数学 A",
            weekday: 1, startPeriod: 1, endPeriod: 2, weeks: [1, 2],
            createdAtEpochMillis: 0, updatedAtEpochMillis: 0
        )
        let overlapCustom = CustomTimetableCourse(
            id: "c-ovl", termYear: "2026-2027", term: "1", courseName: "社团答疑",
            weekday: 1, startPeriod: 2, endPeriod: 3, weeks: [1],
            createdAtEpochMillis: 0, updatedAtEpochMillis: 0
        )
        let nonConflictCustom = CustomTimetableCourse(
            id: "c-ok", termYear: "2026-2027", term: "1", courseName: "晚间自习",
            weekday: 1, startPeriod: 9, endPeriod: 10, weeks: [1],
            createdAtEpochMillis: 0, updatedAtEpochMillis: 0
        )

        let projected = projectCustomCoursesForDate([duplicateCustom, overlapCustom, nonConflictCustom], day: "2026-09-07", terms: BuiltInTimetableTerms.defaultTerms)
        XCTAssertEqual(projected.count, 3)
        XCTAssertTrue(projected.allSatisfy(\.isCustom))

        let conflicts = detectCustomCourseConflicts(
            officialMeetings: official,
            customCourses: [overlapCustom, duplicateCustom, nonConflictCustom],
            term: term1,
            week: 1,
            days: days
        )
        XCTAssertEqual(conflicts.count, 3)
        // Duplicate is sorted first
        XCTAssertEqual(conflicts[0].kind, .duplicate)
        XCTAssertEqual(conflicts[0].customCourseId, "c-dup")
        XCTAssertEqual(conflicts[1].kind, .timeOverlap)
        XCTAssertEqual(conflicts[1].customCourseId, "c-ovl")
        XCTAssertEqual(conflicts[2].kind, .timeOverlap)
        XCTAssertEqual(conflicts[2].customCourseId, "c-ovl")

        // Ignoring one signature suppresses only that conflict
        let ignoredDup = CustomTimetableCourse(
            id: duplicateCustom.id, termYear: duplicateCustom.termYear, term: duplicateCustom.term,
            courseName: duplicateCustom.courseName, weekday: duplicateCustom.weekday,
            startPeriod: duplicateCustom.startPeriod, endPeriod: duplicateCustom.endPeriod,
            weeks: duplicateCustom.weeks, ignoredConflictSignatures: [conflicts[0].signature],
            createdAtEpochMillis: 0, updatedAtEpochMillis: 0
        )
        let afterIgnore = detectCustomCourseConflicts(
            officialMeetings: official,
            customCourses: [ignoredDup, overlapCustom],
            term: term1,
            week: 1,
            days: days
        )
        XCTAssertEqual(afterIgnore.count, 2)
        XCTAssertTrue(afterIgnore.allSatisfy { $0.kind == .timeOverlap })

        // Merge with base == nil returns custom-only week
        let customOnlyWeek = mergeSchoolWeek(
            base: nil, term: term1,
            selection: WeekSelection(term: term1.id, number: 1),
            customCourses: [duplicateCustom],
            onlyCustom: false
        )
        XCTAssertEqual(customOnlyWeek?.courses.count, 1)
        XCTAssertTrue(customOnlyWeek?.courses.first?.isCustom == true)
    }

    func testWidgetBridgeIncludesCustomCoursesWithoutAccountAndAfterAccountClear() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("widget-custom-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let widgetStore = TimetableWidgetStore(fileURL: dir.appendingPathComponent("timetable-widget-v1.json"))
        let bridge = TimetableWidgetBridge(store: widgetStore) {}

        let suite = "TimetableCustomCourseTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let account = SchoolAccountModel(vault: EmptyTestVault())
        account.restore()
        let planner = LocalPlanner(defaults: defaults, now: instant("2026-09-07T01:00:00Z"))
        let imported = ImportedTimetableStore(directory: dir.appendingPathComponent("imported"))
        await imported.restoreAsync()

        let timetable = TimetableModel(service: MissingCacheTestTimetable(), defaults: defaults, now: { self.instant("2026-09-07T01:00:00Z") })
        await timetable.restore()

        let customStore = CustomTimetableCourseStore.inMemory()
        _ = customStore.save(draft: CustomTimetableCourseDraft(
            termYear: "2026-2027", term: "1", courseName: "本机自习课",
            weekday: 1, startPeriod: 3, endPeriod: 4, weeks: [1], location: "图书馆"
        ))

        let now = instant("2026-09-07T01:00:00Z")
        let payload = await bridge.buildPayload(
            timetable: timetable,
            imported: imported,
            account: account,
            planner: planner,
            showImported: false,
            palette: .ocean,
            now: now,
            customCourses: customStore
        )
        XCTAssertEqual(payload.status, .ready)
        let monday = try XCTUnwrap(payload.days.first { $0.day == "2026-09-07" })
        XCTAssertEqual(monday.state, .courses)
        XCTAssertEqual(monday.courses.map(\.name), ["本机自习课"])

        // Clearing for account change preserves custom courses and subsequent sync restores them
        _ = try await bridge.clearForAccountChange(showImported: false, palette: .ocean, now: now)
        let result = await bridge.sync(
            timetable: timetable,
            imported: imported,
            account: account,
            planner: planner,
            showImported: false,
            palette: .ocean,
            now: now,
            customCourses: customStore
        )
        XCTAssertEqual(result, .written)
        let reloaded = try XCTUnwrap(widgetStore.load())
        XCTAssertEqual(reloaded.status, .ready)
        XCTAssertEqual(reloaded.days.first { $0.day == "2026-09-07" }?.courses.map(\.name), ["本机自习课"])
    }
}

@MainActor
private final class EmptyTestVault: SchoolAccountVault {
    func read() throws -> SchoolAccountRecord? { nil }
    func write(_ record: SchoolAccountRecord) throws {}
    func delete() throws {}
}

@MainActor
private final class MissingCacheTestTimetable: TimetableService {
    func cachedIndex() async -> Result<SchoolIndex, PocketIssue> { .failure(.cacheMissing) }
    func cachedWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> { .failure(.cacheMissing) }
    func cachedWeek(on day: String) async -> Result<SchoolWeek, PocketIssue> { .failure(.cacheMissing) }
    func syncWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> { .failure(.closedSource) }
    func beginLogin() async -> Result<SchoolLogin, PocketIssue> { .failure(.closedSource) }
    func signOut() async -> Result<Void, PocketIssue> { .success(()) }
    func time(for period: Int) -> BellTime? {
        switch period {
        case 1: BellTime(startsAt: "08:00", endsAt: "08:45")
        case 2: BellTime(startsAt: "08:50", endsAt: "09:35")
        case 3: BellTime(startsAt: "09:55", endsAt: "10:40")
        case 4: BellTime(startsAt: "10:45", endsAt: "11:30")
        default: nil
        }
    }
}
