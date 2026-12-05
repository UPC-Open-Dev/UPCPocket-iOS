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

    func testHomeNaturalWeekAndMergedOrder() {
        XCTAssertEqual(HomeDateWindow.days(containing: "2026-12-02"),
                       ["2026-11-30", "2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04", "2026-12-05", "2026-12-06"])
        XCTAssertEqual(HomeDateWindow.days(containing: "2026-12-07").first, "2026-12-07")
        let course = CourseMeeting(id: "a", name: "课程", day: "2026-12-02", firstPeriod: 1, lastPeriod: 1, location: nil, teacher: nil, weeks: "")
        let item = PlannerItem(title: "日程", scheduledAt: instant("2026-12-02T02:00:00Z"))
        let rows = HomeAgendaRow.sorted(courses: [course], items: [item], time: { _ in BellTime(startsAt: "09:00", endsAt: "09:50") })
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
        let blocks = TimetableGridBlock.make(for: [
            course("晚课", start: 11, end: 12),
            course("早课 A", start: 1, end: 2),
            course("早课 B", start: 2, end: 4),
            course("早课 C", start: 4, end: 6),
            course("相邻课", start: 7, end: 7)
        ])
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
        XCTAssertEqual(CoursePalette.index(for: "高等数学"), 7)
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
    var cancelCount = 0
    var syncCount = 0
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
    func syncWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> { syncCount += 1; return today }
    func beginLogin() async -> Result<SchoolLogin, PocketIssue> {
        loginCount += 1
        return .success(SchoolLogin(url: URL(string: "https://example.test")!, allowsNavigation: { _ in true }, isLandingPage: { $0 == "https://example.test/landing" }, complete: { _, _ in .success(self.info) }, cancel: { self.cancelCount += 1 }))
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
