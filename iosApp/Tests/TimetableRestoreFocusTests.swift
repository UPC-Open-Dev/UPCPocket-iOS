import XCTest
@testable import UPCPocket

@MainActor
final class TimetableRestoreFocusTests: XCTestCase {
    private let term = TermID(year: "2026-2027", term: "1")
    private let requestedDay = "2026-09-08"

    func testInitialImportRestorationResolvesRequestedWeek() {
        let current = WeekSelection(term: term, number: 1)
        XCTAssertEqual(
            restoredWeek(pendingDay: requestedDay, focusedDay: requestedDay, current: current),
            WeekSelection(term: term, number: 2)
        )
    }

    func testRestorationIgnoresConsumedOrStaleRequests() {
        let current = WeekSelection(term: term, number: 1)
        XCTAssertNil(restoredWeek(pendingDay: nil, focusedDay: requestedDay, current: current))
        XCTAssertNil(restoredWeek(pendingDay: requestedDay, focusedDay: "2026-08-31", current: current))
        XCTAssertNil(restoredWeek(
            pendingDay: requestedDay, focusedDay: requestedDay, isViewingImportedTimetable: false, current: current
        ))
        let requestedWeek = WeekSelection(term: term, number: 2)
        XCTAssertNil(restoredWeek(pendingDay: requestedDay, focusedDay: requestedDay, current: requestedWeek))
    }

    private func restoredWeek(
        pendingDay: String?, focusedDay: String?, isViewingImportedTimetable: Bool = true, current: WeekSelection
    ) -> WeekSelection? {
        let info = SchoolIndex(
            terms: [SchoolTerm(id: term, label: "秋季学期", startDate: "2026-08-31", totalWeeks: 2)],
            currentTerm: term, reportedWeek: 1
        )
        return CampusRootView.restoredImportedWeek(
            pendingDay: pendingDay, focusedDay: focusedDay, isViewingImportedTimetable: isViewingImportedTimetable,
            index: info, current: current
        )
    }

    func testNewTodoSupersedesAccountJumpInEitherRestorationOrder() {
        let todo = CampusDeepLink.todo(.item(UUID()))
        for accountFirst in [true, false] {
            var pending = PendingWidgetLink.account(requestedDay)
            XCTAssertNil(pending.receive(todo, plannerReady: false))
            if accountFirst {
                XCTAssertNil(pending.takeAccountDay(viewingCampus: true, focusedDay: requestedDay))
            }
            XCTAssertEqual(pending.takeTodo(), todo)
            XCTAssertNil(pending.takeAccountDay(viewingCampus: true, focusedDay: requestedDay))
            XCTAssertNil(pending.takeTodo())
        }
    }

    func testNewTimetableSupersedesTodoInEitherRestorationOrder() {
        let link = CampusDeepLink.timetable(day: requestedDay)
        for plannerFirst in [true, false] {
            var pending = PendingWidgetLink.none
            XCTAssertNil(pending.receive(.todo(.list), plannerReady: false))
            XCTAssertEqual(pending.receive(link, plannerReady: false), link)
            XCTAssertNil(pending.takeTodo())
            pending = .account(requestedDay)
            if plannerFirst { XCTAssertNil(pending.takeTodo()) }
            XCTAssertEqual(pending.takeAccountDay(viewingCampus: true, focusedDay: requestedDay), requestedDay)
            XCTAssertNil(pending.takeTodo())
            XCTAssertNil(pending.takeAccountDay(viewingCampus: true, focusedDay: requestedDay))
        }
    }

    func testLeavingTimetableOrChangingSourceCancelsWeekButNotDeferredTodo() {
        var pending = PendingWidgetLink.imported(requestedDay)
        pending.clearWeek()
        guard case .none = pending else { return XCTFail("Import jump survived changing source") }
        pending = .account(requestedDay)
        pending.clearWeek()
        XCTAssertNil(pending.takeAccountDay(viewingCampus: true, focusedDay: requestedDay))
        pending = .account(requestedDay)
        XCTAssertNil(pending.takeAccountDay(viewingCampus: false, focusedDay: requestedDay))
        XCTAssertNil(pending.receive(.todo(.create), plannerReady: false))
        pending.clearWeek()
        XCTAssertEqual(pending.takeTodo(), .todo(.create))
    }

    func testCampusJumpChecksAuthorizationSessionAndFocusedDay() {
        let token = SchoolAccountAuthorizationToken()
        let session = UUID()
        let jump = PendingWidgetLink.campus(day: requestedDay, authorization: token, session: session)
        var pending = jump
        XCTAssertEqual(
            pending.takeCampusDay(viewingCampus: true, focusedDay: requestedDay, session: session), requestedDay
        )
        XCTAssertNil(pending.takeCampusDay(viewingCampus: true, focusedDay: requestedDay, session: session))
        pending = jump
        XCTAssertNil(pending.takeCampusDay(viewingCampus: true, focusedDay: requestedDay, session: UUID()))
        pending = jump
        XCTAssertNil(pending.takeCampusDay(viewingCampus: true, focusedDay: "2026-09-09", session: session))
        pending = jump
        token.invalidate()
        XCTAssertNil(pending.takeCampusDay(viewingCampus: true, focusedDay: requestedDay, session: session))
    }

    func testUnreadableAgendaStaysReadOnlyAfterLoading() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("agenda.json")
        let broken = Data("{".utf8)
        try broken.write(to: file)
        let planner = LocalPlanner(storageURL: file, backgroundFileStorage: true)
        XCTAssertFalse(planner.hasRestored)
        XCTAssertFalse(planner.canEdit)
        let ready = await planner.flushPendingWrites()
        XCTAssertFalse(ready)
        XCTAssertTrue(planner.hasRestored)
        XCTAssertEqual(planner.storageIssue, PlannerStorage.Issue.read.rawValue)
        XCTAssertFalse(planner.canEdit)
        XCTAssertNil(planner.saveItem(title: "新增", scheduledAt: nil))
        XCTAssertEqual(try Data(contentsOf: file), broken)
    }
}
