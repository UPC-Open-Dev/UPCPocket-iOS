import UIKit
import XCTest

@MainActor
final class OfflineFlowTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testHomeAddSchedulePreservesFirstCharacterOnFirstOpen() {
        let app = XCUIApplication()
        app.launchArguments.append("-upcpocket.skipAutoGuide")
        let title = "A Schedule \(UUID().uuidString.prefix(6))"
        app.launch()

        let add = app.buttons["新增本机日程"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()

        let field = app.textFields["标题"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let save = app.navigationBars.buttons["保存"]
        XCTAssertFalse(save.isEnabled)

        field.tap()
        field.typeText("A")
        XCTAssertEqual(field.value as? String, "A")
        XCTAssertTrue(save.isEnabled)

        field.typeText(String(title.dropFirst()))
        XCTAssertEqual(field.value as? String, title)
        save.tap()

        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))

        openTodoList(in: app)
        let delete = app.buttons["删除\(title)"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10))
        delete.tap()
        XCTAssertTrue(delete.waitForNonExistence(timeout: 10))
    }

    func testTabDragThenTapKeepsOnlyTheCurrentDestinationSelected() {
        let app = XCUIApplication()
        app.launchArguments.append("-upcpocket.skipAutoGuide")
        app.launch()
        let home = app.buttons["首页"].firstMatch
        let focus = app.buttons["专注"].firstMatch
        let timetable = app.buttons["课表"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 10))
        XCTAssertTrue(home.isSelected)
        let center = CGVector(dx: 0.5, dy: 0.5)
        home.coordinate(withNormalizedOffset: center).press(
            forDuration: 0.1, thenDragTo: focus.coordinate(withNormalizedOffset: center)
        )
        XCTAssertTrue(app.buttons["统计"].waitForExistence(timeout: 5))
        XCTAssertTrue(focus.isSelected)
        XCTAssertFalse(home.isSelected)
        timetable.tap()
        XCTAssertTrue(app.buttons["课表说明"].waitForExistence(timeout: 5))
        XCTAssertTrue(timetable.isSelected)
        XCTAssertFalse(focus.isSelected)
        home.tap()
        XCTAssertTrue(home.isSelected)
        XCTAssertFalse(timetable.isSelected)
    }

    func testMainTabSwitchingPreservesServiceFilter() {
        let app = XCUIApplication()
        app.launchArguments.append("-upcpocket.skipAutoGuide")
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

        let homeTab = app.buttons["首页"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let servicesTab = app.buttons["服务"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        homeTab.press(forDuration: 0.1, thenDragTo: servicesTab)
        XCTAssertTrue(app.textFields["搜索服务"].waitForExistence(timeout: 10))
        app.buttons["校务与成长"].tap()
        XCTAssertTrue(app.buttons["校园通讯录"].waitForExistence(timeout: 10))
        app.buttons["专注"].tap()
        app.buttons["服务"].tap()
        XCTAssertTrue(app.buttons["校园通讯录"].waitForExistence(timeout: 10))
        app.buttons["校园通讯录"].tap()
        XCTAssertTrue(app.navigationBars["校园通讯录"].waitForExistence(timeout: 10))
    }

    func testVisitedTabsHideInactiveControlsAndKeepServiceScrollPosition() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-upcpocket.skipAutoGuide")
        app.launch()
        app.buttons["服务"].tap()
        let search = app.textFields["搜索服务"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        let firstCategory = app.buttons["学习与空间"].firstMatch
        XCTAssertTrue(firstCategory.isHittable)
        let pageScrolls = app.scrollViews.matching(NSPredicate(format: "identifier != %@", "campus.rootPager"))
        let list = pageScrolls.containing(.button, identifier: "学习与空间").firstMatch
        list.swipeUp(velocity: .slow)
        XCTAssertFalse(firstCategory.exists && firstCategory.isHittable)
        // Use a visible row so this also covers compact and wide layouts.
        let row = try XCTUnwrap(["图书馆座位预约", "成绩与学分", "宿舍电量", "校园通讯录", "校历", "数字石大"]
            .map { app.buttons[$0].firstMatch }.first { $0.exists && $0.isHittable })
        let y = row.frame.midY

        app.buttons["课表"].tap()
        let help = app.buttons["课表说明"]
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        XCTAssertFalse(search.exists)
        app.buttons["专注"].tap()
        let stats = app.buttons["统计"]
        XCTAssertTrue(stats.waitForExistence(timeout: 5))
        XCTAssertFalse(help.exists)
        XCTAssertFalse(app.buttons["调整首页模块顺序"].exists)
        XCTAssertFalse(app.staticTexts["校园服务"].exists)
        // XCTest can enumerate retained scroll containers even when UIKit hides them.
        // Only the current one may expose content (including indicators) or accept taps.
        let labeled = NSPredicate(format: "label != nil AND label != ''")
        XCTAssertEqual(pageScrolls.containing(labeled).count, 1)
        XCTAssertEqual(pageScrolls.allElementsBoundByIndex.filter(\.isHittable).count, 1)
        app.buttons["首页"].tap()
        XCTAssertTrue(app.buttons["设置"].waitForExistence(timeout: 5))
        XCTAssertFalse(stats.exists)
        XCTAssertFalse(search.exists)
        XCTAssertFalse(help.exists)

        app.buttons["服务"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertFalse(firstCategory.exists && firstCategory.isHittable)
        XCTAssertTrue(row.isHittable)
        XCTAssertEqual(row.frame.midY, y, accuracy: 2)
    }

    func testHorizontalSwipeSwitchesTabsAndRespectsPagingLocks() {
        let app = XCUIApplication()
        app.launchArguments.append("-upcpocket.skipAutoGuide")
        app.launch()

        let pager = app.scrollViews["campus.rootPager"].firstMatch
        let homeTab = app.buttons["首页"]
        let timetableTab = app.buttons["课表"]
        let servicesTab = app.buttons["服务"]
        XCTAssertTrue(pager.waitForExistence(timeout: 10))
        XCTAssertTrue(homeTab.isSelected)

        // Left swipe advances Home -> Timetable -> Services
        pager.swipeLeft(velocity: .fast)
        XCTAssertTrue(app.buttons["课表说明"].waitForExistence(timeout: 10))
        XCTAssertTrue(timetableTab.isSelected)

        pager.swipeLeft(velocity: .fast)
        let search = app.textFields["搜索服务"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        XCTAssertTrue(servicesTab.isSelected)

        // Focusing search locks horizontal paging (drag along inert title row so no service button is tapped)
        search.tap()
        let titleHeader = app.staticTexts["校园服务"].firstMatch
        let dragStart = titleHeader.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        let dragEnd = dragStart.withOffset(CGVector(dx: app.windows.firstMatch.frame.width * 0.6, dy: 0))
        dragStart.press(forDuration: 0.02, thenDragTo: dragEnd)
        XCTAssertTrue(servicesTab.isSelected)
        search.typeText("\n")

        // Pushing a detail view locks paging and preserves Services upon return
        let classroom = app.buttons["空闲教室"].firstMatch
        XCTAssertTrue(classroom.waitForExistence(timeout: 10))
        classroom.tap()
        XCTAssertTrue(app.navigationBars["空闲教室"].waitForExistence(timeout: 10))
        app.navigationBars["空闲教室"].buttons.firstMatch.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        XCTAssertTrue(servicesTab.isSelected)

        // Swiping right returns cleanly to Timetable
        pager.swipeRight(velocity: .fast)
        XCTAssertTrue(app.buttons["课表说明"].waitForExistence(timeout: 10))
        XCTAssertTrue(timetableTab.isSelected)
    }

    func testServiceSearchSurvivesTabSwitchAndDetailNavigation() {
        let app = XCUIApplication()
        app.launchArguments.append("-upcpocket.skipAutoGuide")
        app.launch()
        app.buttons["服务"].tap()
        let search = app.textFields["搜索服务"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("calendar")
        app.buttons["校务与成长"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))

        app.buttons["课表"].tap()
        let help = app.buttons["课表说明"]
        XCTAssertTrue(help.waitForExistence(timeout: 10))
        XCTAssertFalse(search.exists)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        help.tap()
        let helpBar = app.navigationBars["课表说明"]
        XCTAssertTrue(helpBar.waitForExistence(timeout: 10))
        helpBar.buttons["完成"].tap()

        app.buttons["服务"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        XCTAssertEqual(search.value as? String, "calendar")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        app.buttons["清除搜索"].firstMatch.tap()
        app.buttons["校园通讯录"].tap()
        let bar = app.navigationBars["校园通讯录"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        XCTAssertFalse(search.exists)
        XCTAssertFalse(app.buttons["课表说明"].exists)
        XCTAssertFalse(app.buttons["服务"].exists)
        bar.buttons.firstMatch.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["服务"].isSelected)
        XCTAssertTrue(app.buttons["校园通讯录"].exists)
    }

    func testDirectoryCampusAndUnitNavigation() {
        let app = XCUIApplication()
        app.launchArguments.append("-upcpocket.skipAutoGuide")
        app.launch()
        app.buttons["服务"].tap()
        let category = app.buttons["校务与成长"]
        XCTAssertTrue(category.waitForExistence(timeout: 10))
        category.tap()
        let entry = app.buttons["校园通讯录"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        let campus = app.descendants(matching: .any)["directory.campusFilter"].firstMatch
        XCTAssertTrue(campus.waitForExistence(timeout: 10))
        let dongying = app.buttons["东营科教园区"].firstMatch
        if !dongying.isHittable { campus.swipeLeft() }
        XCTAssertTrue(dongying.waitForExistence(timeout: 10))
        dongying.tap()
        XCTAssertTrue(app.buttons["后勤管理与保障处"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["学院"].exists)
        let guzhenkou = app.buttons["古镇口"].firstMatch
        if !guzhenkou.isHittable { campus.swipeRight() }
        XCTAssertTrue(guzhenkou.waitForExistence(timeout: 10))
        guzhenkou.tap()
        XCTAssertTrue(app.buttons["学院"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["学生就业指导中心"].exists)
        app.buttons["学院"].tap()
        XCTAssertTrue(app.navigationBars["学院"].waitForExistence(timeout: 10))
    }

    func testNativeCalendarFromPinnedServiceAndPhaseSelection() {
        let app = XCUIApplication()
        app.launchArguments.append("-upcpocket.skipAutoGuide")
        app.launch()
        let scroll = app.scrollViews.firstMatch
        let calendar = app.buttons["校历"].firstMatch
        for _ in 0..<5 where !calendar.isHittable { scroll.swipeUp() }
        XCTAssertTrue(calendar.isHittable)
        calendar.tap()
        XCTAssertTrue(app.navigationBars["校历"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["2026-2027 学年"].exists)
        let phase = app.buttons["academicCalendar.phase"]
        XCTAssertTrue(phase.exists)
        phase.tap()
        app.buttons["寒假"].tap()
        let month = app.staticTexts["academicCalendar.month"]
        XCTAssertEqual(month.label, "2027年1月")
        XCTAssertTrue(app.staticTexts["寒假 · 寒1"].exists)
        app.buttons["下个月"].tap()
        XCTAssertEqual(month.label, "2027年2月")
        app.navigationBars["校历"].buttons.firstMatch.tap()
        let teachingWeek = app.buttons["home.teachingWeek"]
        for _ in 0..<5 where !teachingWeek.isHittable { scroll.swipeUp() }
        XCTAssertTrue(teachingWeek.isHittable)
        teachingWeek.tap()
        XCTAssertTrue(app.navigationBars["校历"].waitForExistence(timeout: 10))
    }

    func testTargetDirectionFromBothPagesAndSharedClear() {
        let app = XCUIApplication()
        app.launchArguments.append("-upcpocket.skipAutoGuide")
        app.launch()
        app.buttons["服务"].tap()
        app.buttons["学习与空间"].tap()
        let curriculum = app.buttons["公开培养方案"]
        XCTAssertTrue(curriculum.waitForExistence(timeout: 10))
        curriculum.tap()
        let cohort = app.buttons["curriculum.cohort"]
        for _ in 0..<5 where !cohort.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(cohort.isHittable)
        cohort.tap()
        app.buttons["2023 级"].tap()
        let search = app.textFields["搜索专业、代码或学院"]
        search.tap()
        search.typeText("080902")
        let major = app.buttons.containing(.staticText, identifier: "软件工程").firstMatch
        for _ in 0..<3 where !major.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(major.isHittable)
        major.tap()
        let direction = app.buttons["工业互联网软件开发"]
        for _ in 0..<4 where !direction.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(direction.isHittable)
        direction.tap()
        let save = app.buttons["设为目标"]
        for _ in 0..<3 where !save.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(save.isHittable)
        save.tap()
        app.navigationBars["软件工程"].buttons.firstMatch.tap()
        let viewTarget = app.buttons["查看目标方案"]
        for _ in 0..<5 where !viewTarget.isHittable { app.scrollViews.firstMatch.swipeDown() }
        XCTAssertTrue(viewTarget.isHittable)
        viewTarget.tap()
        XCTAssertTrue(app.navigationBars["软件工程"].waitForExistence(timeout: 10))
        for _ in 0..<3 where !direction.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(direction.isSelected)
        app.navigationBars["软件工程"].buttons.firstMatch.tap()
        let gradesLink = app.buttons["打开成绩页"]
        for _ in 0..<5 where !gradesLink.isHittable { app.scrollViews.firstMatch.swipeDown() }
        XCTAssertTrue(gradesLink.isHittable)
        gradesLink.tap()
        XCTAssertTrue(app.navigationBars["成绩与学分"].waitForExistence(timeout: 10))
        for _ in 0..<8 where !viewTarget.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(viewTarget.isHittable)
        viewTarget.tap()
        XCTAssertTrue(app.navigationBars["软件工程"].waitForExistence(timeout: 10))
        for _ in 0..<3 where !direction.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(direction.isSelected)
        app.navigationBars["软件工程"].buttons.firstMatch.tap()
        let clear = app.buttons["清除目标"]
        for _ in 0..<8 where !clear.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(clear.isHittable)
        clear.tap()
        XCTAssertTrue(app.staticTexts["尚未设置培养方案目标"].waitForExistence(timeout: 10))
        app.navigationBars["成绩与学分"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["公开培养方案"].waitForExistence(timeout: 10))
        XCTAssertFalse(viewTarget.exists)
    }

    func testClassroomInlinePeriodsAndClear() {
        let app = XCUIApplication()
        app.launchArguments.append("-upcpocket.skipAutoGuide")
        app.launch()
        app.buttons["服务"].tap()
        app.buttons["空闲教室"].tap()
        let period1 = app.buttons["classroom.period.1"]
        let period3 = app.buttons["classroom.period.3"]
        let period13 = app.buttons["classroom.period.13"]
        XCTAssertTrue(period1.waitForExistence(timeout: 10))
        XCTAssertTrue(period1.isSelected)
        XCTAssertTrue(app.switches["仅看空闲"].exists)
        if !period13.isHittable { app.scrollViews.firstMatch.swipeUp() }
        period13.tap()
        XCTAssertTrue(period13.isSelected)
        period1.press(forDuration: 0.12, thenDragTo: period3)
        XCTAssertFalse(period1.isSelected)
        XCTAssertFalse(period3.isSelected)
        app.buttons["清空"].tap()
        XCTAssertFalse(period13.isSelected)
        XCTAssertTrue(app.buttons["全部"].exists)
    }

    func testPowerShowsBothLocalMeters() {
        let app = XCUIApplication()
        app.launchArguments.append("-upcpocket.skipAutoGuide")
        app.launch()
        app.buttons["服务"].tap()
        app.buttons["校园生活"].tap()
        let power = app.buttons["宿舍电量"]
        XCTAssertTrue(power.waitForExistence(timeout: 10))
        power.tap()
        let room = app.buttons["power.meter.room"]
        let air = app.buttons["power.meter.airConditioner"]
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        XCTAssertTrue(air.exists)
        air.tap()
        XCTAssertTrue(air.isSelected)
        XCTAssertFalse(room.isSelected)
    }

    func testImportedTimetableSurvivesRejectedReplacementAndRelaunch() throws {
        let fixture = try TimetableFixture()
        let app = XCUIApplication()
        app.launchArguments = ["-timetable.layout", "day", "-timetable_display_mode", "courses", "-upcpocket.skipAutoGuide"]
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

        // The widget targets a different week from the one restored on launch.
        app.buttons["课表"].tap()
        XCTAssertTrue(course(fixture.firstCourse, in: app).waitForExistence(timeout: 10))
        app.terminate()
        app.open(try XCTUnwrap(URL(string: "upcpocket://timetable?day=\(fixture.secondWeekDay)")))
        XCTAssertTrue(app.buttons["课表说明"].waitForExistence(timeout: 10))
        XCTAssertTrue(course(fixture.secondCourse, in: app).waitForExistence(timeout: 15))
        XCTAssertFalse(course(fixture.firstCourse, in: app).exists)
        app.buttons["服务"].tap()
        XCTAssertTrue(app.textFields["搜索服务"].waitForExistence(timeout: 10))
        XCTAssertFalse(course(fixture.secondCourse, in: app).exists)
        app.buttons["课表"].tap()
        XCTAssertTrue(course(fixture.secondCourse, in: app).waitForExistence(timeout: 10))
    }

    func testTimetableGridMixedDurationCoursesDoNotOverlap() throws {
        let runID = UUID().uuidString.prefix(8)
        let c1Name = "UI Early \(runID)"
        let c2Name = "UI Mid \(runID)"
        let c3Name = "UI Late \(runID)"
        let slots: [String: [[String: Any]]] = [
            "c_1": [["course_name": c1Name, "week": "1", "lessArr": [1, 2]]],
            "c_8": [["course_name": c2Name, "week": "1", "lessArr": [8, 9]]],
            "c_10": [["course_name": c3Name, "week": "1", "lessArr": [10, 11, 12]]]
        ]
        let fixture = try TimetableFixture(firstWeekDaySlots: slots)
        let app = XCUIApplication()
        app.launchArguments = ["-timetable.layout", "grid", "-timetable_display_mode", "courses", "-upcpocket.skipAutoGuide"]
        app.launch()
        app.buttons["课表"].tap()

        pasteTimetable(fixture.json, in: app)
        let confirmation = app.alerts["确认导入课表"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 15))
        confirmation.buttons["确认导入"].tap()

        let c1 = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", c1Name)).firstMatch
        let c2 = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", c2Name)).firstMatch
        let c3 = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", c3Name)).firstMatch
        XCTAssertTrue(c1.waitForExistence(timeout: 10))
        XCTAssertTrue(c2.waitForExistence(timeout: 10))
        XCTAssertTrue(c3.waitForExistence(timeout: 10))

        let scroll = app.scrollViews.firstMatch
        for _ in 0..<4 where !c3.isHittable {
            scroll.swipeUp()
        }

        let f1 = c1.frame
        let f2 = c2.frame
        let f3 = c3.frame
        XCTAssertLessThan(f1.maxY, f2.minY)
        XCTAssertLessThan(f2.maxY, f3.minY)
        XCTAssertGreaterThanOrEqual(f3.minY - f2.maxY, 2)
        XCTAssertLessThan(f2.height, f3.height * 0.8)

        // The first period in column one is reused, but its label and action must follow the new week.
        let next = app.buttons["下一周"].firstMatch
        for _ in 0..<4 where !next.isHittable { scroll.swipeDown() }
        next.tap()
        let replacement = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", fixture.secondCourse)).firstMatch
        XCTAssertTrue(replacement.waitForExistence(timeout: 10))
        XCTAssertFalse(c1.exists)
        replacement.tap()
        XCTAssertTrue(app.navigationBars["课程详情"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[fixture.secondCourse].exists)
        app.navigationBars["课程详情"].buttons["完成"].tap()
        app.buttons["上一周"].firstMatch.tap()
        XCTAssertTrue(c1.waitForExistence(timeout: 10))
    }

    func testSettingsAndAboutShowIcpFilingFooter() {
        let app = XCUIApplication()
        app.launchArguments.append("-upcpocket.skipAutoGuide")
        app.launch()
        let settings = app.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()

        let expectedLabel = "工信部 ICP 备案查询：蜀ICP备2026078494号-2A"
        let scroll = app.scrollViews.firstMatch
        let footer = app.descendants(matching: .any)["icp.filingFooter"]
        for _ in 0..<4 where !footer.isHittable {
            scroll.swipeUp()
        }
        XCTAssertTrue(footer.exists)
        XCTAssertEqual(footer.label, expectedLabel)

        let about = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "关于 UPC Pocket")).firstMatch
        for _ in 0..<4 where !about.isHittable {
            scroll.swipeDown()
        }
        XCTAssertTrue(about.waitForExistence(timeout: 5))
        XCTAssertTrue(about.isHittable)
        about.tap()

        XCTAssertTrue(app.navigationBars["关于 UPC Pocket"].waitForExistence(timeout: 10))
        let aboutScroll = app.scrollViews.firstMatch
        let aboutFooter = app.descendants(matching: .any)["icp.filingFooter"]
        for _ in 0..<8 where !aboutFooter.isHittable {
            aboutScroll.swipeUp()
        }
        XCTAssertTrue(aboutFooter.exists)
        XCTAssertEqual(aboutFooter.label, expectedLabel)
    }

    func testLocalTodoEditsCompletionAndRelaunch() {
        let app = XCUIApplication()
        app.launchArguments.append("-upcpocket.skipAutoGuide")
        let title = "UI Todo \(UUID().uuidString.prefix(8))"
        let editedTitle = "\(title) Edited"
        app.launch()
        openTodoList(in: app)
        app.buttons["添加"].tap()
        let newTodoItem = app.buttons["新增待办"]
        XCTAssertTrue(newTodoItem.waitForExistence(timeout: 5))
        newTodoItem.tap()
        typeTitle(title, in: app)

        let edit = app.buttons["编辑\(title)"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.tap()
        let field = app.textFields["标题"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, title)
        field.tap()
        let erase = String(repeating: XCUIKeyboardKey.delete.rawValue, count: title.count)
        field.typeText(erase + editedTitle)
        XCTAssertEqual(field.value as? String, editedTitle)
        app.navigationBars.buttons["保存"].tap()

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
        app.launchArguments.append("-upcpocket.skipAutoGuide")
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
        let info = app.buttons["课表说明"]
        XCTAssertTrue(info.waitForExistence(timeout: 10))
        info.tap()
        let entry = app.buttons["粘贴 V3 JSON"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        UIPasteboard.general.string = json
        entry.tap()
        let validate = app.buttons["validateTimetable"]
        XCTAssertTrue(validate.waitForExistence(timeout: 10))
        XCTAssertFalse(validate.isEnabled)
        let paste = app.buttons["pasteTimetable"]
        let canTap = NSPredicate(format: "exists == true AND enabled == true AND hittable == true")
        let pasteReady = XCTNSPredicateExpectation(predicate: canTap, object: paste)
        XCTAssertEqual(XCTWaiter.wait(for: [pasteReady], timeout: 10), .completed,
                       "The system paste button must be ready before tapping")
        paste.tap()
        let ready = XCTNSPredicateExpectation(predicate: canTap, object: validate)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed,
                       "Pasting the fixture must enable validation")
        validate.tap()
    }
}

private struct TimetableFixture {
    let firstCourse: String
    let secondCourse: String
    let secondWeekDay: String
    let json: String

    init(firstWeekDaySlots: [String: [[String: Any]]]? = nil) throws {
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
        secondWeekDay = formatter.string(from: try XCTUnwrap(calendar.date(byAdding: .day, value: 8, to: start)))
        let weeks = try [firstCourse, secondCourse].enumerated().map { offset, name -> [String: Any] in
            let dates = try (0..<7).map { day in
                let date = try XCTUnwrap(calendar.date(byAdding: .day, value: offset * 7 + day, to: start))
                return formatter.string(from: date)
            }
            if offset == 0, let firstWeekDaySlots {
                return ["week": offset + 1, "dates": dates,
                        "classes": dates.indices.map { $0 == 0 ? firstWeekDaySlots : [:] }]
            } else {
                let course: [String: Any] = ["course_name": name, "week": "\(offset + 1)", "lessArr": [1]]
                return ["week": offset + 1, "dates": dates, "classes": dates.map { _ in ["c_1": [course]] }]
            }
        }
        let document: [String: Any] = [
            "version": 3, "encoding": "UTF-8", "errors": [],
            "term": ["year": "UI Test Timetable", "term": "1", "startDay": formatter.string(from: start), "totalWeeks": 2],
            "weeks": weeks
        ]
        json = String(decoding: try JSONSerialization.data(withJSONObject: document), as: UTF8.self)
    }
}
