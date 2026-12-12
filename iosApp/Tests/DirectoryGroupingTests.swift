import XCTest
import UPCPocketKit
@testable import UPCPocket

final class DirectoryGroupingTests: XCTestCase {
    func testOfficeRowsRetainCampusFilteringOrderAndDetail() async throws {
        let directory = try XCTUnwrap(CampusDirectory.companion.parse(raw: BundledJSONLoader.string(named: "DirectoryData")))
        let store = CampusDirectoryStore()
        for code in ["all", "tdw", "gzk", "dy"] {
            let results = await store.results(for: OfficeDirectoryQuery(campus: code, keyword: ""))
            let grouped = try XCTUnwrap(results)
            for unit in grouped.colleges + grouped.otherUnits {
                let expected = directory.officesForUnit(unitId: unit.id, campus: code)
                XCTAssertEqual(unit.offices.map(\.id), expected.map(\.id))
                XCTAssertEqual(unit.offices.map(\.name), expected.map(\.name))
            }
            let filtered = await store.results(for: OfficeDirectoryQuery(campus: code, keyword: "8"))
            let matches = try XCTUnwrap(filtered).matches
            let expected = directory.search(campus: code, keyword: "8")
            XCTAssertEqual(matches.map(\.detail.id), expected.map(\.id))
            XCTAssertEqual(matches.map(\.title), expected.map { $0.unit == $0.name ? $0.name : "\($0.unit) · \($0.name)" })
        }
    }

    func testBundledUnitGroupingAndCampusCounts() throws {
        let directory = try XCTUnwrap(CampusDirectory.companion.parse(raw: BundledJSONLoader.string(named: "DirectoryData")))
        XCTAssertEqual(directory.search(campus: "all", keyword: "").count, 124)
        XCTAssertEqual(directory.search(campus: "tdw", keyword: "").count, 93)
        XCTAssertEqual(directory.search(campus: "gzk", keyword: "").count, 33)
        XCTAssertEqual(directory.unitsForCampus(campus: "all").count, 39)
        let units = directory.unitsForCampus(campus: "gzk")
        XCTAssertTrue(units.contains { $0.college })
        XCTAssertTrue(units.contains { $0.name == "学生就业指导中心" })
        XCTAssertFalse(directory.search(campus: "all", keyword: "化工 644").isEmpty)
        let dongying = try XCTUnwrap(directory.search(campus: "dy", keyword: "供暖 0546").first)
        XCTAssertEqual(dongying.name, "东营科教园区后勤与供暖")
        XCTAssertEqual(dongying.phones.map(\.number), ["0546-8392686", "0546-8392644"])
        XCTAssertFalse(directory.unitsForCampus(campus: "dy").contains { $0.college })
    }
}
