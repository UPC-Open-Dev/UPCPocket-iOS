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
}
