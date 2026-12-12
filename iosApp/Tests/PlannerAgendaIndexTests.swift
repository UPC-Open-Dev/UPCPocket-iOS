import XCTest
@testable import UPCPocket

@MainActor
final class PlannerAgendaIndexTests: XCTestCase {
    func testDayIndexMergesSameDayItemsAndSpansInStartAndInputOrder() throws {
        let firstDay = "2026-12-10"
        let secondDay = "2026-12-11"
        let midnight = try XCTUnwrap(CampusClock.date(secondDay))
        let afternoon = midnight.addingTimeInterval(-8 * 3_600)
        let point = PlannerItem(title: "普通事项", scheduledAt: afternoon)
        let bounded = PlannerItem(
            title: "当天日程", scheduledAt: afternoon, scheduledEndAt: afternoon.addingTimeInterval(3_600)
        )
        let untilMidnight = PlannerItem(
            title: "午夜结束", scheduledAt: afternoon, scheduledEndAt: midnight
        )
        let overnight = PlannerItem(
            title: "跨日待办", scheduledAt: afternoon.addingTimeInterval(-3_600),
            todo: PlannerTodoDetails(dueAt: midnight), scheduledEndAt: midnight.addingTimeInterval(3_600)
        )
        let afterMidnight = PlannerItem(title: "次日事项", scheduledAt: midnight)
        let index = PlannerAgendaIndex(items: [untilMidnight, afterMidnight, point, overnight, bounded])

        XCTAssertEqual(index.items(on: firstDay), [overnight, untilMidnight, point, bounded])
        XCTAssertEqual(index.items(on: secondDay), [overnight, afterMidnight])
        XCTAssertEqual(index.overdue(before: secondDay), [untilMidnight, point, bounded])
        XCTAssertEqual(index.dueItems(on: secondDay), [overnight])
    }
}
