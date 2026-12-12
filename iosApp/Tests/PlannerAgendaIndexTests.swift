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

    func testCompletedTodoStaysInAgendaButIsNeitherOverdueNorDue() throws {
        let date = try XCTUnwrap(CampusClock.date("2026-12-10"))
        let done = PlannerItem(
            title: "已交作业", isCompleted: true, scheduledAt: date, todo: PlannerTodoDetails(dueAt: date),
            scheduledEndAt: date.addingTimeInterval(3_600)
        )
        let index = PlannerAgendaIndex(items: [done])
        XCTAssertEqual(index.items(on: "2026-12-10"), [done])
        XCTAssertTrue(index.dueItems(on: "2026-12-10").isEmpty)
        XCTAssertTrue(index.overdue(before: "2026-12-11").isEmpty)
    }

    func testDailyIndexMatchesFullScanAcrossYearBoundary() throws {
        let origin = try XCTUnwrap(CampusClock.date("2026-12-28"))
        let calendar = CampusClock.calendar
        var items: [PlannerItem] = []
        for i in 0..<48 {
            let hour = (i * 3 % 7) * 24 + [0, 8, 13, 22][i % 4]
            let start = origin.addingTimeInterval(TimeInterval(hour * 3_600))
            let duration = [0, 1, 2, 5, 24, 48][i % 6]
            let end = start.addingTimeInterval(TimeInterval(duration * 3_600))
            let scheduled = !i.isMultiple(of: 11)
            items.append(PlannerItem(
                title: "事项 \(i)", isCompleted: i.isMultiple(of: 5), scheduledAt: scheduled ? start : nil,
                todo: PlannerTodoDetails(dueAt: end), scheduledEndAt: scheduled && duration > 0 ? end : nil
            ))
        }

        let index = PlannerAgendaIndex(items: items)
        XCTAssertEqual(index.unscheduled, items.filter { $0.scheduledAt == nil })
        for offset in -1...9 {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: origin))
            let next = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: day))
            let key = CampusClock.day(day)
            let scheduled = items.filter { item in
                guard let start = item.scheduledAt else { return false }
                if let end = item.scheduledEndAt { return start < next && end > day }
                return calendar.isDate(start, inSameDayAs: day)
            }.sorted { $0.scheduledAt! < $1.scheduledAt! }
            let due = items.filter { item in
                guard !item.isCompleted, let date = item.todo?.dueAt else { return false }
                return calendar.isDate(date, inSameDayAs: day)
            }
            let overdue = items.filter { item in
                guard !item.isCompleted, let start = item.scheduledAt else { return false }
                if let end = item.scheduledEndAt { return end <= day }
                return start < day
            }.sorted { $0.scheduledAt! > $1.scheduledAt! }
            XCTAssertEqual(index.items(on: key), scheduled, key)
            XCTAssertEqual(index.dueItems(on: key), due, key)
            XCTAssertEqual(index.overdue(before: key), overdue, key)
        }
    }
}
