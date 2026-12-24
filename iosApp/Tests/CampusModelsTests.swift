import SwiftUI
import UIKit
import XCTest
@testable import UPCPocket

@MainActor
final class CampusModelsTests: XCTestCase {
    private let term = TermID(year: "2025-2026", term: "1")
    private var selection: WeekSelection { WeekSelection(term: term, number: 1) }
    private var index: SchoolIndex {
        SchoolIndex(terms: [SchoolTerm(id: term, label: "学期", startDate: "2025-09-01", totalWeeks: 20)], currentTerm: term, reportedWeek: 1)
    }
    private func week(_ number: Int = 1, courses: [CourseMeeting] = []) -> SchoolWeek {
        SchoolWeek(selection: WeekSelection(term: term, number: number), days: (1...7).map { String(format: "2025-09-%02d", $0 + (number - 1) * 7) }, courses: courses, fetchedAt: Date(timeIntervalSince1970: 0))
    }
    private func defaults() -> UserDefaults {
        let name = "UPCPocketTests.\(UUID().uuidString)"
        let result = UserDefaults(suiteName: name)!
        result.removePersistentDomain(forName: name)
        return result
    }
    private func instant(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    func testShanghaiDateAcrossUTCDateBoundaryAndTermWeeks() {
        XCTAssertEqual(CampusClock.day(instant("2025-08-31T16:00:00Z")), "2025-09-01")
        XCTAssertEqual(CampusClock.minuteOfDay(instant("2025-08-31T16:00:00Z")), 0)
        XCTAssertNil(CampusClock.date("2025-02-30"))
        XCTAssertEqual(index.suggestedWeek(on: "2025-09-08")?.number, 2)
        XCTAssertEqual(index.activeWeek(on: "2025-09-08")?.number, 2)
        XCTAssertNil(index.activeWeek(on: "2026-01-19"))
    }

    func testDisplayClockUpdatesAtShanghaiDayAndGreetingBoundaries() {
        let clock = CampusDisplayClock(now: instant("2026-12-10T15:59:59Z"))
        XCTAssertEqual(clock.day, "2026-12-10")
        XCTAssertEqual(clock.minute, 1439)
        XCTAssertEqual(clock.period, .night)

        clock.update(instant("2026-12-10T16:00:00Z"))
        XCTAssertEqual(clock.day, "2026-12-11")
        XCTAssertEqual(clock.minute, 0)
        XCTAssertEqual(clock.period, .night)

        clock.update(instant("2026-12-10T21:00:00Z"))
        XCTAssertEqual(clock.day, "2026-12-11")
        XCTAssertEqual(clock.minute, 300)
        XCTAssertEqual(clock.period, .morning)
    }

    func testCachedCalendarLabelsFollowCanonicalDateValidation() {
        for _ in 0..<2 {
            XCTAssertEqual(CampusClock.date("2024-02-29"), instant("2024-02-28T16:00:00Z"))
            XCTAssertEqual(CampusClock.weekday("2024-02-29"), "周四")
            XCTAssertEqual(CampusClock.longDate("2024-02-29"), "2月29日 星期四")

            for invalid in ["2025-02-29", "2024-2-29", "２０２４-02-29", "2024--02-29", "2024-02-29 "] {
                XCTAssertNil(CampusClock.date(invalid))
                XCTAssertEqual(CampusClock.weekday(invalid), "")
                XCTAssertEqual(CampusClock.longDate(invalid), invalid)
            }
        }
    }

    func testHomeNaturalWeekAndMergedOrder() {
        XCTAssertEqual(HomeDateWindow.days(containing: "2026-12-02"),
                       ["2026-11-30", "2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04", "2026-12-05", "2026-12-06"])
        XCTAssertEqual(HomeDateWindow.days(containing: "2026-12-07").first, "2026-12-07")
        let course = CourseMeeting(id: "a", name: "课程", day: "2026-12-02", firstPeriod: 1, lastPeriod: 1, location: nil, teacher: nil, weeks: "")
        let item = PlannerItem(title: "日程", scheduledAt: instant("2026-12-02T02:00:00Z"))
        let rows = HomeAgendaRow.sorted(courses: [course], items: [item], day: "2026-12-02",
                                        time: { _ in BellTime(startsAt: "09:00", endsAt: "09:50") })
        XCTAssertEqual(rows.map(\.id), ["course-a", "item-\(item.id)"])
        XCTAssertTrue(HomeDateWindow.days(containing: "bad").isEmpty)
    }

    func testWeekLayoutThresholdAndAccessibility() {
        XCTAssertFalse(WeekLayout.usesColumns(width: 279, accessibilitySize: false))
        XCTAssertTrue(WeekLayout.usesColumns(width: 280, accessibilitySize: false))
        XCTAssertTrue(WeekLayout.usesColumns(width: 560, accessibilitySize: false))
        XCTAssertFalse(WeekLayout.usesColumns(width: 1000, accessibilitySize: true))
    }

    func testWeekGridGroupsOnlyOverlappingPeriods() {
        func course(_ id: String, start: Int, end: Int) -> CourseMeeting {
            CourseMeeting(id: id, name: id, day: "2025-09-01", firstPeriod: start, lastPeriod: end,
                          location: nil, teacher: nil, weeks: "")
        }
        let scheduled = week(courses: [
            course("晚课", start: 11, end: 12),
            course("早课 A", start: 1, end: 2),
            course("早课 B", start: 2, end: 4),
            course("早课 C", start: 4, end: 6),
            course("相邻课", start: 7, end: 7)
        ])
        let blocks = scheduled.gridBlocks["2025-09-01"] ?? []
        XCTAssertEqual(scheduled.gridBlocks.count, 1)
        XCTAssertEqual(blocks.map(\.firstPeriod), [1, 7, 11])
        XCTAssertEqual(blocks.map(\.lastPeriod), [6, 7, 12])
        XCTAssertEqual(blocks.map { $0.courses.map(\.id) }, [["早课 A", "早课 B", "早课 C"], ["相邻课"], ["晚课"]])
    }

    func testWeekFiltersUnsupportedPeriodsFromExistingCache() {
        func course(_ id: String, start: Int, end: Int) -> CourseMeeting {
            CourseMeeting(id: id, name: id, day: "2025-09-01", firstPeriod: start, lastPeriod: end,
                          location: nil, teacher: nil, weeks: "")
        }
        let cachedWeek = week(courses: [
            course("第 12 节", start: 12, end: 12),
            course("第 13–14 节", start: 13, end: 14),
            course("跨出有效节次", start: 12, end: 13),
            course("无效范围", start: 5, end: 4)
        ])
        XCTAssertEqual(Array(WeekLayout.periods), Array(1...12))
        XCTAssertEqual(cachedWeek.days.count, 7)
        XCTAssertTrue(cachedWeek.hasCourses)
        XCTAssertEqual(cachedWeek.courses(on: "2025-09-01").map(\.id), ["第 12 节"])
        XCTAssertFalse(week(courses: [course("第 13 节", start: 13, end: 13)]).hasCourses)
    }

    func testCoursePaletteUsesStableNormalizedNames() {
        XCTAssertEqual(CoursePalette.index(for: "高等数学"), 5)
        XCTAssertEqual(CoursePalette.index(for: "  高等数学\n"), CoursePalette.index(for: "高等数学"))
        XCTAssertEqual(CoursePalette.index(for: "Café"), CoursePalette.index(for: "Cafe\u{0301}"))
    }

    func testActionableErrorMapping() {
        for issue in [PocketIssue.invalidInput, .authRequired, .loginInProgress, .superseded, .cacheMissing, .network, .timeout, .upstream, .invalidResponse, .responseTooLarge, .storage] {
            XCTAssertEqual(PocketIssue(sharedCode: issue.rawValue), issue)
            XCTAssertFalse(issue.title.isEmpty)
            XCTAssertFalse(issue.detail.isEmpty)
        }
        XCTAssertEqual(PocketIssue(sharedCode: "UNKNOWN"), .unexpected)
        XCTAssertEqual(PocketIssue(sharedCode: nil), .unexpected)
    }

    func testMidnightIsAcceptedOnlyAsExactEndTime() {
        let midnight = BellTime(startsAt: "23:30", endsAt: "24:00")
        XCTAssertEqual(midnight.startMinute, 1410)
        XCTAssertEqual(midnight.endMinute, 1440)
        XCTAssertNil(BellTime(startsAt: "24:00", endsAt: "24:00").startMinute)
        XCTAssertNil(BellTime(startsAt: "23:30", endsAt: "24:01").endMinute)
        XCTAssertNil(BellTime(startsAt: "23:30", endsAt: "24:0").endMinute)
        XCTAssertEqual(BellTime(startsAt: "00:00", endsAt: "23:59").endMinute, 1439)
    }

    func testRealBellScheduleDoesNotInventPeriods13And14() {
        let service = SchoolKitService()
        let expected = [
            ("08:00", "08:45"), ("08:50", "09:35"), ("09:55", "10:40"),
            ("10:45", "11:30"), ("11:35", "12:20"), ("14:00", "14:45"),
            ("14:50", "15:35"), ("15:55", "16:40"), ("16:45", "17:30"),
            ("19:00", "19:45"), ("19:50", "20:35"), ("20:40", "21:25")
        ]
        for (offset, pair) in expected.enumerated() {
            let time = service.time(for: offset + 1)
            XCTAssertEqual(time?.startsAt, pair.0)
            XCTAssertEqual(time?.endsAt, pair.1)
        }
        XCTAssertNil(service.time(for: 13))
        XCTAssertNil(service.time(for: 14))
        XCTAssertNil(service.time(for: 0))
    }

    func testNextCourseUsesTodayAndSkipsUnknownTimes() {
        let courses = [
            CourseMeeting(id: "early", name: "早", day: "2025-09-01", firstPeriod: 1, lastPeriod: 1, location: nil, teacher: nil, weeks: ""),
            CourseMeeting(id: "next", name: "下节", day: "2025-09-01", firstPeriod: 3, lastPeriod: 3, location: nil, teacher: nil, weeks: ""),
            CourseMeeting(id: "unknown", name: "未知", day: "2025-09-01", firstPeriod: 5, lastPeriod: 5, location: nil, teacher: nil, weeks: ""),
            CourseMeeting(id: "tomorrow", name: "明天", day: "2025-09-02", firstPeriod: 1, lastPeriod: 1, location: nil, teacher: nil, weeks: "")
        ]
        let time: (CourseMeeting) -> BellTime? = { course in
            switch course.firstPeriod {
            case 1: BellTime(startsAt: "08:00", endsAt: "08:45")
            case 3: BellTime(startsAt: "10:00", endsAt: "10:45")
            default: nil
            }
        }
        XCTAssertEqual(week(courses: courses).nextCourse(at: instant("2025-09-01T01:00:00Z"), time: time)?.id, "next")
        XCTAssertNil(week(courses: courses).nextCourse(at: instant("2025-09-01T04:00:00Z"), time: time))
    }

    func testCacheMissingAndEmptyWeekAreDistinctAndHistoryDoesNotReplaceToday() async {
        let service = FakeTimetable(index: index, today: week(), selected: week())
        let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()
        XCTAssertEqual(model.today.value?.days.count, 7)
        XCTAssertEqual(model.today.value?.courses.count, 0)
        service.selected = .failure(.cacheMissing)
        await model.select(WeekSelection(term: term, number: 2))
        if case .failed(.cacheMissing) = model.week {} else { XCTFail("Expected missing historical cache") }
        XCTAssertEqual(model.today.value?.selection.number, 1)
    }

    func testReturningHomeReusesResolvedWeekUntilRefreshOrCacheReload() async {
        let service = FakeTimetable(index: index, today: week(), selected: week())
        let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()
        let day = "2025-09-01"
        await model.loadHome(on: day)

        service.today = .failure(.storage)
        await model.loadHome(on: day)
        XCTAssertNotNil(model.home.value)

        await model.refreshHome(on: day)
        if case .failed(.storage) = model.home {} else { XCTFail("Explicit refresh must reread the cache") }

        service.today = .success(week())
        await model.loadHome(on: day)
        await model.reloadCache()
        service.today = .failure(.cacheMissing)
        await model.loadHome(on: day)
        if case .failed(.cacheMissing) = model.home {} else { XCTFail("Cache reload must invalidate the home snapshot") }
    }

    func testReturningHomeSkipsSettledCacheMissingButRetriesTransientStorageFailure() async {
        let service = FakeTimetable(index: index, today: week(), selected: week())
        let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()

        let day = "2025-09-02"
        service.today = .failure(.cacheMissing)
        await model.loadHome(on: day)
        if case .failed(.cacheMissing) = model.home {} else { XCTFail("Expected missing week failure") }

        service.today = .success(week())
        await model.loadHome(on: day)
        if case .failed(.cacheMissing) = model.home {} else { XCTFail("Settled cacheMissing must skip automatic reread") }

        await model.refreshHome(on: day)
        XCTAssertNotNil(model.home.value)

        service.today = .failure(.storage)
        await model.refreshHome(on: day)
        if case .failed(.storage) = model.home {} else { XCTFail("Expected transient storage failure") }

        service.today = .success(week())
        await model.loadHome(on: day)
        XCTAssertNotNil(model.home.value, "Transient storage failure must retry on next loadHome")
    }

    func testHomeReadDiscardsLateDateAndSignOutResults() async {
        let service = FakeTimetable(index: index, today: week(), selected: week())
        let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.nextTodayRead = {
            entered.continuation.finish()
            for await _ in release.stream {}
            return .success(self.week())
        }
        let old = Task { await model.refreshHome(on: "2025-09-01") }
        for await _ in entered.stream {}
        service.today = .success(week(2))
        await model.loadHome(on: "2025-09-08")
        release.continuation.finish()
        await old.value
        XCTAssertEqual(model.homeDay, "2025-09-08")
        XCTAssertEqual(model.home.value?.selection.number, 2)
        XCTAssertEqual(model.today.value?.selection.number, 1)
        XCTAssertEqual(model.selection, selection)
        XCTAssertEqual(service.loginCount, 0)
        XCTAssertEqual(service.syncCount, 0)

        let entered2 = AsyncStream<Void>.makeStream()
        let release2 = AsyncStream<Void>.makeStream()
        service.nextTodayRead = {
            entered2.continuation.finish()
            for await _ in release2.stream {}
            return .success(self.week())
        }
        let pending = Task { await model.loadHome(on: "2025-09-01") }
        for await _ in entered2.stream {}
        await model.signOut()
        release2.continuation.finish()
        await pending.value
        XCTAssertNil(model.home.value)
        XCTAssertNil(model.homeDay)
    }

    func testHomeRefreshRecoversIndexWithoutChangingSelectedWeek() async {
        let service = FakeTimetable(index: index, today: week(), selected: week())
        service.indexResult = .failure(.storage)
        let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()
        service.indexResult = .success(index)
        await model.refreshHome(on: "2025-09-01")
        XCTAssertEqual(model.home.value?.selection.number, 1)
        XCTAssertNil(model.selection)
        XCTAssertEqual(service.loginCount, 0)
        XCTAssertEqual(service.syncCount, 0)
    }

    func testHomeIndexRefreshDiscardsOlderFailureAfterNewerSuccess() async {
        let service = FakeTimetable(index: index, today: week(), selected: week())
        service.indexResult = .failure(.storage)
        let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.nextIndexRead = {
            entered.continuation.finish()
            for await _ in release.stream {}
            return .failure(.storage)
        }
        let old = Task { await model.refreshHome(on: "2025-09-01") }
        for await _ in entered.stream {}
        service.indexResult = .success(index)
        await model.refreshHome(on: "2025-09-08")
        release.continuation.finish()
        await old.value
        XCTAssertNotNil(model.index.value)
        XCTAssertEqual(model.homeDay, "2025-09-08")
        XCTAssertNotNil(model.home.value)
        XCTAssertEqual(service.loginCount, 0)
        XCTAssertEqual(service.syncCount, 0)
    }

    func testHomeIndexRefreshContinuesWithLatestDay() async {
        let service = FakeTimetable(index: index, today: week(), selected: week())
        service.indexResult = .failure(.storage)
        let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.nextIndexRead = {
            entered.continuation.finish()
            for await _ in release.stream {}
            return .success(self.index)
        }
        let pending = Task { await model.refreshHome(on: "2025-09-01") }
        for await _ in entered.stream {}
        await model.loadHome(on: "2025-09-08")
        service.today = .success(week(2))
        release.continuation.finish()
        await pending.value
        XCTAssertEqual(model.homeDay, "2025-09-08")
        XCTAssertEqual(model.home.value?.selection.number, 2)
        XCTAssertEqual(service.loginCount, 0)
        XCTAssertEqual(service.syncCount, 0)
    }

    func testHomeCleanupFailureIsNotLoadingAndAgendaKeepsItsDate() async {
        let service = FakeTimetable(index: index, today: week(), selected: week())
        let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()
        await model.loadHome(on: "2025-09-01")
        service.signOutResult = .failure(.storage)
        await model.signOut()
        await model.loadHome(on: "2025-09-02")
        XCTAssertEqual(model.session, .cleanupRequired)
        if case .failed(.storage) = model.home {} else { XCTFail("Cleanup failure must not appear as loading") }
        XCTAssertNil(model.home.value)
        let selected = HomeAgendaDay(day: "2025-09-02")
        let summary = HomeAgendaDay(day: "2025-09-01")
        XCTAssertEqual(selected.day, "2025-09-02")
        XCTAssertEqual(summary.day, "2025-09-01")
        let item = PlannerItem(title: "日程", scheduledAt: instant("2025-09-02T02:00:00Z"))
        let editor = PlannerEditorState(item: item, day: selected.day)
        XCTAssertEqual(editor.item?.id, item.id)
        XCTAssertEqual(editor.day, selected.day)
    }

    func testPlannerEditorStateTracksHasTitleAcrossEdits() {
        let editor = PlannerEditorState(day: "2025-09-02")
        XCTAssertFalse(editor.hasTitle)

        editor.title = "   \n"
        XCTAssertFalse(editor.hasTitle)

        editor.title = "a"
        XCTAssertTrue(editor.hasTitle)

        editor.title = "测"
        XCTAssertTrue(editor.hasTitle)

        editor.title = "测试日程"
        XCTAssertTrue(editor.hasTitle)

        editor.title = ""
        XCTAssertFalse(editor.hasTitle)

        let existing = PlannerItem(title: "日程", scheduledAt: instant("2025-09-02T02:00:00Z"))
        let existingEditor = PlannerEditorState(item: existing, day: "2025-09-02")
        XCTAssertTrue(existingEditor.hasTitle)
        existingEditor.title = "  "
        XCTAssertFalse(existingEditor.hasTitle)
    }

    func testExplicitLoginCancelAndLoginThenSyncAndSignOut() async {
        let service = FakeTimetable(index: index, today: week(), selected: week())
        let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()
        XCTAssertEqual(service.loginCount, 0)
        await model.synchronize()
        XCTAssertEqual(model.session, .awaiting)
        XCTAssertEqual(service.syncCount, 0)
        await model.cancelLogin()
        XCTAssertEqual(service.cancelCount, 1)
        XCTAssertEqual(model.session, .signedOut)
        await model.synchronize()
        let login = try! XCTUnwrap(model.login)
        await model.completeLogin(id: login.id, landing: "https://example.test/landing", cookies: [])
        XCTAssertEqual(model.session, .signedIn)
        XCTAssertEqual(service.syncCount, 1)
        await model.signOut()
        XCTAssertEqual(service.signOutCount, 1)
        XCTAssertNil(model.selection)
        XCTAssertNil(model.today.value)
        if case .failed(.cacheMissing) = model.week {} else { XCTFail("Expected cleared cache") }
    }

    func testSavedCredentialSyncAndInteractiveFallback() async throws {
        let vault = SyntheticTimetableVault()
        vault.record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: "fixture", password: "fixture"), version: "v1"
        )
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let service = FakeTimetable(index: index, today: week(), selected: week())
        service.savedResult = .success(index)
        let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()
        XCTAssertEqual(service.savedCount, 0)
        await model.synchronize(account: account)
        XCTAssertEqual(service.savedCount, 1)
        XCTAssertEqual(service.syncCount, 1)
        XCTAssertEqual(model.session, .signedIn)
        await model.synchronize(account: account)
        XCTAssertEqual(service.savedCount, 1)
        XCTAssertEqual(service.syncCount, 2)

        let fallback = FakeTimetable(index: index, today: week(), selected: week())
        fallback.savedResult = .failure(.authRequired)
        let interactive = TimetableModel(service: fallback, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await interactive.restore()
        await interactive.synchronize(account: account)
        XCTAssertEqual(interactive.session, .awaiting)
        XCTAssertEqual(fallback.loginCount, 1)
        XCTAssertEqual(fallback.cancelCount, 0)
        let attempt = try XCTUnwrap(interactive.login)
        await interactive.completeLogin(id: attempt.id, landing: "https://example.test/landing", cookies: [])
        XCTAssertEqual(interactive.session, .signedIn)
        XCTAssertEqual(fallback.syncCount, 1)
    }

    func testMissingOrUnreadableCredentialUsesWebAndNetworkFailureKeepsCache() async {
        let vault = SyntheticTimetableVault()
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let service = FakeTimetable(index: index, today: week(), selected: week())
        service.savedResult = .success(index)
        let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()
        await model.synchronize(account: account)
        XCTAssertEqual(model.session, .awaiting)
        XCTAssertEqual(service.savedCount, 0)
        await model.cancelLogin()
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "fixture", password: "fixture"), version: "v1")
        account.restore()
        vault.failRead = true
        await model.synchronize(account: account)
        XCTAssertEqual(model.session, .awaiting)
        XCTAssertEqual(service.savedCount, 0)
        await model.cancelLogin()
        vault.failRead = false
        account.restore()
        service.savedResult = .failure(.network)
        await model.synchronize(account: account)
        XCTAssertEqual(model.session, .signedOut)
        XCTAssertEqual(model.notice, .network)
        XCTAssertNotNil(model.week.value)
        await model.beginLogin(thenSync: true)
        XCTAssertEqual(model.session, .awaiting)
        await model.cancelLogin()
        service.savedResult = .success(index)
        service.syncResult = .failure(.network)
        await model.synchronize(account: account)
        XCTAssertNil(model.week.value, "新授权后不得显示旧账号同周课程")
        if case .failed(.network) = model.week {} else { XCTFail("应显示新会话的同步失败") }
    }

    func testNewAuthorizationWithdrawsOldIdentityEvenForSameWeek() async throws {
        let oldCourse = CourseMeeting(id: "old", name: "旧账号合成课程", day: "2025-09-01",
                                      firstPeriod: 1, lastPeriod: 2, location: nil, teacher: nil, weeks: "")
        let oldWeek = week(courses: [oldCourse])
        let vault = SyntheticTimetableVault()
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "new", password: "fixture"), version: "v2")
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        for saved in [false, true] {
            let service = FakeTimetable(index: index, today: oldWeek, selected: oldWeek)
            service.syncResult = .failure(.network)
            if saved { service.savedResult = .success(index) }
            let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
            await model.restore()
            await model.loadHome(on: "2025-09-01")
            XCTAssertEqual(model.week.value?.courses.first?.id, "old")
            XCTAssertEqual(model.today.value?.courses.first?.id, "old")
            XCTAssertEqual(model.home.value?.courses.first?.id, "old")
            if saved {
                await model.synchronize(account: account)
            } else {
                await model.beginLogin(thenSync: true)
                let attempt = try XCTUnwrap(model.login)
                await model.completeLogin(id: attempt.id, landing: "https://example.test/landing", cookies: [])
            }
            XCTAssertNil(model.week.value)
            XCTAssertNil(model.today.value)
            XCTAssertNil(model.home.value)
            if case .failed(.network) = model.week {} else { XCTFail("新会话周同步失败应可见") }
        }
    }

    func testInvalidatedFallbackTokenDoesNotSendManualCompletion() async throws {
        let vault = SyntheticTimetableVault()
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "fixture", password: "fixture"), version: "v1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let service = FakeTimetable(index: index, today: week(), selected: week())
        service.savedResult = .failure(.authRequired)
        let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()
        await model.synchronize(account: account)
        let attempt = try XCTUnwrap(model.login)
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "other", password: "fixture"), version: "v2")
        account.restore()
        await model.completeLogin(id: attempt.id, landing: "https://example.test/landing", cookies: [])
        XCTAssertEqual(service.webCompleteCount, 0)
        XCTAssertEqual(service.syncCount, 0)
        XCTAssertNil(model.login)
        XCTAssertEqual(model.session, .signedOut)
    }

    func testSavedAuthenticationSingleFlightAndInvalidatedToken() async throws {
        let vault = SyntheticTimetableVault()
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "fixture", password: "fixture"), version: "v1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let service = FakeTimetable(index: index, today: week(), selected: week())
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.onSaved = { authorized in
            entered.continuation.finish()
            for await _ in release.stream {}
            return authorized() ? .success(self.index) : .failure(.superseded)
        }
        let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()
        let pending = Task { await model.synchronize(account: account) }
        for await _ in entered.stream {}
        await model.synchronize(account: account)
        XCTAssertEqual(service.savedCount, 1)
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "other", password: "fixture"), version: "v2")
        account.restore()
        release.continuation.finish()
        await pending.value
        XCTAssertEqual(model.session, .signedOut)
        XCTAssertEqual(service.syncCount, 0)
        XCTAssertNil(model.login)
        XCTAssertNotNil(model.week.value)
    }

    func testDirectWebAuthorizationAndJumpDuringVerification() async throws {
        let vault = SyntheticTimetableVault()
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let service = FakeTimetable(index: index, today: week(), selected: week())
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.onWeb = { token in
            entered.continuation.finish()
            for await _ in release.stream {}
            return token.performIfValid {} ? .success(self.index) : .failure(.superseded)
        }
        let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        await model.restore()
        await model.beginLogin(thenSync: true, account: account, useSavedCredentials: false)
        let attempt = try XCTUnwrap(model.login)
        let pending = Task { await model.completeLogin(id: attempt.id, landing: "https://example.test/landing", cookies: []) }
        for await _ in entered.stream {}
        model.setLoginJump(day: "2025-09-08", token: try XCTUnwrap(account.authorizationToken()))
        release.continuation.finish()
        await pending.value
        XCTAssertEqual(service.lastSynced?.number, 2)
        XCTAssertEqual(model.selection?.number, 2)

        await model.signOut()
        await model.beginLogin(account: account, useSavedCredentials: false)
        let next = try XCTUnwrap(model.login)
        let entered2 = AsyncStream<Void>.makeStream()
        let release2 = AsyncStream<Void>.makeStream()
        service.onWeb = { token in
            entered2.continuation.finish()
            for await _ in release2.stream {}
            return token.performIfValid {} ? .success(self.index) : .failure(.superseded)
        }
        let stale = Task { await model.completeLogin(id: next.id, landing: "https://example.test/landing", cookies: []) }
        for await _ in entered2.stream {}
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "other", password: "fixture"), version: "v2")
        account.restore()
        release2.continuation.finish()
        await stale.value
        XCTAssertEqual(model.session, .signedOut)
        XCTAssertEqual(service.syncCount, 1)
    }

    func testCancellingLoginDuringCacheRestoreStillSelectsAWeek() async {
        let cached = week()
        let service = FakeTimetable(index: index, today: cached, selected: cached)
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.nextTodayRead = {
            entered.continuation.finish()
            for await _ in release.stream {}
            return .success(cached)
        }
        let model = TimetableModel(service: service, defaults: defaults(), now: { self.instant("2025-09-01T01:00:00Z") })
        let restoring = Task { await model.restore() }
        for await _ in entered.stream {}

        await model.beginLogin()
        XCTAssertEqual(model.session, .awaiting)
        await model.cancelLogin()
        release.continuation.finish()
        await restoring.value

        XCTAssertEqual(model.selection, selection)
        XCTAssertEqual(model.week.value?.days.count, 7)
    }

    func testClassroomFiltersAndLateResultDiscarded() async {
        let service = FakeClassrooms()
        let model = ClassroomModel(service: service, defaults: defaults(), now: instant("2025-09-01T01:00:00Z"))
        let task = Task { await model.query() }
        await service.waitForRequest()
        XCTAssertEqual(service.requests.first?.campus, .tangdaowan)
        model.selectCampus(.guzhenkou)
        model.togglePeriod(1)
        service.finish(ClassroomAvailability(buildings: ["全部", "旧楼"], rooms: []))
        await task.value
        XCTAssertEqual(model.filters.campus, .guzhenkou)
        XCTAssertFalse(model.filters.periods.contains(1))
        XCTAssertEqual(model.buildings, ["全部"])
        if case .idle = model.availability {} else { XCTFail("Stale response must be discarded") }
        for period in 2...5 { model.togglePeriod(period) }
        await model.query()
        XCTAssertEqual(service.requests.count, 1, "Empty period filter must not query")
    }

    func testCancelledClassroomQueryClearsLoadingAndDiscardsResponse() async {
        let service = FakeClassrooms()
        let model = ClassroomModel(service: service, defaults: defaults(), now: instant("2025-09-01T01:00:00Z"))
        let task = Task { await model.query() }
        await service.waitForRequest()
        XCTAssertTrue(model.isLoading)

        task.cancel()
        service.finish(ClassroomAvailability(buildings: ["全部", "旧楼"], rooms: []))
        await task.value

        XCTAssertFalse(model.isLoading)
        XCTAssertEqual(model.buildings, ["全部"])
        XCTAssertNil(model.lastError)
        if case .idle = model.availability {} else { XCTFail("Cancellation must clear the loading state") }
    }

    func testIcpFilingFooterTextAndLookupURL() {
        XCTAssertEqual(IcpFilingFooter.filingNumber, "蜀ICP备2026078494号-2A")
        XCTAssertEqual(IcpFilingFooter.lookupURL.absoluteString, "https://beian.miit.gov.cn/")
        XCTAssertEqual(IcpFilingFooter(showLabel: false).displayText, "蜀ICP备2026078494号-2A")
        XCTAssertEqual(IcpFilingFooter(showLabel: true).displayText, "ICP 备案号：蜀ICP备2026078494号-2A")
    }

    private struct SlotFrameKey: PreferenceKey {
        static let defaultValue: [ClosedRange<Int>: CGRect] = [:]
        static func reduce(value: inout [ClosedRange<Int>: CGRect], nextValue: () -> [ClosedRange<Int>: CGRect]) {
            value.merge(nextValue(), uniquingKeysWith: { $1 })
        }
    }

    func testTimetableGridMixedDurationCoursesDoNotOverlap() throws {
        let ranges = [1...2, 8...9, 10...12]
        var captured: [ClosedRange<Int>: CGRect] = [:]
        let content = TimetableColumnLayout(
            columnWidth: 100,
            gridHeight: 12 * 56,
            rowHeight: 56,
            horizontalInset: 2
        ) {
            ForEach(ranges, id: \.self) { range in
                Color.clear
                    .frame(height: CGFloat(range.count) * 56 - 4)
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(key: SlotFrameKey.self, value: [range: proxy.frame(in: .named("col"))])
                        }
                    }
                    .layoutValue(key: TimetablePeriodRangeKey.self, value: range)
            }
        }
        .coordinateSpace(name: "col")
        .onPreferenceChange(SlotFrameKey.self) { captured = $0 }

        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = windowScene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let host = UIHostingController(rootView: VStack(alignment: .leading, spacing: 0) { content; Spacer(minLength: 0) })
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))

        let f1 = try XCTUnwrap(captured[1...2], "Missing 1...2 frame in \(captured)")
        let f2 = try XCTUnwrap(captured[8...9], "Missing 8...9 frame in \(captured)")
        let f3 = try XCTUnwrap(captured[10...12], "Missing 10...12 frame in \(captured)")

        XCTAssertEqual(f1.minY, 2, accuracy: 0.5)
        XCTAssertEqual(f1.height, 2 * 56 - 4, accuracy: 0.5)
        XCTAssertEqual(f2.minY, 7 * 56 + 2, accuracy: 0.5)
        XCTAssertEqual(f2.height, 2 * 56 - 4, accuracy: 0.5)
        XCTAssertEqual(f3.minY, 9 * 56 + 2, accuracy: 0.5)
        XCTAssertEqual(f3.height, 3 * 56 - 4, accuracy: 0.5)
        XCTAssertLessThan(f1.maxY, f2.minY)
        XCTAssertEqual(f3.minY - f2.maxY, 4, accuracy: 0.5)
    }

    func testSynchronizeSemesterSyncsAllWeeksCancelsAndStopsOnFailure() async throws {
        let semesterIndex = SchoolIndex(
            terms: [SchoolTerm(id: term, label: "2025-2026 秋季", startDate: "2025-09-01", totalWeeks: 4)],
            currentTerm: term,
            reportedWeek: 1
        )
        let vault = SyntheticTimetableVault()
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "u1", password: "p1"), version: "v1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()

        let service = FakeTimetable(index: semesterIndex, today: week(1), selected: week(3))
        service.savedResult = .success(semesterIndex)
        service.onSyncWeek = { sel in
            .success(self.week(sel.number))
        }
        let model = TimetableModel(
            service: service,
            defaults: defaults(),
            now: { self.instant("2025-09-15T01:00:00Z") },
            semesterSyncDelay: {}
        )
        await model.restore()
        await model.select(WeekSelection(term: term, number: 3))
        let revisionBefore = model.cacheRevision

        await model.synchronizeSemester(account: account)
        XCTAssertEqual(service.savedCount, 1)
        XCTAssertEqual(service.syncedWeeks.map(\.number), [3, 1, 2, 4])
        XCTAssertEqual(model.cacheRevision, revisionBefore + 3)
        XCTAssertEqual(model.week.value?.selection.number, 3)
        XCTAssertFalse(model.isSyncing)
        XCTAssertFalse(model.isSyncingSemester)
        XCTAssertEqual(model.semesterSyncSummary, TimetableModel.SemesterSyncSummary(
            termLabel: "2025-2026 秋季",
            syncedWeeks: 4,
            totalWeeks: 4,
            cancelled: false,
            failure: nil
        ))

        let revisionSignedIn = model.cacheRevision
        service.syncedWeeks.removeAll()
        await model.synchronizeSemester(account: account)
        XCTAssertEqual(service.syncedWeeks.map(\.number), [3, 1, 2, 4])
        XCTAssertEqual(model.cacheRevision, revisionSignedIn + 1)

        service.syncedWeeks.removeAll()
        service.onSyncWeek = { sel in
            model.cancelSemesterSync()
            return .success(self.week(sel.number))
        }
        await model.synchronizeSemester(account: account)
        XCTAssertEqual(service.syncedWeeks.map(\.number), [3])
        XCTAssertEqual(model.semesterSyncSummary?.cancelled, true)
        XCTAssertEqual(model.semesterSyncSummary?.syncedWeeks, 1)
        XCTAssertFalse(model.isSyncing)

        service.syncedWeeks.removeAll()
        service.onSyncWeek = { sel in
            sel.number == 3 ? .success(self.week(3)) : .failure(.authRequired)
        }
        await model.synchronizeSemester(account: account)
        XCTAssertEqual(service.syncedWeeks.map(\.number), [3, 1])
        XCTAssertEqual(model.session, .signedOut)
        XCTAssertEqual(model.semesterSyncSummary?.failure, .authRequired)
        XCTAssertEqual(model.semesterSyncSummary?.syncedWeeks, 1)

        let service2 = FakeTimetable(index: semesterIndex, today: week(1), selected: week(1))
        service2.savedResult = .success(semesterIndex)
        let model2 = TimetableModel(
            service: service2,
            defaults: defaults(),
            now: { self.instant("2025-09-01T01:00:00Z") },
            semesterSyncDelay: {}
        )
        await model2.restore()
        service2.onSyncWeek = { sel in
            vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "u2", password: "p2"), version: "v2")
            account.restore()
            return .success(self.week(sel.number))
        }
        await model2.synchronizeSemester(account: account)
        XCTAssertEqual(service2.syncedWeeks.map(\.number), [1])
        XCTAssertEqual(model2.session, .signedOut)
        XCTAssertFalse(model2.isSyncing)
    }

    func testPocketUniformGridMathColumnsAndRowHeights() {
        XCTAssertEqual(PocketUniformGridMath.columns(width: 720, spacing: 9, mode: .adaptive(minimum: 152)), 4)
        XCTAssertEqual(PocketUniformGridMath.columns(width: 335, spacing: 9, mode: .adaptive(minimum: 152)), 2)
        XCTAssertEqual(PocketUniformGridMath.columns(width: 335, spacing: 9, mode: .adaptive(minimum: 210)), 1)
        XCTAssertEqual(PocketUniformGridMath.columns(width: 720, spacing: 10, mode: .fixed(2)), 2)
        XCTAssertEqual(PocketUniformGridMath.rowHeights([64, 80, 64, 96, 68], columns: 4), [96, 68])
        XCTAssertEqual(PocketUniformGridMath.rowHeights([64, 96], columns: 2, minimumRowHeight: 100), [100])
    }
}

@MainActor
private final class FakeTimetable: TimetableService {
    let info: SchoolIndex
    var indexResult: Result<SchoolIndex, PocketIssue>
    var nextIndexRead: (() async -> Result<SchoolIndex, PocketIssue>)?
    var today: Result<SchoolWeek, PocketIssue>
    var nextTodayRead: (() async -> Result<SchoolWeek, PocketIssue>)?
    var selected: Result<SchoolWeek, PocketIssue>
    var loginCount = 0
    var savedCount = 0
    var webCompleteCount = 0
    var savedResult: Result<SchoolIndex, PocketIssue>?
    var onSaved: ((@escaping @Sendable () -> Bool) async -> Result<SchoolIndex, PocketIssue>)?
    var onWeb: ((SchoolAccountAuthorizationToken) async -> Result<SchoolIndex, PocketIssue>)?
    var cancelCount = 0
    var syncCount = 0
    var syncedWeeks: [WeekSelection] = []
    var lastSynced: WeekSelection?
    var syncResult: Result<SchoolWeek, PocketIssue>?
    var onSyncWeek: ((WeekSelection) async -> Result<SchoolWeek, PocketIssue>)?
    var signOutCount = 0
    var signOutResult: Result<Void, PocketIssue> = .success(())
    init(index: SchoolIndex, today: SchoolWeek, selected: SchoolWeek) {
        info = index; indexResult = .success(index); self.today = .success(today); self.selected = .success(selected)
    }
    func cachedIndex() async -> Result<SchoolIndex, PocketIssue> {
        if let read = nextIndexRead { nextIndexRead = nil; return await read() }
        return indexResult
    }
    func cachedWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> { selected }
    func cachedWeek(on day: String) async -> Result<SchoolWeek, PocketIssue> {
        if let read = nextTodayRead {
            nextTodayRead = nil
            return await read()
        }
        return today
    }
    func syncWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> {
        syncCount += 1
        syncedWeeks.append(selection)
        lastSynced = selection
        if let onSyncWeek { return await onSyncWeek(selection) }
        return syncResult ?? today
    }
    func beginLogin() async -> Result<SchoolLogin, PocketIssue> {
        loginCount += 1
        var attempt = SchoolLogin(url: URL(string: "https://example.test")!, allowsNavigation: { _ in true }, isLandingPage: { $0 == "https://example.test/landing" }, complete: { _, _ in self.webCompleteCount += 1; return .success(self.info) }, cancel: { self.cancelCount += 1 })
        attempt.completeAuthorized = { _, _, token in
            self.webCompleteCount += 1
            if let onWeb = self.onWeb { return await onWeb(token) }
            return token.performIfValid {} ? .success(self.info) : .failure(.superseded)
        }
        if savedResult != nil || onSaved != nil {
            attempt.completeSaved = { _, token in
                self.savedCount += 1
                if let onSaved = self.onSaved { return await onSaved { token.isValid() } }
                return self.savedResult ?? .failure(.unexpected)
            }
        }
        return .success(attempt)
    }
    func signOut() async -> Result<Void, PocketIssue> { signOutCount += 1; return signOutResult }
    func time(for period: Int) -> BellTime? { nil }
}

@MainActor
private final class FakeClassrooms: ClassroomService {
    var requests: [ClassroomFilters] = []
    private var pending: CheckedContinuation<Result<ClassroomAvailability, PocketIssue>, Never>?
    private var started: CheckedContinuation<Void, Never>?
    func query(_ filters: ClassroomFilters) async -> Result<ClassroomAvailability, PocketIssue> {
        requests.append(filters)
        return await withCheckedContinuation { continuation in
            pending = continuation
            started?.resume()
            started = nil
        }
    }
    func waitForRequest() async {
        if !requests.isEmpty { return }
        await withCheckedContinuation { started = $0 }
    }
    func finish(_ result: ClassroomAvailability) { pending?.resume(returning: .success(result)); pending = nil }
}

@MainActor private final class SyntheticTimetableVault: SchoolAccountVault {
    var record: SchoolAccountRecord?
    var failRead = false
    func read() throws -> SchoolAccountRecord? {
        if failRead { throw SchoolAccountError.unavailable }
        return record
    }
    func write(_ record: SchoolAccountRecord) throws { self.record = record }
    func delete() throws { record = nil }
}
