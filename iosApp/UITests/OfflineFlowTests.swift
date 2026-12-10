import UIKit
import XCTest

@MainActor
final class OfflineFlowTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testMainTabSwitchingPreservesServiceFilter() {
        let app = XCUIApplication()
        app.launch()

        for _ in 0..<3 {
            app.buttons["服务"].tap()
            XCTAssertTrue(app.textFields["搜索服务"].waitForExistence(timeout: 10))
            app.buttons["课表"].tap()
            XCTAssertTrue(app.buttons["课表说明"].waitForExistence(timeout: 10))
            app.buttons["专注"].tap()
            XCTAssertTrue(app.buttons["统计"].waitForExistence(timeout: 10))
            app.buttons["首页"].tap()
            XCTAssertTrue(app.buttons["设置"].waitForExistence(timeout: 10))
        }

        app.buttons["服务"].tap()
        app.buttons["校务与成长"].tap()
        XCTAssertTrue(app.buttons["校园通讯录"].waitForExistence(timeout: 10))
        app.buttons["专注"].tap()
        app.buttons["服务"].tap()
        XCTAssertTrue(app.buttons["校园通讯录"].waitForExistence(timeout: 10))
        app.buttons["校园通讯录"].tap()
        XCTAssertTrue(app.navigationBars["校园通讯录"].waitForExistence(timeout: 10))
    }

    func testDirectoryCampusAndUnitNavigation() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["服务"].tap()
        let category = app.buttons["校务与成长"]
        XCTAssertTrue(category.waitForExistence(timeout: 10))
        category.tap()
        let entry = app.buttons["校园通讯录"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        let guzhenkou = app.buttons["古镇口"]
        XCTAssertTrue(guzhenkou.waitForExistence(timeout: 10))
        guzhenkou.tap()
        XCTAssertTrue(app.buttons["学院"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["学生就业指导中心"].exists)
        app.buttons["学院"].tap()
        XCTAssertTrue(app.navigationBars["学院"].waitForExistence(timeout: 10))
    }

    func testImportedTimetableSurvivesRejectedReplacementAndRelaunch() throws {
        let fixture = try TimetableFixture()
        let app = XCUIApplication()
        app.launchArguments = ["-timetable.layout", "day", "-timetable_display_mode", "courses"]
        app.launch()
        app.buttons["课表"].tap()

        pasteTimetable(fixture.json, in: app)
        let confirmation = app.alerts["确认导入课表"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 15))
        confirmation.buttons["确认导入"].tap()

        XCTAssertTrue(app.buttons["重读导入课表"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["刷新课表"].exists)
        XCTAssertTrue(course(fixture.firstCourse, in: app).waitForExistence(timeout: 10))
        app.buttons["下一周"].tap()
        XCTAssertTrue(course(fixture.secondCourse, in: app).waitForExistence(timeout: 10))

        pasteTimetable("{", in: app)
        let failure = app.alerts["课表操作失败"]
        XCTAssertTrue(failure.waitForExistence(timeout: 15))
        failure.buttons["好"].tap()
        XCTAssertTrue(course(fixture.secondCourse, in: app).waitForExistence(timeout: 10))

        app.buttons["首页"].tap()
        XCTAssertTrue(course(fixture.firstCourse, in: app).waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        XCTAssertTrue(course(fixture.firstCourse, in: app).waitForExistence(timeout: 15))
    }

    func testLocalTodoEditsCompletionAndRelaunch() {
        let app = XCUIApplication()
        let title = "UI Todo \(UUID().uuidString.prefix(8))"
        let editedTitle = "\(title) Edited"
        app.launch()
        openTodoList(in: app)
        app.buttons["添加"].tap()
        typeTitle(title, in: app)

        let edit = app.buttons["编辑\(title)"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.tap()
        typeTitle(" Edited", in: app)

        let markComplete = app.buttons["标记完成\(editedTitle)"]
        XCTAssertTrue(markComplete.waitForExistence(timeout: 10))
        markComplete.tap()
        XCTAssertFalse(app.buttons["编辑\(editedTitle)"].exists)

        app.terminate()
        app.launch()
        openTodoList(in: app)
        let completed = app.buttons["已完成"]
        XCTAssertTrue(completed.waitForExistence(timeout: 10))
        completed.tap()
        let restore = app.buttons["标记未完成\(editedTitle)"]
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        let delete = app.buttons["删除\(editedTitle)"]
        delete.tap()
        XCTAssertTrue(restore.waitForNonExistence(timeout: 10))
    }

    #if PUBLIC_EDITION
    func testOnlineClassroomAndMapEntriesShowClosedSourceState() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["服务"].tap()

        let classroom = app.buttons["空闲教室"]
        XCTAssertTrue(classroom.waitForExistence(timeout: 10))
        classroom.tap()
        XCTAssertTrue(app.staticTexts["公开版暂不提供"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["古镇口校区"].exists || app.buttons["古镇口"].exists)
        XCTAssertFalse(app.staticTexts["暂无教室"].exists)
        app.navigationBars.firstMatch.buttons.firstMatch.tap()

        let campusCategory = app.buttons["校务与成长"]
        XCTAssertTrue(campusCategory.waitForExistence(timeout: 10))
        campusCategory.tap()
        let map = app.buttons["校园地图"]
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        map.tap()
        XCTAssertTrue(app.staticTexts["校园地图数据与导航实现已按安全要求闭源。"].waitForExistence(timeout: 10))
    }

    #endif

    private func openTodoList(in app: XCUIApplication) {
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "待办事项")).firstMatch
        let homeScroll = app.scrollViews.firstMatch
        XCTAssertTrue(homeScroll.waitForExistence(timeout: 10))
        for _ in 0..<4 where !card.isHittable {
            homeScroll.swipeUp()
        }
        XCTAssertTrue(card.isHittable)
        card.tap()
        XCTAssertTrue(app.buttons["添加"].waitForExistence(timeout: 10))
    }

    private func typeTitle(_ text: String, in app: XCUIApplication) {
        let field = app.textFields["标题"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text)
        app.navigationBars.buttons["保存"].tap()
    }

    private func course(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }

    private func pasteTimetable(_ json: String, in app: XCUIApplication) {
        UIPasteboard.general.string = json
        let info = app.buttons["课表说明"]
        XCTAssertTrue(info.waitForExistence(timeout: 10))
        info.tap()
        let entry = app.buttons["粘贴 V3 JSON"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        let paste = app.buttons["pasteTimetable"]
        XCTAssertTrue(paste.waitForExistence(timeout: 10))
        paste.tap()
        let validate = app.navigationBars.buttons["校验"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: validate)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        validate.tap()
    }
}

private struct TimetableFixture {
    let firstCourse: String
    let secondCourse: String
    let json: String

    init() throws {
        let runID = UUID().uuidString.prefix(8)
        firstCourse = "UI Course A \(runID)"
        secondCourse = "UI Course B \(runID)"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let today = calendar.startOfDay(for: .now)
        let start = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        let weeks = try [firstCourse, secondCourse].enumerated().map { offset, name -> [String: Any] in
            let dates = try (0..<7).map { day in
                let date = try XCTUnwrap(calendar.date(byAdding: .day, value: offset * 7 + day, to: start))
                return formatter.string(from: date)
            }
            let course: [String: Any] = ["course_name": name, "week": "\(offset + 1)", "lessArr": [1]]
            return ["week": offset + 1, "dates": dates, "classes": dates.map { _ in ["c_1": [course]] }]
        }
        let document: [String: Any] = [
            "version": 3, "encoding": "UTF-8", "errors": [],
            "term": ["year": "UI Test Timetable", "term": "1", "startDay": formatter.string(from: start), "totalWeeks": 2],
            "weeks": weeks
        ]
        json = String(decoding: try JSONSerialization.data(withJSONObject: document), as: UTF8.self)
    }
}
