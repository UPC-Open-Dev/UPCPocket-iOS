import XCTest
import UPCPocketKit
@testable import UPCPocket

final class PublicCampusResourcesTests: XCTestCase {
    func testAndroidFacultySnapshotLoadsAndMatchesNamesAndPinyin() throws {
        let directory = try XCTUnwrap(FacultyDirectory.companion.parse(raw: BundledJSONLoader.string(named: "FacultyData")))
        XCTAssertEqual(directory.colleges.count, 18)
        XCTAssertEqual(directory.colleges.reduce(0) { $0 + $1.faculty.count }, 1_860)
        XCTAssertTrue(directory.search(collegeId: "auto", keyword: "BAO YING CHUN").contains { $0.person.name == "薄迎春" })
        XCTAssertTrue(directory.search(collegeId: nil, keyword: "薄迎春").contains { $0.college.collegeId == "auto" })
        let linkOnly = try XCTUnwrap(directory.colleges.first { $0.collegeId == "ocean" })
        XCTAssertTrue(linkOnly.faculty.isEmpty)
        XCTAssertEqual(URL(string: linkOnly.officialRosterUrl)?.host, "ocean.upc.edu.cn")
    }

    func testFloorPlanResourcesAreAbsentAndLoadFailsClosed() async {
        for name in ["ZhuoyueFloorA", "ZhuoyueFloorB", "ZhuoyueFloorPage5", "WeishiFloorC2"] {
            XCTAssertNil(Bundle.main.url(forResource: name, withExtension: "json"))
            XCTAssertNil(Bundle.main.url(forResource: name, withExtension: "lzma"))
        }
        XCTAssertThrowsError(try FloorPlanCatalog.load()) {
            XCTAssertEqual($0 as? PocketIssue, .closedSource)
        }
        do {
            _ = try await FloorPlanCatalog.loadSharedAsync()
            XCTFail("Unexpected floor plan")
        } catch {
            XCTAssertEqual(error as? PocketIssue, .closedSource)
        }
    }

    @MainActor
    func testPublicServicesReachNativeScreensAndVenueGuidesStayOutOfPinnedItems() throws {
        let suite = "PublicCampusResourcesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = ServiceDirectory(defaults: defaults)
        let floor = try XCTUnwrap(directory.filtered(category: .study, query: "古镇口教学楼").first)
        XCTAssertEqual(floor.title, "古镇口教学楼平面图")
        guard case .floorPlan = floor.route else { return XCTFail("古镇口教学楼应打开原生楼层图") }
        for keyword in ["卓越楼", "惟实楼", "C2"] {
            let match = try XCTUnwrap(directory.filtered(category: .study, query: keyword).first)
            guard case .floorPlan = match.route else { return XCTFail("\(keyword) 应打开原生楼层图") }
        }
        XCTAssertTrue(directory.filtered(category: .life, query: "游泳馆").isEmpty)
        XCTAssertEqual(directory.filtered(category: .campus, query: "教师名录").map(\.id), ["directory"])
    }
}
