import XCTest
@testable import UPCPocket

final class AcademicCalendarTests: XCTestCase {
    func testBundledCalendarAndShanghaiTeachingWeekBoundaries() throws {
        let data = try XCTUnwrap(AcademicCalendarData.bundled)
        XCTAssertEqual(data.academicYear, "2026-2027")
        XCTAssertEqual(data.terms.map(\.weeks), [19, 5, 18, 3, 6])
        XCTAssertEqual(data.classSchedule.map(\.period), Array(1...12))
        XCTAssertEqual(data.events.count, 24)
        XCTAssertEqual(data.notes.count, 8)
        XCTAssertEqual(data.officialListUrl.absoluteString, "https://jwc.upc.edu.cn/603/list.htm")

        let firstDay = try XCTUnwrap(CampusClock.date("2026-09-06"))
        XCTAssertNil(data.term(on: firstDay.addingTimeInterval(-1)))
        XCTAssertEqual(data.term(on: firstDay)?.id, "first")
        XCTAssertEqual(data.weekLabel(on: firstDay), "1周")
        for (day, label) in [("2027-01-10", "考19"), ("2027-01-17", "寒1"), ("2027-02-21", "1周"),
                             ("2027-06-20", "考18"), ("2027-06-27", "小1"), ("2027-07-18", "暑1")] {
            let date = try XCTUnwrap(CampusClock.date(day))
            XCTAssertEqual(data.weekLabel(on: date), label, day)
        }
        XCTAssertNil(data.term(on: try XCTUnwrap(CampusClock.date("2027-08-29"))))
    }

    func testCalendarMonthAndMilestoneGroups() throws {
        let data = try XCTUnwrap(AcademicCalendarData.bundled)
        let month = try XCTUnwrap(CampusClock.date("2026-09-15"))
        let weeks = AcademicCalendarData.weeks(in: month)
        XCTAssertEqual(weeks.count, 5)
        XCTAssertTrue(weeks.allSatisfy { $0.count == 7 })
        XCTAssertEqual(weeks.compactMap(\.first).map(CampusClock.day),
                       ["2026-08-30", "2026-09-06", "2026-09-13", "2026-09-20", "2026-09-27"])
        let milestones = data.milestones(group: "first")
        XCTAssertTrue(milestones.allSatisfy { $0.milestone && $0.termId == "first" })
        XCTAssertEqual(milestones.map(\.start), milestones.map(\.start).sorted())
        let date = try XCTUnwrap(CampusClock.date("2026-09-07"))
        XCTAssertTrue(data.events(on: date).contains { $0.title == "2023–2025级学生开始上课" })
    }

    func testParseRejectsInvalidShanghaiDate() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "AcademicCalendar2026_2027", withExtension: "json"))
        let raw = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "2026-09-06", with: "2026-09-31")
        XCTAssertThrowsError(try AcademicCalendarData.parse(Data(raw.utf8)))
    }
}
