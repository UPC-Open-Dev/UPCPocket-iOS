import XCTest

@MainActor
final class DirectorySearchTests: XCTestCase {
    func testOfficePhoneAndFacultyPinyinSearch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-upcpocket.skipAutoGuide")
        app.launch()
        let directory = app.buttons["校园通讯录"]
        let home = app.scrollViews.firstMatch
        for _ in 0..<5 where !directory.isHittable { home.swipeUp() }
        XCTAssertTrue(directory.isHittable)
        directory.tap()

        let officeSearch = app.textFields["搜索单位、事项、地址或电话"]
        XCTAssertTrue(officeSearch.waitForExistence(timeout: 10))
        officeSearch.tap()
        officeSearch.typeText("86983086")
        let admissions = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "本科招生办公室")).firstMatch
        XCTAssertTrue(admissions.waitForExistence(timeout: 10))

        app.buttons["教师名录"].tap()
        let facultySearch = app.textFields["搜索姓名、拼音、部门或职称"]
        XCTAssertTrue(facultySearch.waitForExistence(timeout: 10))
        facultySearch.tap()
        facultySearch.typeText("caodanping")
        XCTAssertTrue(app.staticTexts["曹丹平"].waitForExistence(timeout: 10))
        XCTAssertFalse(admissions.exists)
    }
}
