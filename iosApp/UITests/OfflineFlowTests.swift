import UIKit
import XCTest

final class OfflineFlowTests: XCTestCase {
    @MainActor
    private func launchFixture(reminders: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["UPCPOCKET_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["UPCPOCKET_UI_TEST_COUNT"] = "1"
        if reminders { app.launchEnvironment["UPCPOCKET_UI_TEST_REMINDERS"] = "1" }
        app.launch()
        return app
    }

    @MainActor
    func testReleaseOfflineTimetableAndZeroCampusRequests() throws {
        let app = launchFixture()
        XCTAssertTrue(app.staticTexts["暂无今日课表"].waitForExistence(timeout: 10))
        let calendar = Calendar(identifier: .gregorian)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        var campusCalendar = calendar
        campusCalendar.timeZone = formatter.timeZone
        let start = campusCalendar.startOfDay(for: .now)

        let weeks = try (0..<2).map { number -> [String: Any] in
            let days = try (0..<7).map { offset in
                formatter.string(from: try XCTUnwrap(campusCalendar.date(byAdding: .day, value: number * 7 + offset, to: start)))
            }
            let course = ["course_name": "Synthetic Course \(number + 1)", "week": "\(number + 1)", "lessArr": [1]] as [String: Any]
            return ["week": number + 1, "dates": days, "classes": [["c_1": [course]]] + Array(repeating: [:], count: 6)]
        }
        let document: [String: Any] = [
            "version": 3, "encoding": "UTF-8", "errors": [],
            "term": ["year": "2026-2027", "term": "1", "startDay": formatter.string(from: start), "totalWeeks": 2],
            "weeks": weeks
        ]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: document), as: UTF8.self)

        app.buttons["课表"].tap()
        paste(json, in: app)
        let confirmation = app.alerts["确认导入课表"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 8))
        confirmation.buttons["确认导入"].tap()
        XCTAssertTrue(course("Synthetic Course 1", in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["登录并同步"].exists)
        app.buttons["下一周"].tap()
        XCTAssertTrue(course("Synthetic Course 2", in: app).waitForExistence(timeout: 8))

        paste("{", in: app)
        let failure = app.alerts["课表操作失败"]
        XCTAssertTrue(failure.waitForExistence(timeout: 8))
        failure.buttons["好"].tap()
        XCTAssertTrue(course("Synthetic Course 2", in: app).exists)

        app.buttons["首页"].tap()
        XCTAssertTrue(app.staticTexts["Synthetic Course 1"].waitForExistence(timeout: 8))
        app.buttons["服务"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "空闲教室")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["请通过校方查询空闲教室"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["查询空闲教室"].exists)
        assertZeroRequests(app)

        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Synthetic Course 1"].waitForExistence(timeout: 10))
        assertZeroRequests(app)
    }

    @MainActor
    func testLocalTaskEditsCompletionAndRelaunch() {
        let app = launchFixture()
        app.buttons["管理待办"].tap()
        app.buttons["添加待办"].tap()
        let title = app.textFields["plannerTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        title.tap()
        title.typeText("Synthetic Task")
        app.buttons["保存"].tap()
        let row = app.buttons["Synthetic Task"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        title.tap()
        title.typeText(" Edited")
        app.buttons["保存"].tap()
        app.buttons["标记完成"].tap()
        XCTAssertTrue(app.buttons["标记未完成"].exists)

        app.terminate()
        app.launch()
        app.buttons["管理待办"].tap()
        let edited = app.buttons["Synthetic Task Edited"]
        XCTAssertTrue(edited.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["标记未完成"].exists)
        edited.swipeLeft()
        app.buttons["删除"].tap()
        XCTAssertFalse(edited.exists)
    }

    @MainActor
    func testLocalNotificationIsScheduledUpdatedAndCancelled() {
        let app = launchFixture(reminders: true)
        app.buttons["管理待办"].tap()
        app.buttons["添加待办"].tap()
        let title = app.textFields["plannerTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        title.tap()
        title.typeText("Reminder Fixture")
        let reminder = app.switches["plannerReminderToggle"].firstMatch
        let time = app.datePickers["plannerReminderTime"]
        toggleReminder(reminder)
        XCTAssertTrue(time.waitForExistence(timeout: 5), "The reminder toggle must enable the date picker.")
        app.buttons["保存"].tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons
            .matching(NSPredicate(format: "label IN %@", ["Allow", "允许", "允許"])).firstMatch
        if allow.waitForExistence(timeout: 6) { allow.tap() }
        assertEditorClosed(app)

        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reminder Fixture")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        assertReminderCount(1, in: app)

        row.tap()
        XCTAssertTrue(reminder.waitForExistence(timeout: 5))
        toggleReminder(reminder)
        XCTAssertFalse(time.exists)
        app.buttons["保存"].tap()
        assertEditorClosed(app)
        assertReminderCount(0, in: app)

        row.tap()
        XCTAssertTrue(reminder.waitForExistence(timeout: 5))
        toggleReminder(reminder)
        XCTAssertTrue(time.waitForExistence(timeout: 5))
        app.buttons["保存"].tap()
        assertEditorClosed(app)
        assertReminderCount(1, in: app)

        app.terminate()
        app.launch()
        app.buttons["管理待办"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        assertReminderCount(1, in: app)
        app.buttons["标记完成"].tap()
        assertReminderCount(0, in: app)
        app.buttons["标记未完成"].tap()
        assertReminderCount(1, in: app)
        row.swipeLeft()
        app.buttons["删除"].tap()
        assertReminderCount(0, in: app)
    }

    @MainActor
    private func toggleReminder(_ field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let control = field.switches.firstMatch
        if control.exists {
            control.tap()
        } else {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        }
    }

    @MainActor
    private func assertEditorClosed(_ app: XCUIApplication) {
        let title = app.textFields["plannerTitle"]
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 12), .completed, app.debugDescription)
    }

    @MainActor
    private func assertReminderCount(_ count: Int, in app: XCUIApplication) {
        let label = app.staticTexts["pendingReminders"]
        XCTAssertTrue(label.waitForExistence(timeout: 5), "The pending-notification metric is missing.")
        let check = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Pending reminders: \(count)"),
                                              object: label)
        let result = XCTWaiter.wait(for: [check], timeout: 12)
        XCTAssertEqual(result, .completed, "Observed label: \(label.exists ? label.label : "<missing>")")
    }

    @MainActor
    func testReleaseLaunchMetric() {
        let app = XCUIApplication()
        app.launchEnvironment["UPCPOCKET_UI_TEST_STORE"] = UUID().uuidString
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)]) { app.launch() }
    }

    @MainActor
    private func course(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    @MainActor
    private func paste(_ text: String, in app: XCUIApplication) {
        UIPasteboard.general.string = text
        app.buttons["导入课表"].tap()
        app.buttons["粘贴 V3 JSON"].tap()
        let paste = app.buttons["pasteTimetable"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 8))
        paste.tap()
        let validate = app.buttons["校验"]
        XCTAssertTrue(validate.isEnabled)
        validate.tap()
    }

    @MainActor
    private func assertZeroRequests(_ app: XCUIApplication) {
        let count = app.staticTexts["campusRequestCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        XCTAssertEqual(count.label, "Campus API requests: 0")
    }
}
