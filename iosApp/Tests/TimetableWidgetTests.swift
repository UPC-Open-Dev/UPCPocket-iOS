import Foundation
import XCTest
@testable import UPCPocket

@MainActor
final class TimetableWidgetTests: XCTestCase {
    func testWidgetStoreRoundTripRejectsCorruptionAndClears() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("widget-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("timetable-widget-v1.json")
        let store = TimetableWidgetStore(fileURL: fileURL)

        XCTAssertNil(store.load())
        let payload = samplePayload()
        XCTAssertTrue(store.save(payload))
        XCTAssertEqual(store.load(), payload)

        let legacy = TimetableWidgetPayload(
            schemaVersion: 1, source: payload.source, status: payload.status,
            generatedAtEpochMillis: payload.generatedAtEpochMillis, paletteRawValue: payload.paletteRawValue,
            days: payload.days
        )
        try JSONEncoder().encode(legacy).write(to: fileURL)
        XCTAssertNil(store.load())

        try Data("not-json".utf8).write(to: fileURL)
        XCTAssertNil(store.load())

        let oversized = Data(repeating: 0x20, count: 2 * 1024 * 1024 + 10)
        try oversized.write(to: fileURL)
        XCTAssertNil(store.load())

        XCTAssertTrue(store.clear())
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertNil(store.load())
    }

    func testWidgetStoreClearReturnsFalseWhenDirectoryIsReadOnly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("widget-readonly-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }

        let fileURL = dir.appendingPathComponent("timetable-widget-v1.json")
        let store = TimetableWidgetStore(fileURL: fileURL)
        XCTAssertTrue(store.save(samplePayload()))

        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        XCTAssertFalse(store.clear())
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        XCTAssertTrue(store.clear())
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testTodayPresentationResolvesInProgressUpcomingUnknownEndedEmptyAndStates() throws {
        let payload = samplePayload()
        // 2026-09-01: course1 08:00-09:40, course2 14:00-15:40, course3 unknown time
        let at0730 = try XCTUnwrap(WidgetCampusClock.date(on: "2026-09-01", minute: 450))
        let pUpcoming = TodayTimetablePresentation.build(from: payload, now: at0730)
        guard case .upcoming(let first, _) = pUpcoming.mode else {
            return XCTFail("Expected upcoming before 08:00")
        }
        XCTAssertEqual(first.name, "高等数学")
        XCTAssertEqual(pUpcoming.sideCourses.count, 2)
        XCTAssertEqual(pUpcoming.sideHeader, "后续课程")

        let at0830 = try XCTUnwrap(WidgetCampusClock.date(on: "2026-09-01", minute: 510))
        let pInProgress = TodayTimetablePresentation.build(from: payload, now: at0830)
        guard case .inProgress(let active, let remaining, _) = pInProgress.mode else {
            return XCTFail("Expected inProgress at 08:30")
        }
        XCTAssertEqual(active.name, "高等数学")
        XCTAssertEqual(remaining, 70)
        XCTAssertEqual(pInProgress.sideCourses.map(\.name), ["大学物理", "体育"])

        // When only timed courses exist (2026-09-02: 10:00-11:40) and time is after end -> .ended
        let at1800NextDay = try XCTUnwrap(WidgetCampusClock.date(on: "2026-09-02", minute: 1080))
        let pEnded = TodayTimetablePresentation.build(from: payload, now: at1800NextDay)
        guard case .ended(let last) = pEnded.mode else {
            return XCTFail("Expected ended at 18:00 on 2026-09-02")
        }
        XCTAssertEqual(last.name, "大学英语")

        // Empty day (2026-09-03 explicitly .empty) -> .empty
        let emptyDay = try XCTUnwrap(WidgetCampusClock.date(on: "2026-09-03", minute: 540))
        let pEmpty = TodayTimetablePresentation.build(from: payload, now: emptyDay)
        XCTAssertEqual(pEmpty.mode, .empty)

        // Unsynced day (2026-09-04 explicitly .unsynced) -> never fakes empty!
        let unsyncedDay = try XCTUnwrap(WidgetCampusClock.date(on: "2026-09-04", minute: 540))
        let pUnsynced = TodayTimetablePresentation.build(from: payload, now: unsyncedDay)
        guard case .state(let headline, _, let tag, let isWarning, _) = pUnsynced.mode else {
            return XCTFail("Expected unsynced state")
        }
        XCTAssertEqual(headline, "本周课表未同步")
        XCTAssertEqual(tag, "未同步")
        XCTAssertTrue(isWarning)

        // Missing account -> deep link opens account
        let noAccountPayload = TimetableWidgetPayload(
            schemaVersion: TimetableWidgetPayload.currentSchemaVersion,
            source: .campus,
            status: .noAccount,
            generatedAtEpochMillis: 1000,
            paletteRawValue: "classic",
            days: []
        )
        let pNoAccount = TodayTimetablePresentation.build(from: noAccountPayload, now: at0830)
        XCTAssertEqual(pNoAccount.deepLinkURL, TimetableWidgetDeepLink.accountURL)
    }

    func testTodayTomorrowAndWeekPresentationsAlignSundayToSaturday() throws {
        let payload = samplePayload()
        // 2026-09-03 is Thursday -> week is Sunday 2026-08-30 .. Saturday 2026-09-05
        let thu = try XCTUnwrap(WidgetCampusClock.date(on: "2026-09-03", minute: 600))
        let tt = TodayTomorrowPresentation.build(from: payload, now: thu)
        guard case .ready(let colToday, let colTomorrow) = tt.state else {
            return XCTFail("Expected TodayTomorrow ready")
        }
        XCTAssertEqual(colToday.state, .empty)
        XCTAssertEqual(colTomorrow.state, .unsynced)

        let week = WeekTimetablePresentation.build(from: payload, now: thu)
        XCTAssertEqual(week.weekStart, "2026-08-30")
        XCTAssertEqual(week.weekEnd, "2026-09-05")
        XCTAssertEqual(week.rangeLabel, "8/30–9/5")
        XCTAssertEqual(week.weekNumber, 1)
        guard case .days(let rows) = week.state else {
            return XCTFail("Expected 7 day rows")
        }
        XCTAssertEqual(rows.count, 7)
        XCTAssertEqual(rows.first?.day, "2026-08-30")
        XCTAssertEqual(rows.last?.day, "2026-09-05")
        XCTAssertEqual(rows.filter(\.isToday).map(\.day), ["2026-09-03"])
        XCTAssertEqual(rows[2].courses.count, 3)
        XCTAssertEqual(rows[5].state, .unsynced)
    }

    func testTimelineScheduleIncludesCourseBoundariesAndShanghaiMidnight() throws {
        let payload = samplePayload()
        let at0730 = try XCTUnwrap(WidgetCampusClock.date(on: "2026-09-01", minute: 450))
        let schedule = TimetableWidgetTimeline.entryDates(for: payload, from: at0730)
        // Expected: 07:30, 08:00, 09:40, 14:00, 15:40, 2026-09-02 00:00
        XCTAssertEqual(schedule.entries.count, 6)
        XCTAssertEqual(schedule.reloadAfter, WidgetCampusClock.date(on: "2026-09-02", minute: 0))
    }

    func testBridgeSyncsCampusAndImportedAndClearsOnAccountChange() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bridge-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let widgetFile = dir.appendingPathComponent("widget.json")
        let importDir = dir.appendingPathComponent("imports")
        let defaults = UserDefaults(suiteName: "TimetableWidgetTests.\(UUID().uuidString)")!
        defer { defaults.removePersistentDomain(forName: "TimetableWidgetTests.\(UUID().uuidString)") }

        var reloadCount = 0
        let store = TimetableWidgetStore(fileURL: widgetFile)
        let bridge = TimetableWidgetBridge(store: store) { reloadCount += 1 }

        let now = try XCTUnwrap(WidgetCampusClock.date(on: "2026-09-01", minute: 500))
        let service = WidgetStubTimetableService(day: "2026-09-01")
        let timetable = TimetableModel(service: service, defaults: defaults, now: { now })
        await timetable.reloadCache()

        let imported = ImportedTimetableStore(directory: importDir)
        let v3Raw = """
        {
          "version":3,"encoding":"UTF-8","errors":[],
          "term":{"year":"2026-2027","term":"1","startDay":"2026-08-31","totalWeeks":1},
          "weeks":[{"week":1,"dates":["2026-08-31","2026-09-01","2026-09-02","2026-09-03","2026-09-04","2026-09-05","2026-09-06"],
          "classes":[{},{"c_1":[{"course_name":"导入物理","lessArr":[3,4],"course_time":"10:00~11:40","week":"1"}]},{},{},{},{},{}]}]
        }
        """
        let preview = try await imported.preview(.text(v3Raw))
        try await imported.save(preview, day: "2026-09-01")

        let vault = WidgetAccountVault()
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "u1", password: "p1"), version: "v1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()

        let planner = LocalPlanner(defaults: defaults)
        let knownDue = try XCTUnwrap(WidgetCampusClock.date(on: "2026-09-01", minute: 540))
        let earlier = try XCTUnwrap(WidgetCampusClock.date(on: "2026-09-01", minute: 450))
        let dueID = try XCTUnwrap(planner.saveItem(title: "交报告", scheduledAt: earlier, todo: PlannerTodoDetails(dueAt: knownDue)))
        _ = planner.saveItem(title: "组会", scheduledAt: earlier)
        let completed = try XCTUnwrap(planner.saveItem(title: "已完成", scheduledAt: nil, todo: PlannerTodoDetails(dueAt: knownDue)))
        _ = planner.toggleItem(completed)
        _ = planner.saveItem(title: "无截止日期", scheduledAt: nil, todo: PlannerTodoDetails())
        let futureDue = try XCTUnwrap(WidgetCampusClock.date(on: "2026-09-19", minute: 0))
        _ = planner.saveItem(title: "两周后", scheduledAt: nil, todo: PlannerTodoDetails(dueAt: futureDue))

        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(samplePayload())) as? [String: Any])
        legacy["schemaVersion"] = 2
        legacy["days"] = try XCTUnwrap(legacy["days"] as? [[String: Any]]).map { entry in
            var day = entry
            day.removeValue(forKey: "agenda")
            return day
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: legacy).write(to: widgetFile)
        XCTAssertNil(store.load())

        await bridge.sync(timetable: timetable, imported: imported, account: account, planner: planner, showImported: false, palette: .ocean, now: now)
        XCTAssertEqual(reloadCount, 1)
        let savedCampus = try XCTUnwrap(store.load())
        XCTAssertEqual(savedCampus.source, .campus)
        XCTAssertEqual(savedCampus.schemaVersion, 3)
        XCTAssertEqual(savedCampus.days.count, 35)
        XCTAssertEqual(savedCampus.days.first?.day, "2026-08-16")
        XCTAssertEqual(savedCampus.days.last?.day, "2026-09-19")
        let local = try XCTUnwrap(savedCampus.days.first { $0.day == "2026-09-01" }?.agenda)
        XCTAssertEqual(local.map(\.title), ["组会", "交报告"])
        XCTAssertEqual(local.map(\.timeLabel), ["07:30", "09:00"])
        XCTAssertEqual(local.filter { $0.id == dueID }.count, 1)
        XCTAssertEqual(savedCampus.days.last?.agenda.map(\.title), ["两周后"])
        XCTAssertEqual(local.last?.isOverdue(at: now), false)
        XCTAssertEqual(local.last?.isOverdue(at: knownDue.addingTimeInterval(1)), true)
        XCTAssertEqual(savedCampus.paletteRawValue, "ocean")
        XCTAssertEqual(savedCampus.days.first { $0.day == "2026-09-01" }?.courses.first?.name, "电路原理")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(savedCampus), as: UTF8.self).contains("teacher"))

        // Repeated identical sync skips reload
        await bridge.sync(timetable: timetable, imported: imported, account: account, planner: planner, showImported: false, palette: .ocean, now: now)
        XCTAssertEqual(reloadCount, 1)

        // A cold launch must not replace the saved widget with an empty imported timetable.
        let loading = ImportedTimetableStore(directory: importDir)
        let deferred = await bridge.sync(timetable: timetable, imported: loading, account: account,
                                         planner: planner, showImported: true, palette: .classic, now: now)
        XCTAssertEqual(deferred, .deferred)
        XCTAssertEqual(store.load()?.source, savedCampus.source)
        XCTAssertEqual(reloadCount, 1)

        // Switching to imported uses imported courses
        await bridge.sync(timetable: timetable, imported: imported, account: account, planner: planner, showImported: true, palette: .classic, now: now)
        XCTAssertEqual(reloadCount, 2)
        let savedImported = try XCTUnwrap(store.load())
        XCTAssertEqual(savedImported.source, .imported)
        XCTAssertEqual(savedImported.days.first { $0.day == "2026-09-01" }?.agenda, local)
        XCTAssertEqual(savedImported.days.first { $0.day == "2026-09-01" }?.courses.first?.name, "导入物理")

        // An imported snapshot remains available while that source is selected.
        let preservedImported = try await bridge.clearForAccountChange(showImported: true, palette: .classic, now: now)
        XCTAssertTrue(preservedImported)
        XCTAssertEqual(reloadCount, 2)
        XCTAssertEqual(store.load(), savedImported)

        // The preference can change before the App Group snapshot is replaced.
        XCTAssertTrue(store.save(savedCampus))
        let clearedCampus = try await bridge.clearForAccountChange(showImported: true, palette: .classic, now: now)
        XCTAssertTrue(clearedCampus)
        XCTAssertEqual(reloadCount, 3)
        XCTAssertEqual(store.load()?.status, .noAccount)
        XCTAssertEqual(store.load()?.days, [])
        XCTAssertEqual(planner.allItems.count, 5)
    }

    func testBridgeDiscardsStaleAsyncSyncAfterAccountClearAndRetriesAfterSaveFailure() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bridge-race-\(UUID().uuidString)", isDirectory: true)
        let roDir = dir.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: roDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: roDir.path)
            try? FileManager.default.removeItem(at: dir)
        }

        let widgetFile = dir.appendingPathComponent("widget.json")
        let importDir = dir.appendingPathComponent("imports")
        let defaults = UserDefaults(suiteName: "TimetableWidgetTests.Race.\(UUID().uuidString)")!
        defer { defaults.removePersistentDomain(forName: "TimetableWidgetTests.Race.\(UUID().uuidString)") }

        let now = try XCTUnwrap(WidgetCampusClock.date(on: "2026-09-01", minute: 500))
        let service = WidgetStubTimetableService(day: "2026-09-01")
        let timetable = TimetableModel(service: service, defaults: defaults, now: { now })
        await timetable.reloadCache()
        let imported = ImportedTimetableStore(directory: importDir)
        let vault = WidgetAccountVault()
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "u1", password: "p1"), version: "v1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()

        var reloadCount = 0
        let store = TimetableWidgetStore(fileURL: widgetFile)
        let bridge = TimetableWidgetBridge(store: store) { reloadCount += 1 }

        let planner = LocalPlanner(defaults: UserDefaults(suiteName: UUID().uuidString)!)

        // Suspend an in-flight sync inside buildPayload while account change clears widget snapshot.
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        var triggered = false
        service.onCachedWeekOnDay = {
            if !triggered {
                triggered = true
                entered.continuation.finish()
                for await _ in release.stream {}
            }
        }

        let syncTask = Task {
            await bridge.sync(timetable: timetable, imported: imported, account: account, planner: planner, showImported: false, palette: .ocean, now: now)
        }
        for await _ in entered.stream {}

        vault.record = nil
        account.restore()
        _ = try await bridge.clearForAccountChange(showImported: false, palette: .classic, now: now)
        XCTAssertEqual(store.load()?.status, .noAccount)

        release.continuation.finish()
        let result = await syncTask.value
        XCTAssertEqual(result, .deferred)

        // Late sync payload must NOT overwrite .noAccount written during cleanup!
        XCTAssertEqual(store.load()?.status, .noAccount)

        // Save failure must NOT cache lastSyncedContent so retry succeeds once writable.
        let nestedFile = roDir.appendingPathComponent("sub/widget.json")
        let failingStore = TimetableWidgetStore(fileURL: nestedFile)
        var lockedReloads = 0
        let retryBridge = TimetableWidgetBridge(store: failingStore) { lockedReloads += 1 }
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: roDir.path)

        await retryBridge.sync(timetable: timetable, imported: imported, account: account, planner: planner, showImported: false, palette: .ocean, now: now)
        XCTAssertEqual(lockedReloads, 0)
        XCTAssertNil(failingStore.load())

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: roDir.path)
        await retryBridge.sync(timetable: timetable, imported: imported, account: account, planner: planner, showImported: false, palette: .ocean, now: now)
        XCTAssertEqual(lockedReloads, 1)
        XCTAssertNotNil(failingStore.load())

        // Failed clearForAccountChange throws SchoolAccountError.cleanup, latches cleanupPending, and recovers later.
        let lockableFile = roDir.appendingPathComponent("widget-lockable.json")
        let lockableStore = TimetableWidgetStore(fileURL: lockableFile)
        let pendingBridge = TimetableWidgetBridge(store: lockableStore) {}
        XCTAssertTrue(lockableStore.save(samplePayload()))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: roDir.path)

        do {
            try await pendingBridge.clearForAccountChange(showImported: false, palette: .classic, now: now)
            XCTFail("Expected cleanup error")
        } catch SchoolAccountError.cleanup {
            XCTAssertTrue(pendingBridge.cleanupPending)
        }

        // Subsequent sync skips while clear remains blocked, then recovers once writable.
        await pendingBridge.sync(timetable: timetable, imported: imported, account: account, planner: planner, showImported: false, palette: .classic, now: now)
        XCTAssertTrue(pendingBridge.cleanupPending)

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: roDir.path)
        await pendingBridge.sync(timetable: timetable, imported: imported, account: account, planner: planner, showImported: false, palette: .classic, now: now)
        XCTAssertFalse(pendingBridge.cleanupPending)
    }

    func testAgendaPresentationWithActiveEndedAndUnavailableCourses() throws {
        let day = "2026-09-02"
        let beforeClass = try XCTUnwrap(WidgetCampusClock.date(on: day, minute: 570))
        let afterClass = try XCTUnwrap(WidgetCampusClock.date(on: day, minute: 720))
        let due = try XCTUnwrap(WidgetCampusClock.date(on: day, minute: 600))
        let todo = TimetableWidgetAgendaItem(id: UUID(), title: "交作业", timeLabel: "10:00", startMinute: 600,
                                            isAllDay: false, isTodo: true, dueAtEpochMillis: Int64(due.timeIntervalSince1970 * 1000))
        let courseDay = try XCTUnwrap(samplePayload().days.first { $0.day == day })
        var dated = courseDay
        dated.agenda = [todo]
        let earlierDay = TimetableWidgetDay(day: "2026-09-01", weekNumber: 1, state: .empty, fetchedAtEpochMillis: nil, courses: [], agenda: [todo])
        let payload = TimetableWidgetPayload(schemaVersion: 3, source: .imported, status: .ready,
                                             generatedAtEpochMillis: 0, paletteRawValue: "classic", days: [earlierDay, dated])
        let upcoming = TodayTimetablePresentation.build(from: payload, now: beforeClass)
        guard case .upcoming = upcoming.mode else { return XCTFail("Expected the upcoming class") }
        XCTAssertEqual(upcoming.sideAgenda, [todo])
        XCTAssertEqual(TodayTimetablePresentation.build(from: payload, now: afterClass).mode, .agenda(todo))
        let emptyTime = try XCTUnwrap(WidgetCampusClock.date(on: earlierDay.day, minute: 660))
        XCTAssertEqual(TodayTimetablePresentation.build(from: payload, now: emptyTime).mode, .agenda(todo))
        guard case .ended = TodayTimetablePresentation.build(from: payload, now: afterClass, includeAgenda: false).mode else {
            return XCTFail("Expected the course-only accessory presentation")
        }
        guard case .ready(let today, let tomorrow) = TodayTomorrowPresentation.build(from: payload, now: emptyTime).state else {
            return XCTFail("Expected agendas for both days")
        }
        XCTAssertEqual(today.agenda, [todo])
        XCTAssertEqual(tomorrow.courses, courseDay.courses)
        XCTAssertEqual(tomorrow.agenda, [todo])
        let mixed = TimetableWidgetItem.visible(courses: samplePayload().days.first { $0.day == "2026-09-01" }?.courses ?? [], agenda: [todo], limit: 2)
        XCTAssertEqual(mixed.count, 2)
        XCTAssertTrue(mixed.contains { $0.id == "agenda-\(todo.id)" })
        let hiddenCourses = TimetableWidgetPayload(schemaVersion: 3, source: .campus, status: .cleanupRequired,
                                                   generatedAtEpochMillis: 0, paletteRawValue: "classic", days: [dated])
        let shiftedNow = try XCTUnwrap(WidgetCampusClock.date("2026-09-09"))
        let week = WeekTimetablePresentation.build(from: hiddenCourses, now: shiftedNow, offset: -1)
        guard case .days(let rows) = week.state else { return XCTFail("Expected local agenda while clearing school courses") }
        XCTAssertEqual(week.deepLinkURL, TimetableWidgetDeepLink.timetableURL(day: "2026-08-30"))
        XCTAssertEqual(rows.flatMap(\.courses), [])
        XCTAssertEqual(rows.flatMap(\.agenda), [todo])
        XCTAssertTrue(TimetableWidgetTimeline.entryDates(for: payload, from: beforeClass).entries.contains(due.addingTimeInterval(1)))
    }

    func testWeekOffsetActionsClampPersistAndResetOnShanghaiSunday() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("week.json")
        let weekStore = TimetableWeekOffsetStore(fileURL: url)
        let saturday = try XCTUnwrap(WidgetCampusClock.date(on: "2026-09-05", minute: 1439))
        let sunday = saturday.addingTimeInterval(60)
        XCTAssertNil(weekStore.load())
        for _ in 0..<3 {
            let tap = TimetableWeekShiftIntent(.next)
            XCTAssertTrue(weekStore.apply(tap.shift, now: saturday))
        }
        let saved = try XCTUnwrap(TimetableWeekOffsetStore(fileURL: url).load())
        XCTAssertEqual(saved.anchorWeekStart, "2026-08-30")
        XCTAssertEqual(saved.offset(on: WidgetCampusClock.day(saturday)), 2)
        XCTAssertEqual(saved.offset(on: WidgetCampusClock.day(sunday)), 0)
        for _ in 0..<3 {
            XCTAssertTrue(weekStore.apply(TimetableWeekShiftIntent(.previous).shift, now: sunday))
        }
        XCTAssertEqual(weekStore.load()?.anchorWeekStart, "2026-09-06")
        XCTAssertEqual(weekStore.load()?.offset, -2)
        XCTAssertTrue(weekStore.apply(TimetableWeekShiftIntent(.reset).shift, now: sunday))
        XCTAssertEqual(weekStore.load()?.offset, 0)
    }

    func testCoursePaletteMatchesAndroidHashAndMaintainsContrast() {
        XCTAssertEqual(CoursePalette.colorCount, 20)
        XCTAssertEqual(CoursePalette.index(for: "高等数学"), 5)
        XCTAssertEqual(WidgetCoursePalette.paletteIndex(for: "高等数学"), CoursePalette.index(for: "高等数学"))
        XCTAssertEqual(CoursePalette.index(for: "Café"), CoursePalette.index(for: "  Café "))
        for palette in AppearancePalette.allCases {
            for dark in [false, true] {
                let tiles = (0..<20).map { WidgetCoursePalette.tile(for: $0, paletteRawValue: palette.rawValue, dark: dark) }
                XCTAssertEqual(tiles.filter { tile in tiles.filter { $0.fill == tile.fill }.count == 1 }.count, 20)
                for tile in tiles { XCTAssertGreaterThanOrEqual(tile.fill.contrast(with: tile.text), 4.5) }
            }
        }
        XCTAssertEqual(WidgetCoursePalette.tile(for: 0, paletteRawValue: "classic", dark: false).fill, .init(0x8DD3C7))
        XCTAssertEqual(WidgetCoursePalette.tile(for: 0, paletteRawValue: "classic", dark: true).fill, .init(0x285E55))
    }

    private func samplePayload() -> TimetableWidgetPayload {
        let week1Courses = [
            TimetableWidgetCourse(
                id: "c1",
                name: "高等数学",
                location: "讲堂群 101",
                firstPeriod: 1,
                lastPeriod: 2,
                startsAt: "08:00",
                endsAt: "09:40",
                startMinute: 480,
                endMinute: 580,
                colorIndex: 0
            ),
            TimetableWidgetCourse(
                id: "c2",
                name: "大学物理",
                location: "南教 202",
                firstPeriod: 5,
                lastPeriod: 6,
                startsAt: "14:00",
                endsAt: "15:40",
                startMinute: 840,
                endMinute: 940,
                colorIndex: 1
            ),
            TimetableWidgetCourse(
                id: "c3",
                name: "体育",
                location: "操场",
                firstPeriod: 9,
                lastPeriod: 10,
                startsAt: nil,
                endsAt: nil,
                startMinute: nil,
                endMinute: nil,
                colorIndex: 2
            ),
        ]
        let day2Course = TimetableWidgetCourse(
            id: "c4",
            name: "大学英语",
            location: "讲堂群 301",
            firstPeriod: 3,
            lastPeriod: 4,
            startsAt: "10:00",
            endsAt: "11:40",
            startMinute: 600,
            endMinute: 700,
            colorIndex: 3
        )
        return TimetableWidgetPayload(
            schemaVersion: TimetableWidgetPayload.currentSchemaVersion,
            source: .campus,
            status: .ready,
            generatedAtEpochMillis: 1_700_000_000_000,
            paletteRawValue: "classic",
            days: [
                TimetableWidgetDay(day: "2026-08-30", weekNumber: 1, state: .empty, fetchedAtEpochMillis: 1000, courses: []),
                TimetableWidgetDay(day: "2026-08-31", weekNumber: 1, state: .empty, fetchedAtEpochMillis: 1000, courses: []),
                TimetableWidgetDay(day: "2026-09-01", weekNumber: 1, state: .courses, fetchedAtEpochMillis: 1000, courses: week1Courses),
                TimetableWidgetDay(day: "2026-09-02", weekNumber: 1, state: .courses, fetchedAtEpochMillis: 1000, courses: [day2Course]),
                TimetableWidgetDay(day: "2026-09-03", weekNumber: 1, state: .empty, fetchedAtEpochMillis: 1000, courses: []),
                TimetableWidgetDay(day: "2026-09-04", weekNumber: 1, state: .unsynced, fetchedAtEpochMillis: nil, courses: []),
                TimetableWidgetDay(day: "2026-09-05", weekNumber: 1, state: .empty, fetchedAtEpochMillis: 1000, courses: []),
            ]
        )
    }
}

@MainActor
private final class WidgetAccountVault: SchoolAccountVault {
    var record: SchoolAccountRecord?
    func read() throws -> SchoolAccountRecord? { record }
    func write(_ record: SchoolAccountRecord) throws { self.record = record }
    func delete() throws { record = nil }
}

@MainActor
private final class WidgetStubTimetableService: TimetableService {
    let day: String
    let termID = TermID(year: "2026-2027", term: "1")
    var onCachedWeekOnDay: (() async -> Void)?
    init(day: String) { self.day = day }

    func cachedIndex() async -> Result<SchoolIndex, PocketIssue> {
        .success(SchoolIndex(terms: [SchoolTerm(id: termID, label: "2026-2027-1", startDate: "2026-08-31", totalWeeks: 2)], currentTerm: termID, reportedWeek: 1))
    }

    func cachedWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> {
        guard selection.number == 1 else { return .failure(.cacheMissing) }
        return .success(makeWeek())
    }

    func cachedWeek(on day: String) async -> Result<SchoolWeek, PocketIssue> {
        if let onCachedWeekOnDay { await onCachedWeekOnDay() }
        guard day >= "2026-08-31", day <= "2026-09-06" else { return .failure(.cacheMissing) }
        return .success(makeWeek())
    }

    func syncWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> {
        .failure(.network)
    }

    func beginLogin() async -> Result<SchoolLogin, PocketIssue> {
        .failure(.unexpected)
    }

    func signOut() async -> Result<Void, PocketIssue> {
        .success(())
    }

    func time(for period: Int) -> BellTime? {
        period == 1 ? BellTime(startsAt: "08:00", endsAt: "08:45")
            : (period == 2 ? BellTime(startsAt: "08:55", endsAt: "09:40") : nil)
    }

    private func makeWeek() -> SchoolWeek {
        SchoolWeek(
            selection: WeekSelection(term: termID, number: 1),
            days: ["2026-08-31", "2026-09-01", "2026-09-02", "2026-09-03", "2026-09-04", "2026-09-05", "2026-09-06"],
            courses: [
                CourseMeeting(id: "cw1", name: "电路原理", day: day, firstPeriod: 1, lastPeriod: 2, location: "南教 105", teacher: "张老师", weeks: "1"),
            ],
            fetchedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }
}
