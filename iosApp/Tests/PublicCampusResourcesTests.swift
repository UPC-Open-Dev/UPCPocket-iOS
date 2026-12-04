import XCTest
import UPCPocketKit
@testable import UPCPocket

final class PublicCampusResourcesTests: XCTestCase {
    func testAndroidFacultySnapshotLoadsAndMatchesNamesAndPinyin() throws {
        let file = try XCTUnwrap(Bundle.main.url(forResource: "FacultyData", withExtension: "json"))
        let directory = try XCTUnwrap(FacultyDirectory.companion.parse(raw: String(contentsOf: file, encoding: .utf8)))
        XCTAssertEqual(directory.colleges.count, 18)
        XCTAssertEqual(directory.colleges.reduce(0) { $0 + $1.faculty.count }, 1_860)
        XCTAssertTrue(directory.search(collegeId: "auto", keyword: "BAO YING CHUN").contains { $0.person.name == "薄迎春" })
        XCTAssertTrue(directory.search(collegeId: nil, keyword: "薄迎春").contains { $0.college.collegeId == "auto" })
        let linkOnly = try XCTUnwrap(directory.colleges.first { $0.collegeId == "ocean" })
        XCTAssertTrue(linkOnly.faculty.isEmpty)
        XCTAssertEqual(URL(string: linkOnly.officialRosterUrl)?.host, "ocean.upc.edu.cn")
    }

    func testFloorPlansPreserveSharedPageAndPrintedRoomNumberBoundaries() throws {
        let catalog = try FloorPlanCatalog.load()
        XCTAssertEqual(catalog.sheets(for: .a).count, 5)
        XCTAssertEqual(catalog.sheets(for: .b).count, 5)
        XCTAssertEqual(catalog.shared.sheetIds, ["a-3", "b-3"])
        XCTAssertEqual(catalog.sheets.first { $0.id == "b-3" }?.displayLevel, "五层")
        XCTAssertEqual(catalog.sheets.first { $0.id == "b-2" }?.displayLevel, "图注二层")
        let target = try XCTUnwrap(catalog.search("卓越 Ｂ ５４５").first)
        XCTAssertEqual(target.sheetID, "b-3")
        XCTAssertEqual(catalog.search("B545–B547"), [target])
        XCTAssertTrue(catalog.search("B54").isEmpty)
        XCTAssertTrue(catalog.search("B545 / B999").isEmpty)
        let a233 = catalog.search("A233")
        XCTAssertFalse(a233.isEmpty)
        for text in ["A233\u{0301}", "A233\u{FE0F}", "😀A233"] {
            XCTAssertEqual(catalog.search(text), a233)
        }
        XCTAssertEqual(catalog.search("B545 / B545"), [target])
    }

    @MainActor
    func testPublicServicesReachNativeScreensAndVenueGuidesStayOutOfPinnedItems() throws {
        let suite = "PublicCampusResourcesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = ServiceDirectory(defaults: defaults)
        let floor = try XCTUnwrap(directory.filtered(category: .study, query: "卓越楼").first)
        guard case .floorPlan = floor.route else { return XCTFail("卓越楼应打开原生楼层图") }
        let card = try XCTUnwrap(directory.filtered(category: .life, query: "游泳馆").first)
        guard case .sportsVenue(.pool) = card.route else { return XCTFail("游泳馆应打开预约引导") }
        directory.togglePin(card)
        XCTAssertFalse(directory.pinned.contains { $0.id == card.id })
        XCTAssertEqual(directory.filtered(category: .campus, query: "教师名录").map(\.id), ["directory"])
    }
}
